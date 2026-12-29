import Testing
import Foundation
import UIKit
@testable import Control_LLM

struct AttachmentReaderTests {

    @Test func shortTextIsKeptWhole() throws {
        let file = try AttachmentReader.finish(name: "a.txt", text: "  Hello\r\n\n\n\nworld  ")
        #expect(file.text == "Hello\n\nworld")
        #expect(!file.wasShortened)
    }

    @Test func longTextIsCutAndMarked() throws {
        let long = String(repeating: "word ", count: AttachmentReader.maxCharacters)
        let file = try AttachmentReader.finish(name: "big.txt", text: long)
        #expect(file.text.count == AttachmentReader.maxCharacters)
        #expect(file.wasShortened)
    }

    @Test func longFileSendsTheMatchingPages() {
        var text = ""
        for page in 1...40 {
            text += "[Page \(page)]\nThis page is about ordinary filler topics like weather and lunch plans. " +
                String(repeating: "Nothing special happens here at all. ", count: 25) + "\n\n"
        }
        text = text.replacingOccurrences(of: "[Page 33]\nThis page is about ordinary filler",
                                         with: "[Page 33]\nThe warranty lasts five years from purchase. This page is about ordinary filler")
        let picked = DocumentExcerpt.select(from: text, question: "How long is the warranty?")
        #expect(picked.kind == .matches)
        #expect(picked.text.contains("warranty lasts five years"))
        #expect(picked.text.contains("[Page 33]"))
        #expect(picked.text.contains("[Page 1]"))
        #expect(picked.text.count <= DocumentExcerpt.budget)

        let summary = DocumentExcerpt.select(from: text, question: "Summarize this file.")
        #expect(summary.text.contains("[Page 1]"))
        #expect(summary.text.contains("[Page 3") || summary.text.contains("[Page 2"))
        #expect(summary.text.count <= DocumentExcerpt.budget)
    }

