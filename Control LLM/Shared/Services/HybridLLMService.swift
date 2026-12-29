import Foundation

/// The app's single entry point to the model: loading, generating, stopping.
///
/// Owns the model and generation state machines on the main actor. Every
/// operation that touches the engine (load, generate, unload) runs one at a
/// time through `operationLock`, so a model switch, a background unload and a
/// generation can never interleave. Callers get errors thrown back to them;
/// nothing is swallowed.
///
/// Stopping is scoped: cancelling the Task that called `generateResponse` stops
/// that answer only. Leaving for the background or changing the model stops
/// everything, including requests still waiting their turn.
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

    /// How an answer ended, when it ended without an error.
    enum GenerationOutcome: Equatable {
        case complete
        /// The model hit its length limit; the text so far is the answer.
        case truncated
    }

    enum GenerationState: Equatable {
        case idle
        case loading(UInt64)
        case generating(UInt64)
        case stopping(UInt64)
    }

    @Published private(set) var modelState: ModelState = .unloaded
    @Published private(set) var generationState: GenerationState = .idle
    /// Average time from the start of an answer to its first word, over the
    /// last 20 answers (kept across launches). Model loading isn't counted.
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
    /// Bumped when everything is stopped (background, model change). A request
    /// that was waiting for `operationLock` across a bump gives up instead of
    /// reloading the model the bump just freed.
    private var epoch: UInt64 = 0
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

    /// The app moved to the background: stop every answer, then free the model's
    /// memory. Unloads even if the state says nothing is loaded, so the engine
    /// can never keep a model this service has lost track of.
    func handleEnteredBackground() async {
        stopAllGenerations()
        await serialized { await self.unloadLocked() }
    }

    /// The user picked another model, or the selected one was deleted (selection
    /// cleared): stop any answer, then load the new selection or unload.
    func selectedModelDidChange() async {
        stopAllGenerations()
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
            // The engine may have failed before freeing the previous model (file
            // missing, validation failed), so free it now: the state must say
            // .unloaded only when the engine really holds nothing.
            await engine.unload()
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

    /// Streams an answer to `onToken` in order, following on from `history`
    /// (this chat's earlier questions and answers), loading the selected model first
    /// if needed. Returns `.truncated` if the model hit its length limit (the
    /// streamed text is still the answer). Throws `CancellationError` if the
    /// calling task is cancelled (Stop) or everything was stopped, and every
    /// other engine error.
    @discardableResult
    func generateResponse(
        userText: String,
        history: [ChatExchange] = [],
        document: AttachedFile? = nil,
        maxTokens: Int = 2048,
        onToken: @escaping (String) async -> Void
    ) async throws -> GenerationOutcome {
        let epochAtCall = epoch
        return try await serialized {
            nextGenerationID += 1
            let id = nextGenerationID
            defer { generationState = .idle }

            // Background or a model change happened while this waited its turn.
            guard epoch == epochAtCall else { throw CancellationError() }
            try Task.checkCancellation()
            generationState = .loading(id)

            return try await withTaskCancellationHandler {
                try await ensureSelectedModelLoaded()
                // Stopped during the load: don't start generating once it finishes.
                try Task.checkCancellation()
                if generationState == .stopping(id) || epoch != epochAtCall { throw CancellationError() }

                generationState = .generating(id)
                ShortcutsIntegrationHelper.shared.donateMessageSent(message: userText)

                let started = Date()
                var firstWord: TimeInterval?
                var outcome = GenerationOutcome.complete
                do {
                    for try await piece in engine.generate(userText, history: history, document: document, maxTokens: maxTokens) {
                        try Task.checkCancellation()
                        if firstWord == nil {
                            // Recorded now, so a stopped answer still counts.
                            let seconds = Date().timeIntervalSince(started)
                            firstWord = seconds
                            recordLatency(seconds)
                        }
                        await onToken(piece)
                    }
                } catch LLMServiceError.tokenLimitReached {
                    outcome = .truncated
                }
                try Task.checkCancellation()
                return outcome
            } onCancel: {
                Task { @MainActor in self.markStopping(id) }
            }
        }
    }

    /// Stops every answer, including ones still loading or waiting their turn.
    /// Their `generateResponse` calls throw `CancellationError`. The engine may
    /// need a moment to notice; its queue finishes that work before running
    /// anything else, so a new request can never overlap a stopped one.
    private func stopAllGenerations() {
        epoch += 1
        engine.cancelAllGenerations()
        switch generationState {
        case .loading(let id), .generating(let id):
            generationState = .stopping(id)
        case .idle, .stopping:
            break
        }
    }

    private func markStopping(_ id: UInt64) {
        if generationState == .loading(id) || generationState == .generating(id) {
            generationState = .stopping(id)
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

/// Time to first word for the most recent answers. Stored under new keys:
/// the old ones held whole-answer times, which aren't comparable.
private struct ResponseLatency {
    static let window = 20
    var recent: [TimeInterval] = []
    var average: TimeInterval { recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count) }

    mutating func record(_ seconds: TimeInterval) {
        recent.append(seconds)
        if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
    }

    static func load() -> ResponseLatency {
        // Whole-answer times from older versions; nothing reads them now.
        for key in ["TotalResponseTime", "ResponseCount", "AverageResponseTime"] { SecureStorage.remove(forKey: key) }
        return ResponseLatency(recent: SecureStorage.retrieve([TimeInterval].self, forKey: "FirstWordLatencies") ?? [])
    }

    func save() {
        SecureStorage.store(recent, forKey: "FirstWordLatencies")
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
