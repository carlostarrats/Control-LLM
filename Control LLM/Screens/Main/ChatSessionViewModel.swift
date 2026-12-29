//
//  ChatSessionViewModel.swift
//  Control LLM
//
//  Slim engine binding for the chat screen. Each send adds a turn to this
//  session's history, kept in memory only: closing the app, switching models
//  or the 24-hour cleanup clears it. The screen shows one turn at a time;
//  `viewing` is the one on screen.
//
//  idle → generating → (stopping →) idle. Send is only accepted when idle, so
//  a new answer never starts while the previous one is still winding down.
//  Each send gets a run number; tokens and completions from an older run (one
//  that was reset away) are ignored. Stop cancels this screen's own request
//  only, so it never stops someone else's (a Shortcuts request, for example).
//

import Foundation
import Combine

@MainActor
final class ChatSessionViewModel: ObservableObject {
    enum Phase: Equatable {
        case idle
        case generating
        case stopping
    }

    struct Turn: Identifiable, Equatable {
        let id: Int
        let question: String            // frozen when the user sends
        var asked = Date()
        var attachmentName: String?     // the file sent with the question
        var answer: String = ""         // streamed in, token by token
        var errorMessage: String?
    }

    @Published private(set) var turns: [Turn] = []
    /// Index of the turn on screen. Always a valid index, or 0 when empty.
    @Published private(set) var viewing = 0
    @Published private(set) var phase: Phase = .idle

    /// A file picked for the next question: read on the phone, then sent with it.
    enum AttachmentState: Equatable {
        case none
        case reading(String)
        case ready(AttachedFile)
        case failed(String)
    }
    @Published private(set) var attachment: AttachmentState = .none
    private var attachTask: Task<Void, Never>?
    private var attachRun = 0

    /// Reads a picked file or photo; a newer pick replaces an older one.
    func attach(named name: String, _ read: @escaping @Sendable () async throws -> AttachedFile) {
        attachTask?.cancel()
        attachRun += 1
        let thisRun = attachRun
        attachment = .reading(name)
        attachTask = Task { [weak self] in
            let result: AttachmentState
            do { result = .ready(try await read()) }
            catch { result = .failed(error.localizedDescription) }
            guard let self, self.attachRun == thisRun, !Task.isCancelled else { return }
            self.attachment = result
            self.attachedAt = Date()
            self.attachmentAsked = false
        }
    }

    /// When the file was attached, for the 24-hour cleanup.
    private var attachedAt = Date()
    /// A question has been sent with the file: after that, Send needs text.
    private var attachmentAsked = false

    func removeAttachment() {
        attachTask?.cancel()
        attachRun += 1
        attachment = .none
    }

    /// Send works with an empty question when a file is ready ("summarize it").
    var canSendWithoutText: Bool {
        if case .ready = attachment { return !attachmentAsked }
        return false
    }
    var isReadingAttachment: Bool {
        if case .reading = attachment { return true }
        return false
    }

    /// The newest turn's parts (the one being answered, if any).
    var question: String { turns.last?.question ?? "" }
    var answer: String { turns.last?.answer ?? "" }
    var errorMessage: String? { turns.last?.errorMessage }

    /// True until the current answer has fully ended (including while stopping).
    var isGenerating: Bool { phase != .idle }

    private let service: HybridLLMService
    private var generationTask: Task<Void, Never>?
    private var run = 0
    private var observers: [NSObjectProtocol] = []

    init(service: HybridLLMService? = nil) {
        self.service = service ?? .shared
        // A model switch clears the screen.
        observers.append(NotificationCenter.default.addObserver(forName: .modelDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reset() }
        })
        // The 24-hour cleanup removes questions asked more than 24 hours ago.
        for name in [Notification.Name.clearAllConversationData, .removeOldQuestions] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.removeOldTurns() }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// `withFile`: send the attached file too (voice mode doesn't: its
    /// screen doesn't show the file, and spoken questions are usually not about it).
    func send(_ text: String, withFile: Bool = true) {
        var document: AttachedFile?
        if withFile, case .ready(let file) = attachment { document = file }
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, document != nil { trimmed = NSLocalizedString("Summarize this file.", comment: "") }
        guard !trimmed.isEmpty, phase == .idle, !isReadingAttachment else { return }
        // The file stays attached, so follow-up questions use it too, until
        // it's removed or replaced.
        if document != nil { attachmentAsked = true }
        // Earlier questions and answers, so the model can follow the
        // conversation. Turns that ended with no answer are left out.
        let history = turns
            .filter { !$0.answer.isEmpty }
            .map { ChatExchange(question: $0.question, answer: $0.answer) }
        run += 1
        let thisRun = run
        let index = turns.count
        turns.append(Turn(id: thisRun, question: trimmed, attachmentName: document?.name))
        phase = .generating
        FeedbackService.shared.playHaptic(.light)

        let service = self.service
        generationTask = Task { [weak self] in
            var notice: String?
            var stopped = false
            do {
                let outcome = try await service.generateResponse(userText: trimmed, history: history, document: document) { token in
                    await MainActor.run {
                        guard let self, self.run == thisRun else { return }
                        self.turns[index].answer += token
                    }
                }
                if outcome == .truncated {
                    notice = LLMServiceError.tokenLimitReached.localizedDescription
                }
            } catch is CancellationError {
                // Stopped (by the user, or by leaving the app): keep what streamed.
                stopped = true
            } catch {
                // After Stop, a failure (say, a load that was already under way
                // and then failed) is not news to the user.
                if !Task.isCancelled { notice = error.localizedDescription }
            }
            guard let self, self.run == thisRun else { return }
            if self.phase != .stopping && !stopped {
                self.turns[index].errorMessage = notice
            } else if self.turns[index].answer.isEmpty {
                // Stopped before any text showed (or while hidden reasoning ran).
                self.turns[index].errorMessage = NSLocalizedString("Stopped.", comment: "Answer stopped before any text")
            }
            self.phase = .idle
            self.generationTask = nil
            if self.oldTurnsPending { self.removeOldTurns() }
        }
    }

    func stop() {
        guard phase == .generating else { return }
        phase = .stopping
        generationTask?.cancel()
    }

    /// Shows another turn; out-of-range indexes are clamped.
    func show(_ index: Int) {
        guard !turns.isEmpty else { viewing = 0; return }
        viewing = min(max(0, index), turns.count - 1)
    }

    private var oldTurnsPending = false

    /// Drops questions asked more than 24 hours ago. Waits while an answer is
    /// being written: removing turns then would shift the index it writes to.
    func removeOldTurns(now: Date = Date()) {
        guard phase == .idle else { oldTurnsPending = true; return }
        oldTurnsPending = false
        let cutoff = now.addingTimeInterval(-24 * 60 * 60)
        if attachment != .none, attachedAt < cutoff { removeAttachment() }
        guard turns.contains(where: { $0.asked < cutoff }) else { return }
        let onScreen = turns.indices.contains(viewing) ? turns[viewing].id : nil
        turns.removeAll { $0.asked < cutoff }
        // Stay on the same question if it's kept; otherwise the oldest one left.
        show(turns.firstIndex { $0.id == onScreen } ?? 0)
    }

    /// Clears the history and abandons the current answer, if any.
    func reset() {
        if phase != .idle {
            generationTask?.cancel()
        }
        run += 1
        generationTask = nil
        phase = .idle
        turns = []
        viewing = 0
        removeAttachment()
    }
}
