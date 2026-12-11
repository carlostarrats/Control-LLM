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
