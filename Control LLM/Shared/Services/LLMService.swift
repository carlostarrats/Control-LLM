import Foundation

/// What to generate from: a chat turn (rendered through the model's chat
/// template) or a prompt passed to the model as-is.
enum GenerationRequest: Equatable {
    case chat(user: String, history: [ChatMessage]?)
    case raw(String)
}

/// The engine as `HybridLLMService` sees it. `LLMService` is the real one;
/// tests substitute a fake so the state machine can be tested without a model.
protocol InferenceEngine: AnyObject, Sendable {
    /// Loads `filename`, replacing whatever model is loaded. No-op if it is already loaded.
    func load(_ filename: String) async throws
    /// Frees the loaded model, if any.
    func unload() async
    /// Streams the answer in order. Cancelling the consuming task (or dropping the
    /// stream) cancels the generation.
    func generate(_ request: GenerationRequest, maxTokens: Int) -> AsyncThrowingStream<String, Error>
    /// Cancels the running generation and any that are queued.
    func cancelAllGenerations()
}

enum LLMServiceError: LocalizedError, Equatable {
    case modelFileNotFound
    case modelLoadFailed
    case contextCreationFailed
    case modelNotLoaded
    case emptyPrompt
    case invalidInput(String)
    case promptTooLong
    case outOfMemory
    case tokenLimitReached
    case generationFailed

    var errorDescription: String? {
        switch self {
        case .modelFileNotFound:
            return "The selected model file could not be found. Try downloading it again."
        case .modelLoadFailed:
            return "The model failed to load. Try again, or choose a smaller model."
        case .contextCreationFailed:
            return "The model loaded but could not start. Try again, or choose a smaller model."
        case .modelNotLoaded:
            return "The model is not loaded. Please try again."
        case .emptyPrompt:
            return "Please type a message first."
        case .invalidInput(let reason):
            return reason
        case .promptTooLong:
            return "That message is too long for this model. Please shorten it."
        case .outOfMemory:
            return "The model ran out of memory while generating. Try a smaller model or a shorter prompt."
        case .tokenLimitReached:
            return "The answer was cut off because it reached this model's length limit."
        case .generationFailed:
            return "The model stopped unexpectedly. Please try again."
        }
    }
}

/// How many tokens a generation may produce, given the context window.
/// The bridge applies the same rule; this copy lets Swift fail fast with a clear
/// error and is the unit-testable statement of the policy.
enum GenerationBudget {
    /// Smallest answer worth starting a generation for (matches kMinResponseTokens in the bridge).
    static let minResponseTokens = 32

    static func maxNewTokens(contextSize: Int, promptTokens: Int, requested: Int) throws -> Int {
        guard contextSize > 0, promptTokens > 0 else { throw LLMServiceError.modelNotLoaded }
        guard promptTokens <= contextSize - minResponseTokens else { throw LLMServiceError.promptTooLong }
        return min(requested, contextSize - promptTokens)
    }
}

/// Error markers the bridge sends through the stream callback (kMarker* in LlamaCppBridge.mm).
enum BridgeMarker: String {
    case tokenLimit = "__TOKEN_LIMIT_REACHED__"
    case outOfMemory = "__MEMORY_ALLOCATION_FAILED__"
    case promptTooLong = "__PROMPT_TOO_LONG__"
    case notLoaded = "__MODEL_NOT_LOADED__"
    case decodeFailed = "__DECODE_FAILED__"

    var error: LLMServiceError {
        switch self {
        case .tokenLimit: return .tokenLimitReached
        case .outOfMemory: return .outOfMemory
        case .promptTooLong: return .promptTooLong
        case .notLoaded: return .modelNotLoaded
        case .decodeFailed: return .generationFailed
        }
    }
}

/// Sole owner of the llama.cpp model and context.
///
/// Every bridge call that touches them (load, free, tokenize, template,
/// generate) runs on `engineQueue`, a serial queue, so a free can never overlap
/// a generation and no pointer is used after it is freed. The pointers and the
/// loaded filename are only read or written on that queue.
///
/// Cancellation is the one thing that crosses threads: it sets the bridge's
/// atomic flag (and records the request under `cancelLock`) without waiting, so
/// Stop never blocks the caller. Stop does not unload the model.
final class LLMService: InferenceEngine, @unchecked Sendable {
    static let shared = LLMService()

    private let engineQueue = DispatchQueue(label: "app.carlostarrats.control-llm.engine", qos: .userInitiated)

    // Confined to engineQueue.
    private var llamaModel: UnsafeMutableRawPointer?
    private var llamaContext: UnsafeMutableRawPointer?
    private var loadedFilename: String?

    // Guarded by cancelLock.
    private let cancelLock = NSLock()
    private var nextGenerationID: UInt64 = 0
    private var liveGenerations: Set<UInt64> = []
    private var cancelledGenerations: Set<UInt64> = []
    private var runningGeneration: UInt64?

