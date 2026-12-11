//
//  GenerationBudgetTests.swift
//  Control LLMTests
//
//  The prompt plus the answer must fit in the model's context window
//  (1,024 tokens for small models).
//

import Testing
@testable import Control_LLM

struct GenerationBudgetTests {

    @Test func capsAnswerAtRemainingContext() throws {
        #expect(try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: 100, requested: 2048) == 924)
    }

    @Test func keepsSmallerRequest() throws {
        #expect(try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: 100, requested: 500) == 500)
    }

    @Test func rejectsPromptThatLeavesNoRoomToAnswer() {
        #expect(throws: LLMServiceError.promptTooLong) {
            try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: 1000, requested: 2048)
        }
    }

    @Test func boundaryIsTheMinimumAnswerLength() throws {
        let edge = 1024 - GenerationBudget.minResponseTokens
        #expect(try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: edge, requested: 2048) == GenerationBudget.minResponseTokens)
        #expect(throws: LLMServiceError.promptTooLong) {
            try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: edge + 1, requested: 2048)
        }
    }

    @Test func treatsMissingContextAsNotLoaded() {
        #expect(throws: LLMServiceError.modelNotLoaded) {
            try GenerationBudget.maxNewTokens(contextSize: 0, promptTokens: 10, requested: 10)
        }
        #expect(throws: LLMServiceError.modelNotLoaded) {
            try GenerationBudget.maxNewTokens(contextSize: 1024, promptTokens: -1, requested: 10)
        }
    }

    @Test func bridgeMarkersMapToDistinctErrors() {
        #expect(BridgeMarker(rawValue: "__TOKEN_LIMIT_REACHED__")?.error == .tokenLimitReached)
        #expect(BridgeMarker(rawValue: "__MEMORY_ALLOCATION_FAILED__")?.error == .outOfMemory)
        #expect(BridgeMarker(rawValue: "__PROMPT_TOO_LONG__")?.error == .promptTooLong)
        #expect(BridgeMarker(rawValue: "__MODEL_NOT_LOADED__")?.error == .modelNotLoaded)
        #expect(BridgeMarker(rawValue: "__DECODE_FAILED__")?.error == .generationFailed)
        #expect(BridgeMarker(rawValue: "__something_else__") == nil)
    }
}

/// LLMService's cancellation bookkeeping: which generation a Stop reaches, and
/// when the bridge must be told to stop.
struct GenerationRegistryTests {

    @Test func requestCancelledWhileQueuedNeverStarts() {
        var registry = GenerationRegistry()
        let id = registry.register()
        let r1 = registry.cancel(id)
        #expect(r1 == false, "nothing is running, so the bridge needs no signal")
        let r2 = registry.start(id)
        #expect(r2 == false)
        let r3 = registry.finish(id)
        #expect(r3 == true)
    }

    @Test func cancellingTheRunningRequestSignalsTheBridge() {
        var registry = GenerationRegistry()
        let id = registry.register()
        let r4 = registry.start(id)
        #expect(r4)
        let r5 = registry.cancel(id)
        #expect(r5 == true)
        let r6 = registry.finish(id)
        #expect(r6 == true)
        #expect(registry.running == nil)
    }

    @Test func cancellingAQueuedRequestLeavesTheRunningOneAlone() {
        var registry = GenerationRegistry()
        let running = registry.register()
        let queued = registry.register()
        let r7 = registry.start(running)
        #expect(r7)

        let r8 = registry.cancel(queued)

        #expect(r8 == false, "must not stop the running generation")
        let r9 = registry.finish(running)
        #expect(r9 == false)
        let r10 = registry.start(queued)
        #expect(r10 == false)
    }

    @Test func cancelAllCoversQueuedAndRunningButNotLaterRequests() {
        var registry = GenerationRegistry()
        let running = registry.register()
        let queued = registry.register()
        let r11 = registry.start(running)
        #expect(r11)

        let r12 = registry.cancelAll()

        #expect(r12 == true)
        let r13 = registry.start(queued)
        #expect(r13 == false)
        let r14 = registry.finish(running)
        #expect(r14 == true)

        let later = registry.register()
        let r15 = registry.start(later)
        #expect(r15)
        let r16 = registry.finish(later)
        #expect(r16 == false)
    }

    @Test func cancelAfterFinishIsIgnored() {
        var registry = GenerationRegistry()
        let id = registry.register()
        let r17 = registry.start(id)
        #expect(r17)
        let r18 = registry.finish(id)
        #expect(r18 == false)
        let r19 = registry.cancel(id)
        #expect(r19 == false)
        let r20 = registry.cancelAll()
        #expect(r20 == false)
    }
}
