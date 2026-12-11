//
//  EngineStateTests.swift
//  Control LLMTests
//
//  The model/generation state machine in HybridLLMService and the chat screen's
//  phases, driven by a fake engine so no model is needed.
//

import Foundation
import Testing
@testable import Control_LLM

// MARK: - Test doubles

/// Suspends callers until released.
actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

final class FakeEngine: InferenceEngine, @unchecked Sendable {
    typealias Continuation = AsyncThrowingStream<String, Error>.Continuation

    private let lock = NSLock()
    private var _events: [String] = []
    private var _held: Continuation?

    /// Set before the call that should block in `load`.
    var loadGate: Gate?
    var loadError: Error?
    /// What a generation does. Default: two tokens, then success.
    var script: (Continuation) -> Void = { c in
        c.yield("Hello")
        c.yield(" there")
        c.finish()
    }

    var events: [String] { lock.withLock { _events } }
    func record(_ event: String) { lock.withLock { _events.append(event) } }

    /// The continuation of a generation the test is driving by hand.
    var held: Continuation? { lock.withLock { _held } }
    func hold(_ c: Continuation) { lock.withLock { _held = c } }

    func load(_ filename: String) async throws {
        record("load \(filename)")
        if let loadGate { await loadGate.wait() }
        if let loadError { throw loadError }
    }

    func unload() async {
        record("unload")
    }

    func generate(_ request: GenerationRequest, maxTokens: Int) -> AsyncThrowingStream<String, Error> {
        record("generate")
        return AsyncThrowingStream { c in
            c.onTermination = { [weak self] termination in
                if case .cancelled = termination { self?.record("stream cancelled") }
                self?.record("stream ended")
            }
            script(c)
        }
    }

    func cancelAllGenerations() {
        record("cancelAll")
        held?.finish(throwing: CancellationError())
    }
}

@MainActor
final class Selection {
    var filename: String? = "model-a"
}

@MainActor
func waitUntil(_ what: String, timeout: TimeInterval = 2, _ condition: () -> Bool) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() > deadline {
            Issue.record("Timed out waiting for: \(what)")
            return
        }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
}

@MainActor
private func makeService(_ engine: FakeEngine, _ selection: Selection) -> HybridLLMService {
    HybridLLMService(engine: engine, selectedModelFilename: { selection.filename })
}

// MARK: - HybridLLMService

@MainActor
struct HybridLLMServiceTests {

    @Test func streamsTokensInOrder() async throws {
        let engine = FakeEngine()
        let tokens = (0..<300).map { "t\($0) " }
        engine.script = { c in
            tokens.forEach { c.yield($0) }
            c.finish()
        }
        let service = makeService(engine, Selection())

        var received: [String] = []
        try await service.generateResponse(userText: "hi") { received.append($0) }

        #expect(received == tokens)
        #expect(service.generationState == .idle)
        #expect(service.modelState == .loaded("model-a"))
    }

