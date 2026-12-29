//
//  VoiceConversation.swift
//  Control LLM
//
//  Talking to the model on the avatar screen. One tap starts a conversation:
//  listen until you pause, send what was heard through the same chat session
//  (so it shows up in the chat history too), read the answer aloud sentence by
//  sentence as it's written, then listen again. Another tap ends it.
//
//  The microphone is off while the phone talks, so the phone never hears
//  itself; interrupting is a tap, not your voice.
//

import AVFoundation
import Combine
import SwiftUI

@MainActor
final class VoiceConversation: ObservableObject {
    enum State: Equatable { case off, listening, thinking, speaking }

    @Published private(set) var state: State = .off {
        // Keep the screen awake for the length of a conversation: auto-lock
        // mid-answer would stop the audio and strand it.
        didSet { UIApplication.shared.isIdleTimerDisabled = state != .off }
    }
    /// Only problems are shown (like Siri, what you say isn't): a missing
    /// permission or no model. Fades after a few seconds.
    @Published private(set) var caption = ""
    @Published private(set) var captionFading = false

    let listener = SpeechListener()
    private let speaker = SpeechSpeaker()
    private weak var chat: ChatSessionViewModel?
    private var turnID: Int?
    private var follow: AnyCancellable?
    private var fadeTask: Task<Void, Never>?
    /// Bumped each time listening starts or the conversation ends, so an
    /// `ask()` still waiting on the old listener can't act in a newer one.
    private var run = 0
    /// Holds the audio session on for the whole conversation, so it doesn't
    /// switch off between listening and speaking.
    private var audioLease: AudioSessionLease?

    nonisolated(unsafe) private var interruptionObserver: NSObjectProtocol?

    /// How long a pause ends what you're saying.
    static let pause: TimeInterval = 0.6
    /// Saying nothing for this long ends the conversation.
    static let idle: TimeInterval = 25

    init() {
        listener.endOfSpeechSilence = Self.pause
        listener.idleTimeout = Self.idle
        listener.onEndOfSpeech = { [weak self] _ in Task { await self?.ask() } }
        listener.onIdle = { [weak self] in self?.end() }
        listener.onInterrupted = { [weak self] in self?.end() }
        speaker.onFinished = { [weak self] in self?.answerSpoken() }
        // A call or Siri while the phone is speaking: stop instead of waiting
        // for speech that will never finish.
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.end() }
        }
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
    }

    func toggle(chat: ChatSessionViewModel) {
        if state == .off {
            self.chat = chat
            let lease = AudioSessionLease()
            audioLease = lease
            Task { try? await lease.activate() }
            listen()
        } else {
            end()
        }
    }

    func end() {
        guard state != .off else { return }
        state = .off
        run += 1
        listener.cancel()
        speaker.stop()
        follow = nil
        if turnID != nil { chat?.stop() }
        turnID = nil
        audioLease?.release()
        audioLease = nil
    }

    private func listen() {
        state = .listening
        run += 1
        let current = run
        Task {
            await listener.start()
            if let error = listener.errorMessage { show(error) }
            // Listening couldn't start (no permission, no microphone): end
            // rather than sit on a listening glow with the screen held awake.
            if run == current, state == .listening, !listener.isListening { end() }
        }
    }

    private func ask() async {
        guard state == .listening, let chat else { return }
        let current = run
        let question = (await listener.stop() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == .listening, run == current else { return }
        guard !question.isEmpty else { listen(); return }

        state = .thinking

        let before = chat.turns.count
        chat.send(question, withFile: false)
        guard chat.turns.count > before, let id = chat.turns.last?.id else {
            // The chat was still busy with a typed question; try again shortly.
            listen()
            return
        }
        turnID = id
        speaker.reset()
        follow = chat.$turns.combineLatest(chat.$phase)
            .receive(on: RunLoop.main)
            .sink { [weak self] turns, phase in self?.answerChanged(turns, done: phase == .idle) }
    }

    private func answerChanged(_ turns: [ChatSessionViewModel.Turn], done: Bool) {
        guard state != .off, let id = turnID else { return }
        guard let turn = turns.first(where: { $0.id == id }) else {
            // The chat was cleared mid-turn (model change, 24-hour cleanup).
            follow = nil
            turnID = nil
            speaker.stop()
            listen()
            return
        }
        if done, turn.answer.isEmpty, let error = turn.errorMessage {
            follow = nil
            turnID = nil
            show(error)
            return
        }
        // Clear the turn before the last feed: with nothing left to say, the
        // speaker reports it's finished right away, and answerSpoken() needs
        // to see the turn as over.
        if done {
            follow = nil
            turnID = nil
        }
        speaker.feed(turn.answer, final: done)
        if speaker.isSpeaking, state == .thinking { state = .speaking }
    }

    private func answerSpoken() {
        guard state == .thinking || state == .speaking, turnID == nil else { return }
        listen()
    }

    /// Shows an error at the top and ends the conversation.
    private func show(_ message: String) {
        end()
        fadeTask?.cancel()
        captionFading = false
        caption = message
        fade(after: 3)
    }

    private func fade(after seconds: Double) {
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 1.2)) { self?.captionFading = true }
        }
    }
}

