//
//  ConversationBenchmarkTests.swift
//  Control LLMTests
//
//  Can a real model follow a conversation? Runs short scripted chats through
//  the app's real chat path (ChatSessionViewModel → HybridLLMService →
//  LLMService → llama.cpp) with every model downloaded in the simulator, and
//  checks that each reply builds on the earlier ones instead of starting over.
//  The first script is the owner's own test from 2026-12-28, which used to go
//  in circles.
//
//  Off in normal test runs (it takes a long time and needs downloaded models).
//  Run it on a simulator that has models in the app's Documents/Models:
//
//    TEST_RUNNER_CONTROL_BENCH=1 xcodebuild test -project "Control LLM.xcodeproj" \
//      -scheme "Control LLM" -destination "platform=iOS Simulator,name=LF 17 Pro Max" \
//      -parallel-testing-enabled NO -only-testing:"Control LLMTests/ConversationBenchmark"
//
//  Options (each prefixed with TEST_RUNNER_ on the command line):
//  - CONTROL_BENCH_MODELS=qwen,gemma: only models whose file name contains one
//    of those words.
//  - CONTROL_BENCH_SCRIPTS=long: only scripts whose name contains one of
//    those words.
//  - CONTROL_BENCH_CONTROL=1: a control run that sends every message in a new
//    chat, so the model sees no earlier messages. The checks should then mostly
//    fail, which shows they really test following the thread. Failures are
//    reported but don't fail the test.
//
//  Each model's results are printed as soon as it finishes, between
//  "BENCHMARK REPORT" and "BENCHMARK REPORT END" lines.
//

import Foundation
import Testing
import UIKit
@testable import Control_LLM

/// A check on one reply: it must contain one of `any` (if given), all of
/// `all`, and none of `none`. Case is ignored. A number only matches as a
/// whole number: "5" doesn't match "25" or "2025".
struct ReplyCheck {
    var any: [String] = []
    var all: [String] = []
    var none: [String] = []

    func failures(in reply: String) -> [String] {
        let text = reply.lowercased()
        var problems: [String] = []
        if !any.isEmpty, !any.contains(where: { Self.mentions(text, $0) }) {
            problems.append("should mention one of: \(any.joined(separator: ", "))")
        }
        for word in all where !Self.mentions(text, word) { problems.append("should mention \(word)") }
        for word in none where Self.mentions(text, word) { problems.append("shouldn't say \"\(word)\"") }
        return problems
    }

    static func mentions(_ text: String, _ term: String) -> Bool {
        guard term.first?.isNumber == true else { return text.contains(term) }
        let pattern = "(?<![0-9.,])" + NSRegularExpression.escapedPattern(for: term) + "(?![0-9])"
        return text.range(of: pattern, options: .regularExpression) != nil
    }
}

struct ConversationScript {
    let name: String
    /// Attached before the first message, if any.
    var file: AttachedFile?
    /// Each message and the check on the reply to it (nil: no check). In the
    /// chat scripts every checked reply depends on an earlier message, so
    /// without it the check should fail. The file script mostly tests that a
    /// long file and the earlier messages both fit; its answers are in the file.
    let turns: [(message: String, check: ReplyCheck?)]

    /// A long staff handbook (several times one question's share of a file),
    /// so the app sends only matching parts and earlier messages compete with
    /// the file for room.
    static let handbook: AttachedFile = {
        var sections: [String] = []
        for i in 1...150 {
            sections.append("Section \(i). General guidance number \(i) covers routine office matters such as desk use, shared kitchens, meeting rooms and printing. Staff should follow the usual etiquette, keep shared spaces tidy for the next person, and ask their manager when unsure.")
        }
        sections.insert("Section 61A. Vacation. Every employee gets 30 paid vacation days a year. At the end of the year, up to 8 unused vacation days carry over to the next year; the rest are lost.", at: 61)
        return AttachedFile(name: "handbook.txt", text: sections.joined(separator: "\n\n"), wasShortened: false)
    }()