    @Test func engineErrorReachesTheCaller() async {
        let engine = FakeEngine()
        engine.script = { c in
            c.yield("partial")
            c.finish(throwing: LLMServiceError.tokenLimitReached)
        }
        let service = makeService(engine, Selection())

        var received = ""
        await #expect(throws: LLMServiceError.tokenLimitReached) {
            try await service.generateResponse(userText: "hi") { received += $0 }
        }
        #expect(received == "partial")
        #expect(service.generationState == .idle)
    }

    @Test func noSelectedModelIsAnError() async {
        let selection = Selection()
        selection.filename = nil
        let service = makeService(FakeEngine(), selection)

        await #expect(throws: HybridLLMError.self) {
            try await service.generateResponse(userText: "hi") { _ in }
        }
    }

    @Test func failedLoadLeavesModelUnloaded() async {
        let engine = FakeEngine()
        engine.loadError = LLMServiceError.modelLoadFailed
        let service = makeService(engine, Selection())

        await #expect(throws: LLMServiceError.modelLoadFailed) {
            try await service.generateResponse(userText: "hi") { _ in }
        }
        #expect(service.modelState == .unloaded)
        #expect(!engine.events.contains("generate"))
    }

    @Test func loadsOncePerModelAndReloadsOnSwitch() async throws {
        let engine = FakeEngine()
        let selection = Selection()
        let service = makeService(engine, selection)

        try await service.generateResponse(userText: "one") { _ in }
        try await service.generateResponse(userText: "two") { _ in }
        selection.filename = "model-b"
        try await service.generateResponse(userText: "three") { _ in }

        #expect(engine.events.filter { $0.hasPrefix("load") } == ["load model-a", "load model-b"])
        #expect(service.modelState == .loaded("model-b"))
    }

    @Test func stopDuringLoadNeverStartsGenerating() async {
        let engine = FakeEngine()
        let gate = Gate()
        engine.loadGate = gate
        let service = makeService(engine, Selection())

        let task = Task { try await service.generateResponse(userText: "hi") { _ in } }
        await waitUntil("loading") { if case .loading = service.generationState { return true }; return false }

        service.stopGeneration()
        if case .stopping = service.generationState {} else { Issue.record("expected stopping, got \(service.generationState)") }
        await gate.open()

        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!engine.events.contains("generate"))
        #expect(service.generationState == .idle)
        #expect(service.modelState == .loaded("model-a"))
    }

    @Test func cancellingTheCallerCancelsTheEngineStream() async {
        let engine = FakeEngine()
        engine.script = { [engine] c in
            engine.hold(c)
            c.yield("first")
        }
        let service = makeService(engine, Selection())

        var received = ""
        let task = Task { try await service.generateResponse(userText: "hi") { received += $0 } }
        await waitUntil("first token") { received == "first" }

        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(engine.events.contains("stream cancelled"))
        // Late output from the stopped generation goes nowhere.
        engine.held?.yield("late")
        #expect(received == "first")
        #expect(service.generationState == .idle)
    }

    @Test func modelOperationsWaitForTheRunningGeneration() async throws {
        let engine = FakeEngine()
        engine.script = { [engine] c in engine.hold(c) }
        let selection = Selection()
        let service = makeService(engine, selection)

        let generation = Task { try await service.generateResponse(userText: "hi") { _ in } }
        await waitUntil("generating") { if case .generating = service.generationState { return true }; return false }

        selection.filename = "model-b"
        let switchModel = Task { try await service.loadSelectedModel() }
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(!engine.events.contains("load model-b"), "switch must not overlap the generation")

        engine.held?.finish()
        try await generation.value
        try await switchModel.value

        let events = engine.events
        let ended = try #require(events.firstIndex(of: "stream ended"))
        let loadB = try #require(events.firstIndex(of: "load model-b"))
        #expect(ended < loadB)
        #expect(service.modelState == .loaded("model-b"))
    }

    @Test func selectionChangeLoadsNewModelOrUnloads() async throws {
        let engine = FakeEngine()
        let selection = Selection()
        let service = makeService(engine, selection)
        try await service.loadSelectedModel()

        selection.filename = "model-b"
        await service.selectedModelDidChange()
        #expect(service.modelState == .loaded("model-b"))

        // The selected model was deleted: nothing selected, so free it.
        selection.filename = nil
        await service.selectedModelDidChange()
        #expect(service.modelState == .unloaded)
        #expect(engine.events.filter { $0.hasPrefix("load") || $0 == "unload" } == ["load model-a", "load model-b", "unload"])
    }

    @Test func enteringBackgroundStopsThenUnloads() async throws {
        let engine = FakeEngine()
        engine.script = { [engine] c in engine.hold(c) }
        let service = makeService(engine, Selection())

        let generation = Task { try await service.generateResponse(userText: "hi") { _ in } }
        await waitUntil("generating") { if case .generating = service.generationState { return true }; return false }

        await service.handleEnteredBackground()

        await #expect(throws: CancellationError.self) { try await generation.value }
        let events = engine.events
        let cancel = try #require(events.firstIndex(of: "cancelAll"))
        let unload = try #require(events.firstIndex(of: "unload"))
        #expect(cancel < unload)
        #expect(service.modelState == .unloaded)
    }
}

// MARK: - ChatSessionViewModel

@MainActor
struct ChatSessionViewModelTests {

    @Test func showsAnswerAndReturnsToIdle() async {
        let chat = ChatSessionViewModel(service: makeService(FakeEngine(), Selection()))

        chat.send("  hello  ")
        #expect(chat.phase == .generating)
        #expect(chat.question == "hello")
        await waitUntil("idle") { chat.phase == .idle }

        #expect(chat.answer == "Hello there")
        #expect(chat.errorMessage == nil)
    }

    @Test func showsEngineErrorAfterPartialAnswer() async {
        let engine = FakeEngine()
        engine.script = { c in
            c.yield("partial")
            c.finish(throwing: LLMServiceError.outOfMemory)
        }
        let chat = ChatSessionViewModel(service: makeService(engine, Selection()))

        chat.send("hello")
        await waitUntil("idle") { chat.phase == .idle }

        #expect(chat.answer == "partial")
        #expect(chat.errorMessage == LLMServiceError.outOfMemory.errorDescription)
    }

    @Test func stopGoesThroughStoppingAndBlocksSendUntilDone() async {
        let engine = FakeEngine()
        engine.script = { [engine] c in
            engine.hold(c)
            c.yield("partial")
        }
        let chat = ChatSessionViewModel(service: makeService(engine, Selection()))

        chat.send("first")
        await waitUntil("first token") { chat.answer == "partial" }

        chat.stop()
        #expect(chat.phase == .stopping)
        #expect(chat.isGenerating)
        chat.send("second")
        #expect(chat.question == "first", "send is ignored until the stop completes")

        await waitUntil("idle") { chat.phase == .idle }
        #expect(chat.answer == "partial")
        #expect(chat.errorMessage == nil, "stopping is not an error")
    }

    @Test func resetIgnoresTheAbandonedRun() async {
        let engine = FakeEngine()
        engine.script = { [engine] c in
            engine.hold(c)
            c.yield("old")
        }
        let chat = ChatSessionViewModel(service: makeService(engine, Selection()))

        chat.send("first")
        await waitUntil("first token") { chat.answer == "old" }

        chat.reset()
        #expect(chat.phase == .idle)
        engine.held?.yield(" late")
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(chat.answer == "")
        #expect(chat.question == "")
    }
}
