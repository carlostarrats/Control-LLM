import Foundation

/// The engine as `HybridLLMService` sees it. `LLMService` is the real one;
/// tests substitute a fake so the state machine can be tested without a model.
protocol InferenceEngine: AnyObject, Sendable {
    /// Loads `filename`, replacing whatever model is loaded. No-op if it is already loaded.
    func load(_ filename: String) async throws
    /// Frees the loaded model, if any.
    func unload() async
    /// Streams the answer to `userText` (rendered through the model's chat
    /// template, after `document`'s text if there is one) in order. Cancelling
    /// the consuming task (or dropping the stream) cancels this generation only.
    func generate(_ userText: String, document: AttachedFile?, maxTokens: Int) -> AsyncThrowingStream<String, Error>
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

/// Bookkeeping for which generations exist, which are cancelled and which one
/// is running on the bridge. Not thread-safe: `LLMService` guards it with a lock.
/// Separate from the service so the rules can be tested without a model.
struct GenerationRegistry {
    private var nextID: UInt64 = 0
    private var live: Set<UInt64> = []
    private var cancelled: Set<UInt64> = []
    private(set) var running: UInt64?

    mutating func register() -> UInt64 {
        nextID += 1
        live.insert(nextID)
        return nextID
    }

    /// Marks `id` cancelled. Returns true if it is the one running on the bridge,
    /// so the caller must signal the bridge to stop.
    mutating func cancel(_ id: UInt64) -> Bool {
        guard live.contains(id) else { return false }
        cancelled.insert(id)
        return running == id
    }

    /// Cancels every live generation. Returns true if one is running on the bridge.
    mutating func cancelAll() -> Bool {
        cancelled.formUnion(live)
        return running != nil
    }

    /// Marks `id` as running, unless it was cancelled while queued (returns false).
    mutating func start(_ id: UInt64) -> Bool {
        guard !cancelled.contains(id) else { return false }
        running = id
        return true
    }

    /// Forgets `id` and reports whether it was cancelled.
    mutating func finish(_ id: UInt64) -> Bool {
        let wasCancelled = cancelled.contains(id)
        live.remove(id)
        cancelled.remove(id)
        if running == id { running = nil }
        return wasCancelled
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
    private var registry = GenerationRegistry()

    private init() {}

    // MARK: - Model lifecycle

    func load(_ filename: String) async throws {
        if await onEngine({ self.loadedFilename == filename && self.llamaContext != nil }) {
            return
        }
        let url = try Self.findModelFile(for: filename)
        guard ModelValidationService.isGGUF(at: url) else { throw LLMServiceError.modelLoadFailed }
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

    func generate(_ userText: String, document: AttachedFile?, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        let id = cancelLock.withLock { registry.register() }
        return AsyncThrowingStream { continuation in
            continuation.onTermination = { [weak self] termination in
                if case .cancelled = termination { self?.cancelGeneration(id) }
            }
            engineQueue.async {
                self.runGeneration(id: id, userText: userText, document: document, maxTokens: maxTokens, continuation: continuation)
            }
        }
    }

    func cancelAllGenerations() {
        cancelLock.withLock {
            if registry.cancelAll() { llm_bridge_cancel_generation() }
        }
    }

    private func cancelGeneration(_ id: UInt64) {
        cancelLock.withLock {
            if registry.cancel(id) { llm_bridge_cancel_generation() }
        }
    }

    /// Marks `id` as running and clears the bridge's cancel flag, unless `id`
    /// was cancelled while queued. Doing both under the lock means a cancel
    /// either lands before this (and the run is skipped) or after it (and the
    /// bridge sees the flag).
    private func startRunning(_ id: UInt64) -> Bool {
        cancelLock.withLock {
            guard registry.start(id) else { return false }
            llm_bridge_reset_cancellation()
            return true
        }
    }

    /// Forgets `id` and reports whether it was cancelled.
    private func finishGeneration(_ id: UInt64) -> Bool {
        cancelLock.withLock { registry.finish(id) }
    }

    private func runGeneration(id: UInt64, userText: String, document: AttachedFile?, maxTokens: Int,
                               continuation: AsyncThrowingStream<String, Error>.Continuation) {
        dispatchPrecondition(condition: .onQueue(engineQueue))

        guard startRunning(id) else {
            _ = finishGeneration(id)
            continuation.finish(throwing: CancellationError())
            return
        }

        var failure: Error?
        var filter = ModelOutputFilter()
        var sentFirstPiece = false
        do {
            guard let context = llamaContext, let filename = loadedFilename else {
                throw LLMServiceError.modelNotLoaded
            }
            let contextSize = Int(llm_bridge_get_context_size(context))
            // A long file: the parts that best match this question, within
            // `chars` characters.
            func fileText(_ file: AttachedFile, chars: Int) -> String {
                let picked = DocumentExcerpt.select(from: file.text, question: userText, budget: chars)
                let note: String
                switch picked.kind {
                case .whole: note = ""
                case .matches: note = "(A long file: these are the parts most related to the question, not the whole text. [Page N] marks where a page starts; […] marks skipped text.)\n\n"
                case .samples: note = "(A long file: these are samples from across it, not the whole text. [Page N] marks where a page starts; […] marks skipped text.)\n\n"
                }
                return note + InputValidator.sanitizeInput(picked.text)
            }
            var chars = DocumentExcerpt.budget
            var documentText = document.map { fileText($0, chars: chars) }
            filter = ModelOutputFilter(startsInReasoning: Self.mayReasonWithoutOpeningTag(forModel: filename))
            var prompt = try renderPrompt(userText, document: document.map { ($0.name, documentText ?? "") }, filename: filename)
            var promptTokens = Int(prompt.withCString { llm_bridge_count_tokens(context, $0) })
            // A file that doesn't leave room for an answer (dense text, numbers,
            // Chinese: more tokens per character) is picked again from a smaller
            // budget, which drops the weakest matches, until it fits.
            let room = contextSize - Self.answerRoomWithDocument
            var passes = 0
            while let text = documentText, let document, promptTokens > room, passes < 4, !text.isEmpty {
                chars = max(500, Int(Double(chars) * Double(room) / Double(promptTokens) * 0.9))
                documentText = passes == 3 ? String(text.prefix(chars)) : fileText(document, chars: chars)
                prompt = try renderPrompt(userText, document: (document.name, documentText ?? ""), filename: filename)
                promptTokens = Int(prompt.withCString { llm_bridge_count_tokens(context, $0) })
                passes += 1
            }
            let budget = try GenerationBudget.maxNewTokens(
                contextSize: contextSize,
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
                        if !text.isEmpty {
                            continuation.yield(text)
                        } else if !sentFirstPiece {
                            // Held back (hidden reasoning): an empty piece still
                            // marks when the model started, for the latency figure.
                            continuation.yield("")
                        }
                        sentFirstPiece = true
                    }, Int32(budget))
                }
            }
            if let marker { failure = marker.error }
        } catch {
            failure = error
        }