    static let all: [ConversationScript] = [
        ConversationScript(name: "Hiring at Microsoft (owner's test)", turns: [
            ("Do you know anything about hiring at Microsoft?", nil),
            ("Product design", ReplyCheck(any: ["microsoft"], none: ["what role", "which role"])),
            ("What company have we been talking about?", ReplyCheck(any: ["microsoft"])),
        ]),
        ConversationScript(name: "Remembering details", turns: [
            ("My name is Priya and I'm planning a trip to Lisbon in October.", nil),
            ("Suggest three things to do there.",
             ReplyCheck(any: ["lisbon", "belém", "belem", "alfama", "sintra", "tram 28", "fado", "jerónimos", "jeronimos", "são jorge", "sao jorge"])),
            ("What's my name, and which month am I going?", ReplyCheck(all: ["priya", "october"])),
        ]),
        ConversationScript(name: "Carrying a number", turns: [
            ("I have 3 apples and buy 4 more.", nil),
            ("Then I eat 2. How many apples do I have now?", ReplyCheck(any: ["5", "five"])),
        ]),
        ConversationScript(name: "Following \"it\"", turns: [
            ("Tell me about the Eiffel Tower in two sentences.", nil),
            ("How tall is it?", ReplyCheck(any: ["330", "324", "312", "300", "1,083", "1083", "1,063", "984"])),
        ]),
        ConversationScript(name: "Taking a correction", turns: [
            ("Recommend a book for learning Swift programming.", nil),
            ("Not that language. I meant Python.",
             ReplyCheck(any: ["book", "crash course", "automate the boring", "fluent python", "think python", "learning python"], all: ["python"])),
        ]),
        // The slowest case for speed: four long answers, all re-read before the
        // fifth question, which needs the first message.
        ConversationScript(name: "Long chat", turns: [
            ("I'm Marco, a teacher in Ohio. Explain in detail how a bill becomes law in the United States.", nil),
            ("Now explain in detail how the Supreme Court decides which cases to hear.", nil),
            ("Explain in detail how presidential elections work, including the Electoral College.", nil),
            ("Explain in detail how the Federal Reserve sets interest rates.", nil),
            ("Going back to the start: what's my job, and which state do I live in?", ReplyCheck(all: ["teacher", "ohio"])),
        ]),
        ConversationScript(name: "Following up on a long file", file: handbook, turns: [
            ("How many paid vacation days does an employee get?", ReplyCheck(any: ["30", "thirty"])),
            ("And how many of those can carry over to next year?", ReplyCheck(any: ["8", "eight"])),
        ]),
    ]
}

@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CONTROL_BENCH"] != nil))
struct ConversationBenchmark {

    static let isControlRun = ProcessInfo.processInfo.environment["CONTROL_BENCH_CONTROL"] != nil
    /// Longest wait for one reply on the simulator.
    static let replyTimeout: TimeInterval = 600

    /// Downloaded models, as the file names the engine loads (no ".gguf").
    static func downloadedModels() -> [String] {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Models")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let filter = (ProcessInfo.processInfo.environment["CONTROL_BENCH_MODELS"] ?? "")
            .lowercased().split(separator: ",").map(String.init)
        return files.filter { $0.hasSuffix(".gguf") }
            .map { String($0.dropLast(5)) }
            .filter { name in filter.isEmpty || filter.contains { name.lowercased().contains($0) } }
            .sorted()
    }