    @Test func realPDFQuestionFindsItsPage() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("manual-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        try renderer.writePDF(to: url) { context in
            for page in 1...30 {
                context.beginPage()
                var body = "Chapter \(page). General notes about setup, cleaning and storage. "
                body += String(repeating: "Keep the device dry and away from heat when not in use. ", count: 14)
                if page == 22 { body += "To reset the thermostat, hold the dial for ten seconds until it blinks blue." }
                (body as NSString).draw(in: CGRect(x: 40, y: 40, width: 532, height: 712),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 11)])
            }
        }
        let file = try await AttachmentReader.read(fileAt: url)
        #expect(!file.wasShortened)
        #expect(file.text.contains("[Page 30]"))
        let picked = DocumentExcerpt.select(from: file.text, question: "How do I reset the thermostat?")
        #expect(picked.kind == .matches)
        #expect(picked.text.contains("[Page 22]"))
        #expect(picked.text.contains("hold the dial for ten seconds"))
    }

    @Test func hardCasesStillSendText() {
        // One huge paragraph with almost no sentence ends.
        let blob = String(repeating: "alpha beta gamma delta ", count: 4_000) + "The code is ZEBRA42. " + String(repeating: "x y z ", count: 3_000)
        let a = DocumentExcerpt.select(from: blob, question: "What is the code?")
        #expect(!a.text.isEmpty && a.text.count <= DocumentExcerpt.budget)
        // Chinese on one line.
        let zh = String(repeating: "这是一个关于天气和午餐的普通段落。", count: 1_500) + "租金在每月五日支付。" + String(repeating: "其他内容在这里。", count: 500)
        let b = DocumentExcerpt.select(from: zh, question: "租金什么时候支付？")
        #expect(b.kind == .matches)
        #expect(b.text.contains("租金在每月五日支付"))
        // A summary word inside another word is not a summary request.
        #expect(!DocumentExcerpt.isSummaryRequest("How much is the registration fee?"))
        #expect(!DocumentExcerpt.isSummaryRequest("Does the law presume guilt?"))
        #expect(DocumentExcerpt.isSummaryRequest("Summarize this file."))
        #expect(DocumentExcerpt.isSummaryRequest("Résume ce fichier."))
    }

    @Test func pagesCodesAndSummaryWords() {
        var text = ""
        for page in 1...60 {
            text += "[Page \(page)]\nSection \(page) covers routine matters in three short points about the whole thing. " +
                String(repeating: "Ordinary filler sentence here. ", count: 25) + (page == 33 ? "Q3 revenue was 4.2 million." : "") + "\n\n"
        }
        let p = DocumentExcerpt.select(from: text, question: "What does page 33 say?")
        #expect(p.text.contains("[Page 33]"))
        #expect(DocumentExcerpt.requestedPages("Compare pages 3 and 40") == [3, 40])
        #expect(DocumentExcerpt.requestedPages("Summarize pages 10-12") == [10, 11, 12])
        #expect(DocumentExcerpt.requestedPages("see pp. 12–14") == [12, 13, 14])
        #expect(DocumentExcerpt.requestedPages("Compare pages 3, 5, and 9") == [3, 5, 9])
        #expect(DocumentExcerpt.requestedPages("Resume las páginas 3 a 5") == [3, 4, 5])
        #expect(DocumentExcerpt.requestedPages("pages 3 through 5") == [3, 4, 5])
        #expect(DocumentExcerpt.requestedPages("Summarize pages 1-20") == Set(1...10))
        #expect(DocumentExcerpt.requestedPages("Summarize from page 10 to page 15") == Set(10...15))
        #expect(DocumentExcerpt.requestedPages("Resume de la página 2 a la 4") == [2, 3, 4])
        #expect(DocumentExcerpt.requestedPages("pages 1-3 and 7") == [1, 2, 3, 7])
        #expect(DocumentExcerpt.requestedPages("Résume de la page 3 jusqu’à la page 6") == [3, 4, 5, 6])
        #expect(DocumentExcerpt.requestedPages("Resume desde la página 3 hasta la 5") == [3, 4, 5])
        let between = DocumentExcerpt.select(from: text + "[Page 61]\nThe gap between them is small.\n\n", question: "Summarize between pages 3 and 5")
        #expect(!between.text.contains("[Page 61]"))
        let one = DocumentExcerpt.select(from: text, question: "What does page 1 say?")
        #expect(one.text.components(separatedBy: "Section 1 covers").count == 2)
        let whole = DocumentExcerpt.select(from: text, question: "Summarize the whole thing")
        #expect(whole.text.contains("[Page 5") && (whole.text.contains("[Page 56]") || whole.text.contains("[Page 57]") || whole.text.contains("[Page 58]") || whole.text.contains("[Page 59]") || whole.text.contains("[Page 60]") || whole.text.contains("[Page 55]")))
        let q = DocumentExcerpt.select(from: text, question: "What was Q3 revenue?")
        #expect(q.text.contains("Q3 revenue was 4.2 million"))
        let s = DocumentExcerpt.select(from: text, question: "Summarize this in three short points")
        #expect(s.kind == .samples)
        #expect(s.text.contains("[Page 1]") && s.text.contains("[Page 5"))
    }

    @Test func smallerBudgetKeepsTheBestMatch() {
        var rows = "name,amount\n"
        for i in 1...12_000 { rows += "Customer \(i),\(i * 7)\n" }
        let picked = DocumentExcerpt.select(from: rows, question: "What is the amount for Customer 9000?", budget: 3_000)
        #expect(picked.text.contains("Customer 9000,63000"))
        #expect(picked.text.count <= 3_000)
    }

    @Test func shortFileIsSentWholeWithoutMarkers() {
        let picked = DocumentExcerpt.select(from: "[Page 1]\nHello there.\n\n[Page 2]\nBye.", question: "hi")
        #expect(picked.kind == .whole)
        #expect(picked.text == "Hello there.\n\nBye.")
    }

    @Test func emptyFileIsRefused() {
        #expect(throws: AttachmentReader.Failure.self) {
            try AttachmentReader.finish(name: "empty.txt", text: " \n ")
        }
    }

    @Test func readsAPlainTextFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("notes-\(UUID()).md")
        try "# Notes\nThe meeting moved to Thursday.".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let file = try await AttachmentReader.read(fileAt: url)
        #expect(file.text.contains("Thursday"))
        #expect(file.name == url.lastPathComponent)
    }

    @Test func refusesBinaryPickedAsText() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bin-\(UUID()).txt")
        try Data([0x00, 0x01, 0xC3, 0x28, 0xA0, 0xA1, 0x02, 0x03]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: (any Error).self) { _ = try await AttachmentReader.read(fileAt: url) }
    }

    @Test func messagePutsTheFileBeforeTheQuestion() {
        let m = LLMService.documentMessage(name: "a.txt", text: "Body", question: "What is it?")
        #expect(m == "File: a.txt\n---\nBody\n---\n\nWhat is it?")
    }
}
