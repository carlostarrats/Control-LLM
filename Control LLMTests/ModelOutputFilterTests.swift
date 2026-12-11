//
//  ModelOutputFilterTests.swift
//  Control LLMTests
//
//  Reasoning tags and UTF-8 characters can be split across tokens; the filter
//  must give the same visible text however the stream is chunked.
//

import Testing
@testable import Control_LLM

struct ReasoningTagFilterTests {

    private func run(_ pieces: [String]) -> String {
        var filter = ReasoningTagFilter()
        return pieces.map { filter.feed($0) }.joined() + filter.finish()
    }

    @Test func plainTextPassesThrough() {
        #expect(run(["Hello", ", ", "world"]) == "Hello, world")
    }

    @Test func hidesThinkBlockInOnePiece() {
        #expect(run(["Hi <think>secret</think>there"]) == "Hi there")
    }

    @Test func hidesThinkBlockSplitAcrossPieces() {
        #expect(run(["Hello ", "<th", "ink>sec", "ret</thi", "nk>", " world"]) == "Hello  world")
    }

    @Test func hidesEveryCharacterAtATime() {
        let text = "A<think>x < y</think>B"
        #expect(run(text.map(String.init)) == "AB")
    }

    @Test func distinguishesThinkFromThinking() {
        #expect(run(["<thinking>a</thinking>", "b"]) == "b")
        #expect(run(["<think", "ing>a</think", "ing>b"]) == "b")
    }

    @Test func keepsUnrelatedAngleBrackets() {
        #expect(run(["a < b and ", "<br> and <t", "able>"]) == "a < b and <br> and <table>")
    }

    @Test func dropsStrayClosingTag() {
        #expect(run(["answer</think>", " done"]) == "answer done")
    }

    @Test func unclosedBlockIsReleasedAtEnd() {
        // A stray "<think>" mid-answer must not swallow the rest of it.
        var filter = ReasoningTagFilter()
        #expect(filter.feed("Use the <think>") == "Use the ")
        #expect(filter.feed(" tag, then the answer.</thi") == "")
        #expect(filter.finish() == "<think> tag, then the answer.</thi")
    }

    @Test func onlyThinkTagsAreHidden() {
        let text = "<analysis>a</analysis> <reasoning>b</reasoning> <process>c</process>"
        #expect(run([text]) == text)
    }

    @Test func heldBackPrefixIsReleasedAtEnd() {
        var filter = ReasoningTagFilter()
        #expect(filter.feed("x <thi") == "x ")
        #expect(filter.finish() == "<thi")
    }
}

struct UTF8StreamDecoderTests {

    @Test func reassemblesTwoByteCharacter() {
        var decoder = UTF8StreamDecoder()
        #expect(decoder.decode([0x63, 0x61, 0x66, 0xC3]) == "caf")
        #expect(decoder.decode([0xA9]) == "é")
    }

    @Test func reassemblesFourByteEmojiSplitThreeWays() {
        let bytes = Array("👍".utf8)
        var decoder = UTF8StreamDecoder()
        #expect(decoder.decode([bytes[0]]) == "")
        #expect(decoder.decode([bytes[1], bytes[2]]) == "")
        #expect(decoder.decode([bytes[3], 0x21]) == "👍!")
    }

    @Test func flushReplacesIncompleteTail() {
        var decoder = UTF8StreamDecoder()
        #expect(decoder.decode([0xE2, 0x82]) == "")
        #expect(decoder.flush() == "\u{FFFD}")
    }
}

struct ModelOutputFilterTests {

    @Test func combinesUTF8AndTagHandling() {
        var filter = ModelOutputFilter()
        let pieces: [[UInt8]] = [Array("<thi".utf8), Array("nk>hidden</think>Ol".utf8), [0xC3], [0xA1], Array("!".utf8)]
        let text = pieces.map { filter.feed($0) }.joined() + filter.finish()
        #expect(text == "Olá!")
    }
}
