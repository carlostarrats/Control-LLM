import Foundation

/// The app's single entry point to the model: loading, generating, stopping.
///
/// Owns the model and generation state machines on the main actor. Every
/// operation that touches the engine (load, generate, unload) runs one at a
/// time through `operationLock`, so a model switch, a background unload and a
/// generation can never interleave. Callers get errors thrown back to them;
/// nothing is swallowed.
///
///   model:      unloaded → loading → loaded → unloading → unloaded
///   generation: idle → loading → generating (→ stopping) → idle
@MainActor
final class HybridLLMService: ObservableObject {
    static let shared = HybridLLMService(engine: LLMService.shared, observesAppEvents: true)

    enum ModelState: Equatable {
        case unloaded
        case loading(String)
        case loaded(String)
        case unloading
    }

    enum GenerationState: Equatable {
        case idle
        case loading(UInt64)
        case generating(UInt64)
        case stopping(UInt64)
    }

    @Published private(set) var modelState: ModelState = .unloaded
    @Published private(set) var generationState: GenerationState = .idle
    /// Average wall-clock time of completed answers, persisted across launches.
    @Published private(set) var averageResponseDuration: TimeInterval = 0

    var isModelLoaded: Bool {
        if case .loaded = modelState { return true }
        return false
    }

    var currentModelFilename: String? {
        if case .loaded(let filename) = modelState { return filename }
        return nil
    }

    private let engine: InferenceEngine
    private let selectedModelFilename: @MainActor () -> String?
    private let observesAppEvents: Bool
    private let operationLock = AsyncSemaphore(value: 1)
    private var nextGenerationID: UInt64 = 0
    private var latency = ResponseLatency()

