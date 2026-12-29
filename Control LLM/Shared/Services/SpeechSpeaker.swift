//
//  SpeechSpeaker.swift
//  Control LLM
//
//  Reads an answer aloud while it's still being written: each finished
//  sentence is queued as soon as it arrives, so speech starts after the first
//  sentence instead of after the whole answer. Uses the best Apple voice
//  installed for the language (Premium, then Enhanced, then the default);
//  better voices are a free download in iPhone Settings > Accessibility >
//  Read & Speak > Voices (Spoken Content on older iOS).
//

import AVFoundation

@MainActor
final class SpeechSpeaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var isSpeaking = false
    /// Called once everything fed has been spoken, after `feed(_:final: true)`.
    var onFinished: (() -> Void)?

    private let synth = AVSpeechSynthesizer()
    private var spokenUpTo = 0          // characters of the answer already queued
    private var queued = 0              // utterances not yet finished
    private var gotFinal = false
    private lazy var voice = Self.bestVoice()

    override init() {
        super.init()
        synth.delegate = self
    }

    /// Give it the whole answer so far, each time it grows.
    func feed(_ answer: String, final: Bool) {
        let chars = Array(answer)
        guard spokenUpTo <= chars.count else { return }
        var end = spokenUpTo
        if final {
            end = chars.count
        } else if let cut = Self.lastSentenceEnd(in: chars, from: spokenUpTo) {
            end = cut
        }
        if end > spokenUpTo {
            say(String(chars[spokenUpTo..<end]))
            spokenUpTo = end
        }
        if final {
            gotFinal = true
            finishIfDone()
        }
    }

    /// Stops speaking now and forgets the current answer.
    func stop() {
        synth.stopSpeaking(at: .immediate)
        reset()
    }

    func reset() {
        spokenUpTo = 0
        queued = 0
        gotFinal = false
        isSpeaking = false
    }

    private func say(_ text: String) {
        let clean = Self.speakable(text)
        guard !clean.isEmpty else { return }
        let u = AVSpeechUtterance(string: clean)
        u.voice = voice
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        queued += 1
        isSpeaking = true
        synth.speak(u)
    }

    private func finishIfDone() {
        guard gotFinal, queued == 0 else { return }
        gotFinal = false
        isSpeaking = false
        onFinished?()
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in
            self.queued = max(0, self.queued - 1)
            self.finishIfDone()
        }
    }

    // MARK: - Text

    /// Index just past the last ". ", "! ", "? " or line break after `from`.
    static func lastSentenceEnd(in chars: [Character], from: Int) -> Int? {
        var i = chars.count - 1
        while i > from {
            let c = chars[i], prev = chars[i - 1]
            if c == "\n" { return i + 1 }
            if c == " " && (prev == "." || prev == "!" || prev == "?" || prev == ":") { return i + 1 }
            i -= 1
        }
        return nil
    }

    /// The answer as shown on screen (no Markdown marks, which are read aloud
    /// as noise: "asterisk asterisk").
    static func speakable(_ text: String) -> String {
        // Links are read as their text, not their address.
        let linksAsText = text.replacingOccurrences(of: #"\[([^\]\n]+)\]\([^)\s]*\)"#, with: "$1", options: .regularExpression)
        var t = AnswerText.plain(linksAsText)
        // A sentence can hold only one half of a bold mark or link, which
        // the formatter then leaves as written; drop those leftovers.
        // Half a link: "[the docs:" at the end, "here](url)" at the start.
        t = t.replacingOccurrences(of: #"\[(?=[^\[\]]*$)"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"^([^\[]*?)\]\([^)\s]*\)?"#, with: "$1", options: .regularExpression)
        for mark in ["**", "__", "`"] { t = t.replacingOccurrences(of: mark, with: "") }
        // Table bars are read aloud as "vertical bar".
        t = t.replacingOccurrences(of: "|", with: " ")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The voice answers are spoken in: the best quality installed for the
    /// phone's language. Also shown in Settings > Models.
    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let base = String(lang.prefix(2))
        let candidates = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(base)
                && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        return candidates.max { a, b in
            (a.quality.rawValue, a.language == lang ? 1 : 0) < (b.quality.rawValue, b.language == lang ? 1 : 0)
        } ?? AVSpeechSynthesisVoice(language: lang)
    }
}
