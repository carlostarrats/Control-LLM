//
//  ChatSessionViewModel.swift
//  Control LLM
//
//  Slim engine binding for the minimalist one-question/one-answer chat.
//
//  idle → generating → (stopping →) idle. Send is only accepted when idle, so
//  a new answer never starts while the previous one is still winding down.
//  Each send gets a run number; tokens and completions from an older run (one
//  that was reset away) are ignored.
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

    @Published var question: String = ""       // frozen when the user sends
    @Published var answer: String = ""         // streamed in, token by token
    @Published var errorMessage: String?
    @Published private(set) var phase: Phase = .idle

    /// True until the current answer has fully ended (including while stopping).
    var isGenerating: Bool { phase != .idle }

    private let service: HybridLLMService
    private var generationTask: Task<Void, Never>?
    private var run = 0
    private var observers: [NSObjectProtocol] = []

    init(service: HybridLLMService? = nil) {
        self.service = service ?? .shared
        // A model switch or the 24-hour data cleanup clears the screen.
        for name in [Notification.Name.modelDidChange, .clearAllConversationData] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reset() }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, phase == .idle else { return }
        run += 1
        let thisRun = run
        question = trimmed
        answer = ""
        errorMessage = nil
        phase = .generating
        FeedbackService.shared.playHaptic(.light)

        let service = self.service
        generationTask = Task { [weak self] in
            var failure: Error?
            do {
                try await service.generateResponse(userText: trimmed, history: nil) { token in
                    await MainActor.run {
                        guard let self, self.run == thisRun else { return }
                        self.answer += token
                    }
                }
            } catch is CancellationError {
                // Stopped: keep whatever streamed so far.
            } catch {
                failure = error
            }
            guard let self, self.run == thisRun else { return }
            if let failure { self.errorMessage = failure.localizedDescription }
            self.phase = .idle
            self.generationTask = nil
        }
    }

    func stop() {
        guard phase == .generating else { return }
        phase = .stopping
        generationTask?.cancel()
        service.stopGeneration()
    }

    /// Clears the screen and abandons the current answer, if any.
    func reset() {
        if phase != .idle {
            generationTask?.cancel()
            service.stopGeneration()
        }
        run += 1
        generationTask = nil
        phase = .idle
        question = ""
        answer = ""
        errorMessage = nil
    }
}