    init(engine: InferenceEngine,
         selectedModelFilename: @escaping @MainActor () -> String? = { ModelManager.shared.getSelectedModelFilename() },
         observesAppEvents: Bool = false) {
        self.engine = engine
        self.selectedModelFilename = selectedModelFilename
        self.observesAppEvents = observesAppEvents
        guard observesAppEvents else { return }

        latency = ResponseLatency.load()
        averageResponseDuration = latency.average
        NotificationCenter.default.addObserver(forName: .modelDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.selectedModelDidChange() }
        }
    }

    // MARK: - Model

    /// Loads the selected model if it is not already loaded.
    func loadSelectedModel() async throws {
        try await serialized { try await self.ensureSelectedModelLoaded() }
    }

    /// Loads the selected model ahead of the first message (launch, model switch).
    /// A failure here is only logged: the next send retries the load and reports it.
    func preloadSelectedModel() async {
        do {
            try await loadSelectedModel()
        } catch {
            SecureLogger.log("HybridLLMService: preload failed: \(error.localizedDescription)")
        }
    }

    func forceUnloadModel() async throws {
        engine.cancelAllGenerations()
        await serialized { await self.unloadLocked() }
    }

    /// The app moved to the background: stop any answer, then free the model's memory.
    func handleEnteredBackground() async {
        stopGeneration()
        await serialized {
            if self.modelState != .unloaded { await self.unloadLocked() }
        }
    }

    /// The user picked another model, or the selected one was deleted (selection
    /// cleared): stop any answer, then load the new selection or unload.
    func selectedModelDidChange() async {
        stopGeneration()
        await serialized {
            guard self.selectedModelFilename() != nil else {
                // Selection cleared (e.g. the selected model was deleted).
                await self.unloadLocked()
                return
            }
            do {
                try await self.ensureSelectedModelLoaded()
            } catch {
                SecureLogger.log("HybridLLMService: loading the newly selected model failed: \(error.localizedDescription)")
            }
        }
    }

    /// Caller holds `operationLock`.
    private func ensureSelectedModelLoaded() async throws {
        guard let filename = selectedModelFilename() else { throw HybridLLMError.noModelSelected }
        if modelState == .loaded(filename) { return }
        modelState = .loading(filename)
        do {
            try await engine.load(filename)
            modelState = .loaded(filename)
        } catch {
            // The engine frees the previous model before loading, so nothing is loaded now.
            modelState = .unloaded
            throw error
        }
    }

    /// Caller holds `operationLock`.
    private func unloadLocked() async {
        modelState = .unloading
        await engine.unload()
        modelState = .unloaded
    }

    // MARK: - Generation

    /// Streams an answer to `onToken` in order, loading the selected model first
    /// if needed. Throws `CancellationError` if the calling task is cancelled
    /// (Stop), and every engine error otherwise.
    func generateResponse(
        userText: String,
        history: [ChatMessage]? = nil,
        useRawPrompt: Bool = false,
        maxTokens: Int = 2048,
        onToken: @escaping (String) async -> Void
    ) async throws {
        try await serialized {
            nextGenerationID += 1
            let id = nextGenerationID
            defer { generationState = .idle }

            try Task.checkCancellation()
            generationState = .loading(id)
            try await ensureSelectedModelLoaded()
            // Stop during the load: don't start generating once it finishes.
            try Task.checkCancellation()
            if generationState == .stopping(id) { throw CancellationError() }

            generationState = .generating(id)
            ShortcutsIntegrationHelper.shared.donateMessageSent(message: userText)

            let started = Date()
            let request: GenerationRequest = useRawPrompt ? .raw(userText) : .chat(user: userText, history: history)
            for try await piece in engine.generate(request, maxTokens: maxTokens) {
                try Task.checkCancellation()
                await onToken(piece)
            }
            try Task.checkCancellation()
            recordLatency(Date().timeIntervalSince(started))
        }
    }

    /// Collects a whole answer (PDF chunks, Shortcuts).
    func generateResponseSync(
        userText: String,
        history: [ChatMessage]? = nil,
        useRawPrompt: Bool = false,
        maxTokens: Int = 2048
    ) async throws -> String {
        var result = ""
        try await generateResponse(userText: userText, history: history, useRawPrompt: useRawPrompt, maxTokens: maxTokens) { piece in
            result += piece
        }
        return result
    }

    /// Stops the current answer, including one still waiting for its model to
    /// load. `generateResponse` then throws `CancellationError`. The engine may
    /// need a moment to notice; its queue finishes that work before running
    /// anything else, so a new request can never overlap the stopped one.
    func stopGeneration() {
        engine.cancelAllGenerations()
        switch generationState {
        case .loading(let id), .generating(let id):
            generationState = .stopping(id)
        case .idle, .stopping:
            break
        }
    }

    // MARK: - Helpers

    private func serialized<T>(_ body: () async throws -> T) async rethrows -> T {
        await operationLock.wait()
        do {
            let result = try await body()
            await operationLock.signal()
            return result
        } catch {
            await operationLock.signal()
            throw error
        }
    }

    private func recordLatency(_ seconds: TimeInterval) {
        guard observesAppEvents else { return }
        latency.record(seconds)
        latency.save()
        averageResponseDuration = latency.average
    }
}

/// Running average of answer times, stored with the keys the old ChatViewModel used.
private struct ResponseLatency {
    var total: TimeInterval = 0
    var count = 0
    var average: TimeInterval { count > 0 ? total / Double(count) : 0 }

    mutating func record(_ seconds: TimeInterval) {
        total += seconds
        count += 1
    }

    static func load() -> ResponseLatency {
        ResponseLatency(total: SecureStorage.retrieveDouble(forKey: "TotalResponseTime") ?? 0,
                        count: SecureStorage.retrieveInt(forKey: "ResponseCount") ?? 0)
    }

    func save() {
        SecureStorage.storeDouble(average, forKey: "AverageResponseTime")
        SecureStorage.storeDouble(total, forKey: "TotalResponseTime")
        SecureStorage.storeInt(count, forKey: "ResponseCount")
    }
}

// MARK: - Error Types

enum HybridLLMError: LocalizedError {
    case noModelSelected

    var errorDescription: String? {
        switch self {
        case .noModelSelected:
            return NSLocalizedString("No model selected", comment: "")
        }
    }
}
