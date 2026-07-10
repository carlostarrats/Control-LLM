//
//  ModelValidationHashTests.swift
//  Control LLMTests
//
//  Verifies the chunked/streamed SHA-256 hasher produces the same digest as a
//  whole-file hash, so switching model-load validation off Data(contentsOf:)
//  (to avoid loading multi-GB models fully into RAM) is provably equivalent.
//

import Testing
import Foundation
import CryptoKit
@testable import Control_LLM

struct ModelValidationHashTests {

    @Test func chunkedHashMatchesWholeFileHash() throws {
        // A payload larger than one 1 MB chunk to exercise the streaming loop
        // across a chunk boundary (1 MB + a non-aligned remainder).
        let bytes = (0..<(1024 * 1024 + 1234)).map { UInt8($0 & 0xFF) }
        let data = Data(bytes)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let expected = SHA256.hash(data: data).compactMap { String(format: "%02x", $0) }.joined()
        let actual = try ModelValidationService.sha256Hex(ofFileAt: url)

        #expect(actual == expected)
    }

    @Test func chunkedHashHandlesEmptyFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let expected = SHA256.hash(data: Data()).compactMap { String(format: "%02x", $0) }.joined()
        let actual = try ModelValidationService.sha256Hex(ofFileAt: url)

        #expect(actual == expected)
    }
}