    private init() {}

    // MARK: - Model lifecycle

    func load(_ filename: String) async throws {
        if await onEngine({ self.loadedFilename == filename && self.llamaContext != nil }) {
            return
        }
        let url = try Self.findModelFile(for: filename)
        _ = try await ModelValidationService.shared.performComprehensiveValidation(at: url)
        try await onEngineThrowing { try self.loadOnEngine(path: url.path, filename: filename) }
    }

    func unload() async {
        await onEngine { self.freeOnEngine() }
    }

    private func loadOnEngine(path: String, filename: String) throws {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        if loadedFilename == filename && llamaContext != nil { return }

        freeOnEngine()
        SecureLogger.log("LLMService: loading \(filename)")

        guard let model = path.withCString({ llm_bridge_load_model($0) }) else {
            throw LLMServiceError.modelLoadFailed
        }
        guard let context = llm_bridge_create_context(model) else {
            llm_bridge_free_model(model)
            throw LLMServiceError.contextCreationFailed
        }
        llamaModel = model
        llamaContext = context
        loadedFilename = filename
    }

    private func freeOnEngine() {
        dispatchPrecondition(condition: .onQueue(engineQueue))
        if let context = llamaContext { llm_bridge_free_context(context) }
        if let model = llamaModel { llm_bridge_free_model(model) }
        llamaContext = nil
        llamaModel = nil
        loadedFilename = nil
    }

