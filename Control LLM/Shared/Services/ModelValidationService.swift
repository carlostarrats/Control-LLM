//
//  ModelValidationService.swift
//  Control LLM
//
//  SHA-256 of a downloaded model, compared against the fingerprint Hugging
//  Face publishes for that file (see ModelCatalog), so a corrupted or
//  tampered download is caught before it's installed.
//

import Foundation
import CryptoKit

enum ModelValidationService {
    /// Streams a file through SHA-256 in 1 MB chunks so multi-GB models are never
    /// fully resident in memory. Returns lowercase hex with no prefix.
    /// Call off the main thread: a 3 GB model takes several seconds.
    static func sha256Hex(ofFileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunkSize = 1024 * 1024 // 1 MB
        while true {
            // The pool frees each chunk as we go; without it a background
            // thread keeps every chunk until the loop ends.
            let done: Bool = try autoreleasepool {
                let chunk = try handle.read(upToCount: chunkSize) ?? Data()
                if chunk.isEmpty { return true }
                hasher.update(data: chunk)
                return false
            }
            if done { break }
        }
        return hasher.finalize().compactMap { String(format: "%02x", $0) }.joined()
    }

    /// True if the file starts with GGUF's magic bytes, so a truncated or
    /// wrong file fails here with a clear error instead of inside llama.cpp.
    static func isGGUF(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 4)) == Data("GGUF".utf8)
    }
}