    /// Waits for the chat to finish its answer. False if it didn't in time;
    /// the answer is then stopped, so the chat is idle again either way.
    static func waitForReply(_ chat: ChatSessionViewModel, started: Date, firstWord: inout TimeInterval?) async -> Bool {
        let deadline = started.addingTimeInterval(replyTimeout)
        while chat.phase != .idle {
            if firstWord == nil, !chat.answer.isEmpty { firstWord = Date().timeIntervalSince(started) }
            if Date() > deadline {
                chat.stop()
                while chat.phase != .idle { try? await Task.sleep(nanoseconds: 50_000_000) }
                return false
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return true
    }

    @Test(.timeLimit(.minutes(120))) func modelsFollowTheConversation() async throws {
        let models = Self.downloadedModels()
        try #require(!models.isEmpty, "No models in Documents/Models on this simulator")
        // The file script only tests the file + earlier-messages rule if the
        // file is too long to send whole.
        #expect(ConversationScript.handbook.text.count > DocumentExcerpt.budget * 2)
        print("BENCHMARK REPORT" + (Self.isControlRun ? " (CONTROL RUN: no earlier messages sent)" : ""))
        // On a real phone, a run takes long enough for auto-lock to cut it off.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        var failed: [String] = []
        for model in models {
            let service = HybridLLMService(engine: LLMService.shared, selectedModelFilename: { model })
            // Loaded before the clock starts, so the first reply's time is the
            // answer's alone.
            await service.preloadSelectedModel()
            var passed = 0, checked = 0
            var report = ["", "## \(model)"]
            let scriptFilter = (ProcessInfo.processInfo.environment["CONTROL_BENCH_SCRIPTS"] ?? "")
                .lowercased().split(separator: ",").map(String.init)
            let scripts = ConversationScript.all.filter { script in
                scriptFilter.isEmpty || scriptFilter.contains { script.name.lowercased().contains($0) }
            }
            for script in scripts {
                var chat = ChatSessionViewModel(service: service)
                func attachFile() async {
                    guard let file = script.file else { return }
                    chat.attach(named: file.name) { file }
                    while chat.isReadingAttachment { try? await Task.sleep(nanoseconds: 10_000_000) }
                }
                await attachFile()
                report.append("### \(script.name)")
                var gaveUp = false
                for (message, check) in script.turns {
                    if Self.isControlRun {
                        // A new chat for each message: no earlier messages.
                        chat = ChatSessionViewModel(service: service)
                        await attachFile()
                    }
                    report.append("> **You:** \(message)")
                    var reply = ""
                    if gaveUp {
                        report.append("(skipped: an earlier reply timed out)")
                    } else {
                        let started = Date()
                        var firstWord: TimeInterval?
                        chat.send(message)
                        let finished = await Self.waitForReply(chat, started: started, firstWord: &firstWord)
                        reply = chat.answer.isEmpty ? "(error: \(chat.errorMessage ?? "none"))" : chat.answer
                        report.append("> **Model:** \(reply.replacingOccurrences(of: "\n", with: " "))")
                        let total = Date().timeIntervalSince(started)
                        // No first word while streaming: the text came all at
                        // once at the end (a model whose reasoning is hidden).
                        let first = firstWord.map { String(format: "%.1fs", $0) } ?? "none until the end"
                        report.append(String(format: "(first word %@, whole reply %.1fs on this device)", first, total))
                        if !finished {
                            gaveUp = true
                            report.append("(timed out after \(Int(Self.replyTimeout))s and was stopped)")
                        }
                        // The app's own loads are off in tests, but make sure
                        // this reply really came from the model being tested.
                        let loaded = await LLMService.shared.loadedModelName()
                        if loaded != model {
                            gaveUp = true
                            report.append("(wrong model loaded: \(loaded ?? "none"))")
                            failed.append("\(model) / \(script.name): answered by \(loaded ?? "no model")")
                        }
                    }
                    guard let check else { continue }
                    checked += 1
                    let problems = gaveUp && reply.isEmpty ? ["no reply"] : check.failures(in: reply)
                    if problems.isEmpty {
                        passed += 1
                        report.append("PASS")
                    } else {
                        report.append("FAIL: \(problems.joined(separator: "; "))")
                        failed.append("\(model) / \(script.name) / \"\(message)\": \(problems.joined(separator: "; "))")
                    }
                }
                report.append("")
            }
            report.append("**\(model): \(passed) of \(checked) checks passed**")
            print(report.joined(separator: "\n"))
            await LLMService.shared.unload()
        }
        print("BENCHMARK REPORT END")
        if !Self.isControlRun {
            for failure in failed { Issue.record(Comment(rawValue: failure)) }
        }
    }
}
