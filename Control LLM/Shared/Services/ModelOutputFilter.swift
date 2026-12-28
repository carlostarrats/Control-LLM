//
//  ModelOutputFilter.swift
//  Control LLM
//
//  Turns the raw byte pieces the llama.cpp bridge emits into display text.
//  Both problems it solves span token boundaries, which is why it lives here
//  (stateful, per generation) instead of in the bridge's per-token loop:
//  - a multi-byte UTF-8 character can be split across two tokens;
//  - a reasoning tag like "<think>" can arrive as "<th" + "ink>".
//

import Foundation

/// One filter per generation: feed every bridge piece, then call `finish()`.
struct ModelOutputFilter {
    private var utf8 = UTF8StreamDecoder()
    private var tags: ReasoningTagFilter

    /// `startsInReasoning`: for models that, told to skip reasoning, may reason
    /// anyway and close it with "</think>" without ever opening it.
    init(startsInReasoning: Bool = false) {
        tags = ReasoningTagFilter(startsHidden: startsInReasoning)
    }

    mutating func feed(_ bytes: [UInt8]) -> String {
        tags.feed(utf8.decode(bytes))
    }

    /// Flushes anything held back at the end of the stream. `discardHidden`:
    /// the answer was stopped, so text still held in an unclosed reasoning
    /// block is dropped instead of released.
    mutating func finish(discardHidden: Bool = false) -> String {
        let text = tags.feed(utf8.flush())
        if discardHidden && tags.isHiding { return text }
        return text + tags.finish()
    }
}

/// Decodes a stream of UTF-8 bytes, holding back an incomplete trailing
/// character until the rest of its bytes arrive.
struct UTF8StreamDecoder {
    private var carry: [UInt8] = []

    mutating func decode(_ bytes: [UInt8]) -> String {
        var buffer = carry + bytes
        carry = []
        // Walk back over continuation bytes (10xxxxxx) to the last lead byte and
        // check whether its sequence is complete.
        var index = buffer.count - 1
        while index >= 0 && buffer.count - index <= 4 {
            let byte = buffer[index]
            if byte & 0b1100_0000 != 0b1000_0000 {
                let needed: Int
                switch byte {
                case 0x00...0x7F: needed = 1
                case 0xC0...0xDF: needed = 2
                case 0xE0...0xEF: needed = 3
                case 0xF0...0xF7: needed = 4
                default: needed = 1 // invalid lead byte: let the decoder replace it
                }
                if buffer.count - index < needed {
                    carry = Array(buffer[index...])
                    buffer.removeSubrange(index...)
                }
                break
            }
            index -= 1
        }
        return String(decoding: buffer, as: UTF8.self)
    }

    /// Returns whatever is still held back (invalid bytes become U+FFFD).
    mutating func flush() -> String {
        defer { carry = [] }
        return carry.isEmpty ? "" : String(decoding: carry, as: UTF8.self)
    }
}

/// Hides `<think>…</think>` and `<thinking>…</thinking>` blocks from streamed
/// text, even when a tag is split across pieces. Text that could still turn out
/// to be the start of a tag is held back until it can be decided. A stray
/// closing tag is dropped. A block that never closes is not hidden after all:
/// at the end of the stream its text (opening tag included) is released, so a
/// model that writes "<think>" in passing can't swallow the rest of its answer.
///
/// Only these two names: other words ("analysis", "process"…) are ordinary
/// enough that a model may write them as tags in a real answer.
struct ReasoningTagFilter {
    static let tagNames = ["think", "thinking"]
    private static let openTags = tagNames.map { "<\($0)>" }
    private static let closeTags = tagNames.map { "</\($0)>" }

    private var pending = ""
    /// The closing tag we are waiting for while inside a hidden block.
    private var hiddenUntil: String?
    /// Everything withheld since the open block's opening tag, released if it never closes.
    private var hiddenText = ""

    /// Starts inside a hidden block, as if "<think>" had just been read: text
    /// up to a "</think>" is hidden, and released at the end if none comes.
    init(startsHidden: Bool = false) {
        if startsHidden { hiddenUntil = "</think>" }
    }

    /// Inside a hidden block that hasn't closed yet.
    var isHiding: Bool { hiddenUntil != nil }

    mutating func feed(_ text: String) -> String {
        pending += text
        var output = ""
        while !pending.isEmpty {
            if let close = hiddenUntil {
                if let range = pending.range(of: close) {
                    pending = String(pending[range.upperBound...])
                    hiddenUntil = nil
                    hiddenText = ""
                    continue
                }
                // Keep only a tail that could be the start of the closing tag.
                let tail = Self.longestSuffix(of: pending, thatPrefixes: [close])
                hiddenText += pending.dropLast(tail.count)
                pending = tail
                return output
            }

            guard let lt = pending.firstIndex(of: "<") else {
                output += pending
                pending = ""
                return output
            }
            output += pending[..<lt]
            let rest = String(pending[lt...])

            if let i = Self.openTags.firstIndex(where: { rest.hasPrefix($0) }) {
                hiddenUntil = Self.closeTags[i]
                hiddenText = Self.openTags[i]
                pending = String(rest.dropFirst(Self.openTags[i].count))
            } else if let close = Self.closeTags.first(where: { rest.hasPrefix($0) }) {
                pending = String(rest.dropFirst(close.count))
            } else if (Self.openTags + Self.closeTags).contains(where: { $0.hasPrefix(rest) }) {
                // Could still become a tag: wait for more text.
                pending = rest
                return output
            } else {
                output += "<"
                pending = String(rest.dropFirst())
            }
        }
        return output
    }

    /// End of stream: release everything held back, including an unclosed block.
    mutating func finish() -> String {
        defer { pending = ""; hiddenUntil = nil; hiddenText = "" }
        return hiddenText + pending
    }

    private static func longestSuffix(of text: String, thatPrefixes candidates: [String]) -> String {
        let maxLength = (candidates.map(\.count).max() ?? 1) - 1
        var length = min(maxLength, text.count)
        while length > 0 {
            let suffix = String(text.suffix(length))
            if candidates.contains(where: { $0.hasPrefix(suffix) }) { return suffix }
            length -= 1
        }
        return ""
    }
}
