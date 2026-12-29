//
//  ChatHistoryTests.swift
//  Control LLMTests
//
//  Which earlier questions and answers are sent with a new question, and in
//  what order the model sees them.
//

import Testing
@testable import Control_LLM

struct ChatHistoryTests {

    private func exchanges(_ count: Int) -> [ChatExchange] {
        (1...count).map { ChatExchange(question: "q\($0)", answer: "a\($0)") }
    }

    @Test func keepsTheNewestExchanges() {
        let kept = LLMService.recentHistory(exchanges(10), withDocument: false)
        #expect(kept.map(\.question) == ["q7", "q8", "q9", "q10"])
    }

    @Test func keepsFewerWithAFile() {
        let kept = LLMService.recentHistory(exchanges(10), withDocument: true)
        #expect(kept.map(\.question) == ["q9", "q10"])
    }

    @Test func shortensLongAnswersAndSkipsEmptyOnes() {
        let long = String(repeating: "x", count: LLMService.historyChars + 500)
        let kept = LLMService.recentHistory([ChatExchange(question: "a", answer: long),
                                             ChatExchange(question: "b", answer: "  ")], withDocument: false)
        #expect(kept.count == 1)
        #expect(kept[0].answer.count == LLMService.historyChars + 4)
        #expect(kept[0].answer.hasSuffix(" […]"))
    }

    @Test func shortensLongPastedQuestions() {
        let paste = "Summarize this: " + String(repeating: "y", count: 10_000)
        let kept = LLMService.recentHistory([ChatExchange(question: paste, answer: "A short summary.")], withDocument: false)
        #expect(kept[0].question.count == LLMService.historyChars + 4)
        #expect(kept[0].answer == "A short summary.")
    }

    @Test func fitDropsOldestFirstUntilItFits() throws {
        // Each exchange costs 100 tokens on top of 500 for the rest.
        let kept = try LLMService.fitHistory(exchanges(5), room: 799) { 500 + 100 * $0.count }
        #expect(kept.map(\.question) == ["q4", "q5"])
        // Exactly at the limit fits.
        let atLimit = try LLMService.fitHistory(exchanges(5), room: 800) { 500 + 100 * $0.count }
        #expect(atLimit.map(\.question) == ["q3", "q4", "q5"])
    }

    @Test func shortenedCutsBothSides() {
        let long = String(repeating: "z", count: 900)
        let cut = LLMService.shortened(ChatExchange(question: long, answer: long), to: 500)
        #expect(cut.question.count == 504)
        #expect(cut.answer.count == 504)
        #expect(LLMService.shortened(ChatExchange(question: "q", answer: "a"), to: 500) == ChatExchange(question: "q", answer: "a"))
    }

    @Test func fitKeepsEverythingThatFits() throws {
        let kept = try LLMService.fitHistory(exchanges(3), room: 10_000) { 100 * $0.count }
        #expect(kept.count == 3)
    }

    @Test func fitTreatsAPromptTooBigToBuildAsNotFitting() throws {
        let kept = try LLMService.fitHistory(exchanges(3), room: 1_000) { kept in
            if kept.count > 1 { throw LLMServiceError.promptTooLong }
            return 200
        }
        #expect(kept.map(\.question) == ["q3"])
    }

    @Test func fitPassesOtherErrorsOn() {
        #expect(throws: LLMServiceError.emptyPrompt) {
            try LLMService.fitHistory(exchanges(2), room: 100) { _ in throw LLMServiceError.emptyPrompt }
        }
    }

    @Test func modelSeesInstructionsThenTheChatInOrder() {
        let messages = LLMService.chatMessages(systemPrompt: "sys",
                                               history: exchanges(2),
                                               userText: "now")
        #expect(messages.map(\.role) == ["system", "user", "assistant", "user", "assistant", "user"])
        #expect(messages.map(\.content) == ["sys", "q1", "a1", "q2", "a2", "now"])
    }

    @Test func benchmarkNumbersMatchWholeNumbersOnly() {
        #expect(ReplyCheck.mentions("you have 5 apples", "5"))
        #expect(ReplyCheck.mentions("5.", "5"))
        #expect(!ReplyCheck.mentions("employees get 25 days", "5"))
        #expect(!ReplyCheck.mentions("in 2025", "5"))
        #expect(!ReplyCheck.mentions("about 3.5 days", "5"))
        #expect(ReplyCheck.mentions("it's 330 metres", "330"))
        #expect(ReplyCheck.mentions("Lisbon", "lisbon") == false)  // text is lowercased by the caller
        #expect(ReplyCheck(any: ["8", "eight"]).failures(in: "Up to 8 days carry over.").isEmpty)
        #expect(!ReplyCheck(any: ["8", "eight"]).failures(in: "Employees get 28 days.").isEmpty)
    }

    @Test func benchmarkHandbookIsLongerThanOneQuestionsShare() {
        #expect(ConversationScript.handbook.text.count > DocumentExcerpt.budget * 2)
    }
}
