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

    /// LFM3 and Granite: reasoning with no opening tag, then "</think>", then the answer.
    @Test func reasoningWithoutOpeningTagIsHidden() {
        var filter = ModelOutputFilter(startsInReasoning: true)
        let text = ["Let x be", " the ball.</th", "ink>The ball costs 5 cents."].map { filter.feed(Array($0.utf8)) }.joined() + filter.finish()
        #expect(text == "The ball costs 5 cents.")
    }

    @Test func answerWithoutReasoningIsReleasedAtEnd() {
        var filter = ModelOutputFilter(startsInReasoning: true)
        #expect(filter.feed(Array("The sky is blue.".utf8)) == "")
        #expect(filter.finish() == "The sky is blue.")
    }

    @Test func onlyLFM3AndGraniteStartInReasoning() {
        #expect(LLMService.mayReasonWithoutOpeningTag(forModel: "LFM3-1.7B-QAD-Q4_0"))
        #expect(LLMService.mayReasonWithoutOpeningTag(forModel: "granite-4.2-3b-Q4_K_S"))
        #expect(!LLMService.mayReasonWithoutOpeningTag(forModel: "Qwen3.5-2B-IQ4_XS"))
        #expect(!LLMService.mayReasonWithoutOpeningTag(forModel: "SmolLM3-Q4_K_M"))
        #expect(!LLMService.mayReasonWithoutOpeningTag(forModel: "gemma-4-E2B-it-Q4_0"))
    }

    @Test func mathMarksGoPricesStay() {
        #expect(AnswerText.withoutMathMarks("Total $1.10: $B + L = 1.10$") == "Total $1.10: B + L = 1.10")
        #expect(AnswerText.withoutMathMarks("Let $x$ be it") == "Let x be it")
        #expect(AnswerText.withoutMathMarks("costs $1 more and $2 less") == "costs $1 more and $2 less")
        #expect(AnswerText.withoutMathMarks("\\[2x = 0.10\\]") == "2x = 0.10")
        #expect(AnswerText.withoutMathMarks("cp $SRC/$FILE .") == "cp $SRC/$FILE .")
        #expect(AnswerText.withoutMathMarks("echo $HOME:$PATH") == "echo $HOME:$PATH")
        #expect(AnswerText.withoutMathMarks("USD ($) or AUD (A$)") == "USD ($) or AUD (A$)")
    }

    @Test func answerShowsBoldWithoutMarks() {
        #expect(AnswerText.plain("\n\nThe sky is **blue**.") == "The sky is blue.")
    }

    @Test func ordinaryTextKeepsItsCharacters() {
        #expect(AnswerText.plain("2*3*4 = 24") == "2*3*4 = 24")
        #expect(AnswerText.plain("__init__ and _private_") == "__init__ and _private_")
        #expect(AnswerText.plain(#"C:\Users\name\temp"#) == #"C:\Users\name\temp"#)
        #expect(AnswerText.plain(#"\*not italic\*"#) == "*not italic*")
        #expect(AnswerText.plain("(a)*(b)*(c) and f[i](x)") == "(a)*(b)*(c) and f[i](x)")
        #expect(AnswerText.plain("between 5~10 and 20~30 items") == "between 5~10 and 20~30 items")
        #expect(AnswerText.plain("Use `git commit` # then push") == "Use git commit # then push")
        #expect(AnswerText.plain("&copy; and &lt;") == "&copy; and &lt;")
    }

    @Test func codeBlocksStayAsWritten() {
        let answer = "Try:\n```swift\nprint(\"Hi \\(name)\")\n    let y = $HOME\n```\nDone."
        #expect(AnswerText.plain(answer) == "Try:\nprint(\"Hi \\(name)\")\n    let y = $HOME\nDone.")
        #expect(AnswerText.plain("Use `a_b*c` here") == "Use a_b*c here")
    }

    @Test func linksShowTheirAddress() {
        let styled = AnswerText.styled("See [docs](https://example.com).")
        #expect(String(styled.characters) == "See docs (https://example.com).")
        #expect(styled.runs.allSatisfy { $0.link == nil })
    }

    @Test func addressesStayAsWritten() {
        #expect(AnswerText.plain("Docs: https://example.com/my_page.") == "Docs: https://example.com/my_page.")
        #expect(AnswerText.plain("https://example.com/?q=a&b=c") == "https://example.com/?q=a&b=c")
        #expect(AnswerText.plain("Go to www.example.com today") == "Go to www.example.com today")
        #expect(AnswerText.plain("Write to help@example.com please") == "Write to help@example.com please")
        #expect(AnswerText.plain("[](https://x.com)") == "https://x.com")
    }

    @Test func harderAddressesAndPaths() {
        #expect(AnswerText.plain("See https://en.wikipedia.org/wiki/Friends_(TV_series).") == "See https://en.wikipedia.org/wiki/Friends_(TV_series).")
        #expect(AnswerText.plain("Voir https://fr.wikipedia.org/wiki/Été") == "Voir https://fr.wikipedia.org/wiki/Été")
        #expect(AnswerText.plain("詳細は[こちら](https://x.com)を") == "詳細はこちら (https://x.com)を")
        #expect(AnswerText.plain("`auto f = [](int){ return 1; };`") == "auto f = [](int){ return 1; };")
        #expect(AnswerText.plain(#"del C:\temp\*.*"#) == #"del C:\temp\*.*"#)
        #expect(AnswerText.plain("_foo_@example.com") == "_foo_@example.com")
        #expect(AnswerText.plain("Visita «https://example.com» hoy.") == "Visita «https://example.com» hoy.")
        #expect(AnswerText.plain("Go to https://example.com— now") == "Go to https://example.com— now")
    }

    @Test func stoppedReasoningIsDropped() {
        var filter = ModelOutputFilter(startsInReasoning: true)
        _ = filter.feed(Array("Let me think about this".utf8))
        #expect(filter.finish(discardHidden: true) == "")
    }

    @Test func cutOffDirectAnswerIsKept() {
        var filter = ModelOutputFilter(startsInReasoning: true)
        _ = filter.feed(Array("The answer is 5".utf8))
        #expect(filter.finish() == "The answer is 5")
    }

    @MainActor @Test func speechDropsHalfMarks() {
        #expect(SpeechSpeaker.speakable("**Step 1:") == "Step 1:")
        #expect(SpeechSpeaker.speakable("here](https://x.com/a) now.") == "here now.")
        #expect(SpeechSpeaker.speakable("Use arr[0] and [docs](https://x.com).") == "Use arr[0] and docs.")
    }
}
