import Testing
import Foundation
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