/// A Siri-style light around the screen's edge while a voice conversation is
/// on: a thin bright rim with a soft bloom inward, colors flowing around the
/// edge in lumps that travel (siriGlow in AvatarShaders.metal, one GPU pass).
/// Listening: it swells with your voice. Thinking: dimmer and slower.
/// Speaking: it breathes. Redrawn 60 times a second only while it's visible;
/// fades in and out instead of switching.
struct VoiceGlow: View {
    var state: VoiceConversation.State
    /// Read each frame for the voice level, not observed: observing would
    /// re-run this view ~47 times a second on top of the 60 fps timeline.
    let listener: SpeechListener

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var intensity = Smoother()
    @State private var level = Smoother()
    @State private var faded = true
    /// Shows and hides the whole glow: a steady ramp eased at both ends, so it
    /// starts gently instead of popping in.
    @State private var presence = Ramp(fadeIn: 0.8, fadeOut: 0.6)
    /// Drives the clock, so thinking can slow the flow without a jump.
    @State private var clock = Clock()

    /// Moves 0→1 (or back) at a steady rate; `value` is that eased.
    final class Ramp {
        private var raw = 0.0
        private var last: Date?
        let fadeIn: Double, fadeOut: Double
        init(fadeIn: Double, fadeOut: Double) { self.fadeIn = fadeIn; self.fadeOut = fadeOut }
        func step(on: Bool, at date: Date) -> Double {
            let dt = min(last.map { date.timeIntervalSince($0) } ?? 0, 1.0 / 30)
            last = date
            raw = on ? min(1, raw + dt / fadeIn) : max(0, raw - dt / fadeOut)
            return raw * raw * (3 - 2 * raw)
        }
        func restartClock() { last = nil }
    }

    final class Clock {
        var time: Double = 0
        var last: Date?
        func restartClock() { last = nil }
        func advance(to date: Date, rate: Double) -> Double {
            let dt = min(last.map { date.timeIntervalSince($0) } ?? 0, 0.1)
            last = date
            time += dt * rate
            return time
        }
    }

    private var targetIntensity: Double {
        switch state {
        case .off: return 0
        case .listening: return 0.75
        case .thinking: return 0.45
        case .speaking: return 0.85
        }
    }

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1 / 60, paused: faded)) { context in
                Rectangle()
                    .fill(.white)
                    .colorEffect(frame(at: context.date, size: geo.size))
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: state) {
            if state != .off {
                if faded {
                    // Waking up: start the clocks fresh so the first frame
                    // doesn't jump by however long it was hidden.
                    presence.restartClock()
                    clock.restartClock()
                    intensity.restartClock()
                    level.restartClock()
                }
                faded = false
            } else {
                // Let it fade out, then stop drawing.
                try? await Task.sleep(nanoseconds: 900_000_000)
                if !Task.isCancelled { faded = true }
            }
        }
    }

    /// Steps the clock and the eased values one frame, and returns the shader.
    private func frame(at date: Date, size: CGSize) -> Shader {
        let rate = (reduceMotion ? 0.3 : 1) * (state == .thinking ? 0.45 : 1)
        let t = clock.advance(to: date, rate: rate)
        // Between states (listening, thinking, speaking) the strength eases;
        // showing and hiding is the ramp.
        var k = intensity.step(toward: state == .off ? intensity.value : targetIntensity, at: date, speed: 3)
        k *= presence.step(on: state != .off, at: date)
        if state == .speaking { k *= 0.85 + 0.15 * sin(t * 3.2) }
        let voice = state == .listening ? Double(listener.level) : 0
        let l = level.step(toward: voice, at: date, speed: voice > level.value ? 14 : 5)
        return ShaderLibrary.siriGlow(.float2(size.width, size.height), .float(Float(t)),
                                      .float(Float(k)), .float(Float(l)), .float(Self.cornerRadius))
    }

    /// Roughly the screen's corner curve: iPads have small corners, iPhones
    /// with a home button (no bottom safe area) have square ones, recent
    /// iPhones about 55–60. The glow is soft enough that a few points either
    /// way don't show.
    static let cornerRadius: Float = {
        if UIDevice.current.userInterfaceIdiom == .pad { return 18 }
        let bottomInset = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.safeAreaInsets.bottom }
            .first ?? 34
        return bottomInset > 0 ? 58 : 0
    }()
}

/// Eases a value toward a target over time. A reference type so a
/// TimelineView can step it each frame without causing another update.
final class Smoother {
    private(set) var value: Double
    private var last: Date?
    init(_ value: Double = 0) { self.value = value }
    func restartClock() { last = nil }

    /// `speed` is roughly 1 / seconds to get most of the way there.
    @discardableResult
    func step(toward target: Double, at date: Date, speed: Double) -> Double {
        let dt = min(last.map { date.timeIntervalSince($0) } ?? 0, 0.1)
        last = date
        value += (target - value) * (1 - exp(-dt * speed))
        return value
    }
}