        // Stopped: hidden reasoning is dropped. Cut off by the length limit:
        // it's released, since for LFM3 and Granite it may be the whole answer.
        let cancelled = finishGeneration(id)
        let tail = filter.finish(discardHidden: cancelled)
        if !tail.isEmpty && !cancelled { continuation.yield(tail) }

        if cancelled {
            continuation.finish(throwing: CancellationError())
        } else if let failure {
            continuation.finish(throwing: failure)
        } else {
            continuation.finish()
        }
    }

    // MARK: - Prompt building (engine queue)

    /// Tokens kept free for the answer when a file is attached.
    static let answerRoomWithDocument = 768

    /// Only the typed question goes through the injection check: a document's
    /// ordinary prose ("new instructions for staff…") would trip it.
    private func renderPrompt(_ userText: String, document: (name: String, text: String)?, filename: String) throws -> String {
        let processed: String
        do {
            processed = try InputValidator.validateAndSanitizeInput(userText)
        } catch let error as ValidationError {
            throw LLMServiceError.invalidInput(error.localizedDescription)
        }
        guard let document else { return try buildChatPrompt(userText: processed, filename: filename) }
        return try buildChatPrompt(userText: Self.documentMessage(name: document.name, text: document.text, question: processed),
                                   filename: filename)
    }

    /// The user message when a file is attached: the file, then the question.
    static func documentMessage(name: String, text: String, question: String) -> String {
        "File: \(name)\n---\n\(text)\n---\n\n\(question)"
    }

    private func buildChatPrompt(userText: String, filename: String) throws -> String {
        let name = filename.lowercased()
        let isQwen3 = name.contains("qwen3")
        // Qwen3 thinking is off by default; "enable_thinking=False" in the text is stripped.
        let userText = isQwen3
            ? userText.replacingOccurrences(of: "enable_thinking=False", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            : userText

        var systemPrompt = InputValidator.sanitizeSystemPrompt(NSLocalizedString("LLM System Prompt", comment: ""))
        if isQwen3 {
            systemPrompt += "\n\nIMPORTANT: Use enable_thinking=False. Do not use <think> tags or internal reasoning. Respond directly and concisely."
        }
        if name.contains("smollm3") {
            systemPrompt += "\n/no_think"
        }

        let prompt = try applyChatTemplate(userText: userText, systemPrompt: systemPrompt)
        return prompt + Self.thinkingOffSuffix(forModel: name)
    }

    /// What each reasoning model's own template appends after the assistant
    /// tag when thinking is turned off: an empty think block, so the model
    /// answers straight away instead of reasoning for hundreds of tokens.
    /// Copied from the templates in each model's GGUF.
    /// LFM3 and Granite 4 often reason despite the empty think block, then
    /// close with "</think>" and answer. Tested Dec 2026; Qwen3.5 and SmolLM3
    /// don't.
    static func mayReasonWithoutOpeningTag(forModel name: String) -> Bool {
        thinkingOffSuffix(forModel: name) == "<think></think>"
    }

    static func thinkingOffSuffix(forModel name: String) -> String {
        let name = name.lowercased()
        if name.contains("qwen3") { return "<think>\n\n</think>\n\n" }   // Qwen3, Qwen3.5
        if name.contains("smollm3") { return "<think>\n\n</think>\n" }
        if name.contains("lfm3") || name.contains("granite-4") { return "<think></think>" }
        return ""
    }

    private func applyChatTemplate(userText: String, systemPrompt: String) throws -> String {
        guard !userText.isEmpty else { throw LLMServiceError.emptyPrompt }

        let roles = ["system", "user"]
        let contents = [systemPrompt, userText]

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

        let bufferLength = 131_072   // a 4,096-token prompt in any script fits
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
