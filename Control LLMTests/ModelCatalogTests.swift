//
//  ModelCatalogTests.swift
//  Control LLMTests
//
//  Every downloadable model needs a real fingerprint (or a bad download
//  would install), and reasoning models need their thinking turned off.
//

import Testing
@testable import Control_LLM

struct ModelCatalogTests {
    @Test func everyModelHasAFingerprint() {
        for m in ModelCatalog.models {
            #expect(m.sha256.count == 64 && m.sha256.allSatisfy(\.isHexDigit), "\(m.key)")
            #expect(m.downloadURL.hasPrefix("https://huggingface.co/\(m.repository)/resolve/main/"))
        }
    }

    @Test func catalogNamesAreShownForInstalledFiles() {
        let info = LLMModelInfo(filename: "gemma-4-E2B-it-Q4_0")
        #expect(info.name == "Gemma 4 E2B")
        #expect(info.displayName == "Gemma 4 E2B")
    }

    @Test func reasoningModelsGetAnEmptyThinkBlock() {
        #expect(LLMService.thinkingOffSuffix(forModel: "Qwen3.5-2B-IQ4_XS") == "<think>\n\n</think>\n\n")
        #expect(LLMService.thinkingOffSuffix(forModel: "LFM3-1.7B-QAD-Q4_0") == "<think></think>")
        #expect(LLMService.thinkingOffSuffix(forModel: "granite-4.2-3b-Q4_K_S") == "<think></think>")
        #expect(LLMService.thinkingOffSuffix(forModel: "SmolLM3-Q4_K_M") == "<think>\n\n</think>\n")
        #expect(LLMService.thinkingOffSuffix(forModel: "LFM2.5-1.2B-Instruct-QAD-Q4_0") == "")
        #expect(LLMService.thinkingOffSuffix(forModel: "gemma-4-E2B-it-Q4_0") == "")
    }
}
