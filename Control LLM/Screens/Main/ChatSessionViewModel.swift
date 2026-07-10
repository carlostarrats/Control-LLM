//
//  ChatSessionViewModel.swift
//  Control LLM
//
//  Slim engine binding for the minimalist one-question/one-answer chat.
//  Replaces the old MainViewModel/ChatViewModel/latestToken machinery.
//

import Foundation
import Combine

@MainActor
final class ChatSessionViewModel: ObservableObject {
    @Published var question: String = ""       // frozen when the user sends
    @Published var answer: String = ""         // streamed in, token by token
    @Published var isGenerating: Bool = false
    @Published var errorMessage: String?

    private var generationTask: Task<Void, Never>?

    init() {
        NotificationCenter.default.addObserver(forName: .modelDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reset() }
        }
    }

    func send(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isGenerating else { return }
        question = trimmed
        answer = ""
        errorMessage = nil
        isGenerating = true
        FeedbackService.shared.playHaptic(.light)
        generationTask = Task { [weak self] in
            do {
                try await HybridLLMService.shared.loadSelectedModel()
                try await HybridLLMService.shared.generateResponse(userText: trimmed, history: nil) { token in
                    await MainActor.run { self?.answer += token }
                }
            } catch is CancellationError {
                // user stopped; keep whatever streamed so far
            } catch {
                await MainActor.run { self?.errorMessage = error.localizedDescription }
            }
            await MainActor.run { self?.isGenerating = false }
        }
    }

    func stop() {
        generationTask?.cancel()
        HybridLLMService.shared.stopGeneration()
        isGenerating = false
    }

    func reset() {
        stop()
        question = ""
        answer = ""
        errorMessage = nil
    }
}