    private static func findModelFile(for filename: String) throws -> URL {
        if let modelsDir = Bundle.main.url(forResource: "Models", withExtension: nil) {
            let url = modelsDir.appendingPathComponent("\(filename).gguf")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if let url = Bundle.main.url(forResource: filename, withExtension: "gguf") {
            return url
        }
        if let docsDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = docsDir.appendingPathComponent("Models", isDirectory: true).appendingPathComponent("\(filename).gguf")
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        throw LLMServiceError.modelFileNotFound
    }

    // MARK: - Generation

    func generate(_ request: GenerationRequest, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        let id = registerGeneration()
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] termination in
                if case .cancelled = termination { self?.cancelGeneration(id) }
            }
            engineQueue.async {
                self.runGeneration(id: id, request: request, maxTokens: maxTokens, continuation: continuation)
            }
        }
    }

    func cancelAllGenerations() {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        cancelledGenerations.formUnion(liveGenerations)
        if runningGeneration != nil { llm_bridge_cancel_generation() }
    }

    private func cancelGeneration(_ id: UInt64) {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        guard liveGenerations.contains(id) else { return }
        cancelledGenerations.insert(id)
        if runningGeneration == id { llm_bridge_cancel_generation() }
    }

    private func registerGeneration() -> UInt64 {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        nextGenerationID += 1
        liveGenerations.insert(nextGenerationID)
        return nextGenerationID
    }

    /// Marks `id` as running and clears the bridge's cancel flag, unless `id`
    /// was cancelled while queued. Doing both under the lock means a cancel
    /// either lands before this (and the run is skipped) or after it (and the
    /// bridge sees the flag).
    private func startRunning(_ id: UInt64) -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        guard !cancelledGenerations.contains(id) else { return false }
        runningGeneration = id
        llm_bridge_reset_cancellation()
        return true
    }

    /// Forgets `id` and reports whether it was cancelled.
    private func finishGeneration(_ id: UInt64) -> Bool {
        cancelLock.lock()
        defer { cancelLock.unlock() }
        let wasCancelled = cancelledGenerations.contains(id)
        liveGenerations.remove(id)
        cancelledGenerations.remove(id)
        if runningGeneration == id { runningGeneration = nil }
        return wasCancelled
    }

    private func runGeneration(id: UInt64, request: GenerationRequest, maxTokens: Int,
                               continuation: AsyncThrowingStream<String, Error>.Continuation) {
        dispatchPrecondition(condition: .onQueue(engineQueue))

        guard startRunning(id) else {
            _ = finishGeneration(id)
            continuation.finish(throwing: CancellationError())
            return
        }

        var failure: Error?
        var filter = ModelOutputFilter()
        do {
            guard let context = llamaContext, let filename = loadedFilename else {
                throw LLMServiceError.modelNotLoaded
            }
            let prompt = try renderPrompt(request, filename: filename)
            let promptTokens = Int(prompt.withCString { llm_bridge_count_tokens(context, $0) })
            let budget = try GenerationBudget.maxNewTokens(
                contextSize: Int(llm_bridge_get_context_size(context)),
                promptTokens: promptTokens,
                requested: maxTokens)
            SecureLogger.log("LLMService: prompt \(promptTokens) tokens, budget \(budget) of \(maxTokens) requested")

            var marker: BridgeMarker?
            filename.withCString { namePtr in
                prompt.withCString { promptPtr in
                    // Synchronous: the bridge calls this block for every piece and
                    // returns once it has sent NULL.
                    llm_bridge_generate_stream_block(context, namePtr, promptPtr, { piece in
                        guard let piece else { return }
                        let length = strlen(piece)
                        if length > 4, piece[0] == 0x5F, piece[1] == 0x5F,
                           let found = BridgeMarker(rawValue: String(cString: piece)) {
                            marker = found
                            return
                        }
                        let bytes = Array(UnsafeBufferPointer(start: UnsafeRawPointer(piece).assumingMemoryBound(to: UInt8.self), count: length))
                        let text = filter.feed(bytes)
                        if !text.isEmpty { continuation.yield(text) }
                    }, Int32(budget))
                }
            }
            if let marker { failure = marker.error }
        } catch {
            failure = error
        }

        let tail = filter.finish()
        if !tail.isEmpty { continuation.yield(tail) }

        if finishGeneration(id) {
            continuation.finish(throwing: CancellationError())
        } else if let failure {
            continuation.finish(throwing: failure)
        } else {
            continuation.finish()
        }
    }

    // MARK: - Prompt building (engine queue)

    private func renderPrompt(_ request: GenerationRequest, filename: String) throws -> String {
        switch request {
        case .raw(let text):
            let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !prompt.isEmpty else { throw LLMServiceError.emptyPrompt }
            return prompt
        case .chat(let user, let history):
            let processed: String
            do {
                processed = try InputValidator.validateAndSanitizeInput(user)
                if let history { try InputValidator.validateHistory(history) }
            } catch let error as ValidationError {
                throw LLMServiceError.invalidInput(error.localizedDescription)
            }
            return try buildChatPrompt(userText: processed, history: history, filename: filename)
        }
    }

    private func buildChatPrompt(userText: String, history: [ChatMessage]?, filename: String) throws -> String {
        let isQwen3 = filename.lowercased().contains("qwen3")
        // Qwen3 thinking is off by default; "enable_thinking=False" in the text is stripped.
        let userText = isQwen3
            ? userText.replacingOccurrences(of: "enable_thinking=False", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            : userText

        var systemPrompt = InputValidator.sanitizeSystemPrompt(NSLocalizedString("LLM System Prompt", comment: ""))
        if isQwen3 {
            systemPrompt += "\n\nIMPORTANT: Use enable_thinking=False. Do not use <think> tags or internal reasoning. Respond directly and concisely."
        }

        let prompt = try applyChatTemplate(userText: userText, history: history, systemPrompt: systemPrompt)
        // What Qwen3's own template emits for enable_thinking=False: an empty think block.
        return isQwen3 ? prompt + "<think>\n\n</think>\n\n" : prompt
    }

    private func applyChatTemplate(userText: String, history: [ChatMessage]?, systemPrompt: String) throws -> String {
        guard !userText.isEmpty else { throw LLMServiceError.emptyPrompt }

        var roles = ["system"]
        var contents = [systemPrompt]
        for message in history ?? [] {
            roles.append(message.isUser ? "user" : "assistant")
            contents.append(message.content)
        }
        roles.append("user")
        contents.append(userText)

        let sanitized = contents.map { content -> String in
            let cleaned = content
                .replacingOccurrences(of: "\0", with: "")
                .replacingOccurrences(of: "\r", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "[Content removed for safety]" : cleaned
        }

        let rolePtrs: [UnsafePointer<CChar>?] = roles.map { UnsafePointer(strdup($0)) }
        let contentPtrs: [UnsafePointer<CChar>?] = sanitized.map { UnsafePointer(strdup($0)) }
        defer {
            rolePtrs.forEach { free(UnsafeMutablePointer(mutating: $0)) }
            contentPtrs.forEach { free(UnsafeMutablePointer(mutating: $0)) }
        }

        let bufferLength = 32768
        var buffer = [CChar](repeating: 0, count: bufferLength)
        let written = rolePtrs.withUnsafeBufferPointer { roleBuf in
            contentPtrs.withUnsafeBufferPointer { contentBuf in
                Int(llm_bridge_apply_chat_template_messages(roleBuf.baseAddress, contentBuf.baseAddress,
                                                            Int32(sanitized.count), true, &buffer, Int32(bufferLength)))
            }
        }
        // Negative means the buffer was too small: far beyond any context window here.
        if written < 0 || written >= bufferLength { throw LLMServiceError.promptTooLong }
        guard written > 0 else { throw LLMServiceError.modelNotLoaded }
        return String(cString: buffer)
    }

    // MARK: - Queue helper

    private func onEngineThrowing<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            engineQueue.async { continuation.resume(with: Result { try work() }) }
        }
    }

    private func onEngine<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            engineQueue.async { continuation.resume(returning: work()) }
        }
    }
}
