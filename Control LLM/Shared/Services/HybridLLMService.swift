import Foundation

@MainActor
final class HybridLLMService: ObservableObject {
    static let shared = HybridLLMService()
    
    @Published var isModelLoaded = false
    @Published var currentModelFilename: String?
    
    private let llamaCppService = LLMService.shared
    
    // Add cancellation support
    private var currentGenerationTask: Task<Void, Error>?
    
    // CRITICAL FIX: Add async-safe semaphore to prevent concurrent access to generateResponse
    private let serviceSemaphore = AsyncSemaphore(value: 1)
    
    private init() {}
    
    // MARK: - Model Loading
    
    func loadSelectedModel() async throws {
        guard let modelFilename = ModelManager.shared.getSelectedModelFilename() else {
            throw HybridLLMError.noModelSelected
        }
        
        // RACE CONDITION FIX: Check if this exact model is already loaded
        if isModelLoaded && currentModelFilename == modelFilename {
            return
        }
        
        try await llamaCppService.loadModel(modelFilename)
        
        // Update state
        await MainActor.run {
            self.currentModelFilename = modelFilename
            self.isModelLoaded = true
        }
        
    }
    
    func forceUnloadModel() async throws {
        
        // PERFORMANCE FIX: Cancel any ongoing generation before unloading
        currentGenerationTask?.cancel()
        currentGenerationTask = nil
        
        try await llamaCppService.forceUnloadModel()
        
        await MainActor.run {
            self.currentModelFilename = nil
            self.isModelLoaded = false
        }
    }
    
    // PERFORMANCE FIX: Add proper cleanup method
    func cleanup() {
        currentGenerationTask?.cancel()
        currentGenerationTask = nil
    }
    
    // MARK: - Text Generation
    
    func generateResponse(
        userText: String,
        history: [ChatMessage]? = nil,
        useRawPrompt: Bool = false,
        maxTokens: Int = 2048,
        onToken: @escaping (String) async -> Void
    ) async throws {
        // CRITICAL FIX: Use async semaphore to prevent concurrent access
        await serviceSemaphore.wait()
        
        do {
            guard isModelLoaded else {
                throw HybridLLMError.modelNotLoaded
            }

        // Cancel any existing generation task
        currentGenerationTask?.cancel()
        
        // DEBUG: Log the useRawPrompt parameter
        
        // Create new cancellable task for generation
        currentGenerationTask = Task { [weak self, useRawPrompt] in
            guard let self = self else { return }
            
            // Donate the user's prompt to Shortcuts
            ShortcutsIntegrationHelper.shared.donateMessageSent(message: userText)
            
            
            do {
                if useRawPrompt {
                    try await llamaCppService.chatRaw(
                        prompt: userText,
                        maxTokens: maxTokens,
                        onToken: { partialResponse in
                            if Task.isCancelled { return }
                            await onToken(partialResponse)
                        }
                    )
                } else {
                    try await llamaCppService.chat(
                        user: userText,
                        history: history,
                        maxTokens: maxTokens,
                        onToken: { partialResponse in
                            if Task.isCancelled { return }
                            await onToken(partialResponse)
                        }
                    )
                }
            } catch {
                // Only log error if not cancelled
                if !Task.isCancelled {
                    throw error
                }
            }
        }
        
        // Wait for the task to complete or be cancelled
        _ = try? await currentGenerationTask?.value
        
        // Signal semaphore after successful completion
        await serviceSemaphore.signal()
        
    } catch {
        // Signal semaphore before re-throwing the error
        await serviceSemaphore.signal()
        throw error
    }
    }
    
    // CRITICAL FIX: Add function to ensure model state is clean on app state change
    func ensureModelStateIsClean() async {
        if isModelLoaded {
            do {
                try await forceUnloadModel()
            } catch {
                NSLog("HybridLLMService: Failed to force unload model on cleanup: \(error.localizedDescription)")
            }
        }
    }
    
    // MARK: - Non-streaming Generation (for PDF processing)
    
    func generateResponseSync(
        userText: String,
        history: [ChatMessage]? = nil,
        useRawPrompt: Bool = false,
        maxTokens: Int = 2048
    ) async throws -> String {
        // CRITICAL FIX: Use async semaphore to prevent concurrent access
        await serviceSemaphore.wait()
        
        do {
            guard isModelLoaded else {
                throw HybridLLMError.modelNotLoaded
            }
            
            
            var result = ""
            
            if useRawPrompt {
                try await llamaCppService.chatRaw(
                    prompt: userText,
                    maxTokens: maxTokens,
                    onToken: { partialResponse in
                        result += partialResponse
                    }
                )
            } else {
                try await llamaCppService.chat(
                    user: userText,
                    history: history,
                    maxTokens: maxTokens,
                    onToken: { partialResponse in
                        result += partialResponse
                    }
                )
            }
            
            // Signal semaphore after successful completion
            await serviceSemaphore.signal()
            return result
            
        } catch {
            // Signal semaphore before re-throwing the error
            await serviceSemaphore.signal()
            throw error
        }
    }
    
    // MARK: - Cancellation Support (Phase 4: Enhanced Reliability)
    
    func stopGeneration() {
        // CRITICAL DEBUG: Log what's calling HybridLLMService.stopGeneration
        NSLog("HybridLLMService: ⚠️ stopGeneration() called")
        NSLog("HybridLLMService: Call stack trace:")
        Thread.callStackSymbols.enumerated().forEach { index, symbol in
            NSLog("HybridLLMService: [\(index)] \(symbol)")
        }
        NSLog("HybridLLMService: ⚠️ End of call stack trace")
        
        // Cancel the current generation task
        currentGenerationTask?.cancel()
        currentGenerationTask = nil
        
        // Cancel the underlying LLM generation
        llamaCppService.cancelGeneration()
        
        // Wait briefly for cancellation to take effect
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Constants.maxCancellationWaitTime) * 1_000_000)
            
            // Verify cancellation took effect
            if currentGenerationTask != nil {
                currentGenerationTask?.cancel()
                currentGenerationTask = nil
            }
        }
    }
    
    // MARK: - Status Methods
    
    func getCurrentEngineInfo() -> String {
        if !isModelLoaded {
            return NSLocalizedString("No model loaded", comment: "")
        }
        
        return "llama.cpp: \(currentModelFilename ?? NSLocalizedString("Unknown", comment: ""))"
    }
}

// MARK: - Error Types

enum HybridLLMError: Error {
    case noModelSelected
    case modelNotLoaded
    case llamaCppError(Error)
    
    var localizedDescription: String {
        switch self {
        case .noModelSelected:
            return NSLocalizedString("No model selected", comment: "")
        case .modelNotLoaded:
            return NSLocalizedString("Model not loaded", comment: "")
        case .llamaCppError(let error):
            return String(format: NSLocalizedString("llama.cpp error: %@", comment: ""), error.localizedDescription)
        }
    }
}
