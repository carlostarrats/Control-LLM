//
//  SpeechListener.swift
//  Control LLM
//
//  Speech to text, on the phone only. iOS 26+ uses SpeechAnalyzer, whose model
//  lives in system storage and runs outside the app's memory, so it doesn't
//  compete with the loaded LLM. Older iOS uses SFSpeechRecognizer, and only if
//  it can run on the device: audio never goes to Apple's servers, which is
//  the point of an offline app.
//

import AVFoundation
import Speech
import SwiftUI

@MainActor
final class SpeechListener: ObservableObject {
    /// Everything heard so far: final words plus the live guess at the end.
    @Published private(set) var transcript = ""
    @Published private(set) var isListening = false
    /// Microphone loudness, 0...1, for the voice glow.
    @Published private(set) var level: Float = 0
    @Published private(set) var errorMessage: String?

    /// When set, `onEndOfSpeech` fires after this long with no new words.
    var endOfSpeechSilence: TimeInterval?
    var onEndOfSpeech: ((String) -> Void)?
    /// When set, `onIdle` fires after this long with no words at all (counted
    /// from the start, then from the last word), so a forgotten microphone
    /// doesn't run until the screen locks.
    var idleTimeout: TimeInterval?
    var onIdle: (() -> Void)?
    /// Fires when iOS takes the audio away mid-listen: a call, Siri, another
    /// app, or headphones connecting. Listening has already stopped.
    var onInterrupted: (() -> Void)?

    /// A fresh engine for each run: after headphones connect, a reused one can
    /// report a stale input format, and installing a tap with it crashes.
    private var engine = AVAudioEngine()
    private var session: (any ListeningSession)?
    /// This run's hold on the shared audio session, given back on every way
    /// out so other apps' music comes back up.
    private var lease: AudioSessionLease?
    private var silenceTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    /// Bumped by every start, stop and cancel. A run whose token is no longer
    /// current cleans up only its own pieces and never touches shared state.
    private var startToken = 0
    private var observers: [NSObjectProtocol] = []
    /// While `stop()` waits for the last words: they still count, but no new
    /// end-of-speech timer is armed.
    private var stopping = false
    /// The current run's setup, cancelled when it's abandoned so its awaits
    /// end early where the system allows.
    private var setupTask: Task<Void, Never>?

    /// True from a tap until listening begins, fails, is cancelled or times
    /// out. The mic button ignores taps meanwhile. A stuck abandoned run
    /// doesn't keep it true: cancel() clears it.
    @Published private(set) var isStarting = false
    /// How long setup may take after the permission prompts (on iOS 26 this
    /// can include downloading the speech model).
    var setupTimeout: TimeInterval = 25

    /// Returns once listening has begun, failed, been cancelled, or setup ran
    /// past `setupTimeout` (then `errorMessage` says so).
    func start() async {
        guard !isListening, !isStarting else { return }
        startToken += 1
        let token = startToken
        errorMessage = nil
        transcript = ""
        stopping = false
        isStarting = true
        guard await Self.requestPermissions() else {
            if token == startToken {
                isStarting = false
                errorMessage = NSLocalizedString("Allow the microphone and speech recognition in Settings to talk.", comment: "")
            }
            return
        }
        guard token == startToken else { return }

        // Whichever comes first: setup finishing, or the time limit. Setup
        // that finishes later finds its token stale and cleans up after itself.
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(c)
            let limit = setupTimeout
            let timer = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if let self, token == self.startToken, !self.isListening {
                    self.cancel()
                    self.errorMessage = NSLocalizedString("Still getting speech ready. Try again in a moment.", comment: "")
                }
                once.resume()
            }
            setupTask = Task { [weak self] in
                await self?.setUp(token)
                timer.cancel()
                once.resume()
            }
        }
    }

    private func setUp(_ token: Int) async {
        // Everything this run creates stays local until it's known to be
        // current, so a stale run only cleans up its own pieces.
        let engine = AVAudioEngine()
        var lease: AudioSessionLease?
        var tapInstalled = false
        var made: (any ListeningSession)?
        func abandon() {
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                engine.stop()
            }
            if let made { Task { await made.cancel() } }
            lease?.release()
        }
        do {
            // The slow part (on iOS 26, maybe downloading the speech model)
            // runs before the audio session is taken, so music isn't ducked
            // while it waits.
            if #available(iOS 26, *), SpeechTranscriber.isAvailable {
                try await AnalyzerSession.modelReady()
                guard token == startToken else { return }
            }
            let hold = AudioSessionLease()
            lease = hold
            try await hold.activate()
            guard token == startToken else { abandon(); return }

            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "SpeechListener", code: 3, userInfo: [NSLocalizedDescriptionKey:
                    NSLocalizedString("No microphone is available.", comment: "")])
            }
            // Words from an earlier run (still arriving after a quick stop and
            // restart) are dropped.
            let update: @MainActor (String) -> Void = { [weak self] text in
                guard let self, token == self.acceptedToken else { return }
                self.heard(text)
            }
            let session: any ListeningSession
            if #available(iOS 26, *), SpeechTranscriber.isAvailable {
                session = try await AnalyzerSession.make(inputFormat: format, update: update)
            } else {
                session = try RecognizerSession.make(update: update)
            }
            made = session
            guard token == startToken else { abandon(); return }

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                session.append(buffer)
                let level = Self.loudness(buffer)
                DispatchQueue.main.async { if let self { self.level = self.level * 0.6 + level * 0.4 } }
            }
            tapInstalled = true
            try await Task.detached(priority: .userInitiated) {
                engine.prepare()
                try engine.start()
            }.value
            guard token == startToken else { abandon(); return }

            self.engine = engine
            self.session = session
            self.lease = lease
            setupTask = nil
            acceptedToken = token
            isStarting = false
            isListening = true
            watchForInterruptions()
            restartIdleTimer()
        } catch {
            abandon()
            guard token == startToken else { return }
            isStarting = false
            errorMessage = NSLocalizedString("Couldn't start listening.", comment: "") + " " + error.localizedDescription
            teardown()
        }
    }

    /// Stops listening and waits for the last words. Returns the transcript,
    /// or nil when this stop didn't finish the run (nothing was listening yet,
    /// another stop is already finishing it, or something cancelled it
    /// meanwhile), so the caller doesn't put back text that was already used.
    @discardableResult
    func stop() async -> String? {
        // Already stopping (a second tap): the first stop finishes the job.
        if stopping { return nil }
        // Not listening yet: stopping a start is cancelling it.
        guard let session else { cancel(); return nil }
        startToken += 1
        // The last words arrive during finish(); they still pass, because
        // updates are checked against `acceptedToken`, which only teardown clears.
        let token = startToken
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.session = nil
        stopping = true
        await Self.finish(session, within: 4)
        // Something else (cancel, a new start) took over meanwhile; it has
        // already cleaned up.
        guard token == startToken else { return nil }
        startToken += 1
        teardown()
        return transcript
    }

    /// Stops at once and drops whatever was still being worked out.
    func cancel() {
        startToken += 1
        isStarting = false
        setupTask?.cancel()
        setupTask = nil
        // Nothing running: don't touch the engine (that would create the
        // microphone input just to stop it). A start in progress sees its
        // token go stale and cleans up after itself.
        guard session != nil || isListening else { teardown(); return }
        let session = self.session
        self.session = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        teardown()
        if let session { Task { await session.cancel() } }
    }

    /// The run whose words are accepted: set when a run starts listening,
    /// cleared by teardown. Kept apart from `startToken` so stop() can block
    /// new starts at once and still take in the last words.
    private var acceptedToken = 0

    private func heard(_ text: String) {
        guard text != transcript else { return }
        transcript = text
        guard !stopping else { return }
        restartIdleTimer()
        guard let wait = endOfSpeechSilence, !text.isEmpty else { return }
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isListening, !self.stopping else { return }
            self.onEndOfSpeech?(self.transcript)
        }
    }

    private func restartIdleTimer() {
        idleTask?.cancel()
        guard let wait = idleTimeout else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, self.isListening, !self.stopping else { return }
            self.onIdle?()
        }
    }

    /// Calls, Siri, other apps taking the microphone, and route changes
    /// (headphones) stop the engine underneath us; stop cleanly and say so.
    private func watchForInterruptions() {
        stopWatching()
        let center = NotificationCenter.default
        let interrupted: @Sendable (Notification) -> Void = { [weak self] note in
            if note.name == AVAudioSession.interruptionNotification,
               let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: raw) != .began { return }
            Task { @MainActor in
                guard let self, self.isListening else { return }
                self.cancel()
                self.onInterrupted?()
            }
        }
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil, using: interrupted),
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil, using: interrupted)
        ]
    }

    private func stopWatching() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func teardown() {
        silenceTask?.cancel()
        silenceTask = nil
        idleTask?.cancel()
        idleTask = nil
        stopWatching()
        stopping = false
        acceptedToken = 0
        isListening = false
        level = 0
        lease?.release()
        lease = nil
    }

    /// Waits for the last words, but not forever: if the recognizer doesn't
    /// wrap up in time, it's cancelled and what was heard so far is kept.
    private static func finish(_ session: any ListeningSession, within seconds: TimeInterval) async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            let once = ResumeOnce(c)
            let timer = Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                guard !Task.isCancelled else { return }
                once.resume()
                await session.cancel()
            }
            Task {
                await session.finish()
                timer.cancel()
                once.resume()
            }
        }
    }

    private static func requestPermissions() async -> Bool {
        let mic = await AVAudioApplication.requestRecordPermission()
        let speech = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        return mic && speech
    }

    /// RMS of the buffer, scaled so normal speech lands around 0.5.
    nonisolated private static func loudness(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 8)
    }
}

/// One listening run. `append` is called on the audio thread.
private protocol ListeningSession: AnyObject, Sendable {
    func append(_ buffer: AVAudioPCMBuffer)
    func finish() async
    func cancel() async
}

// MARK: - iOS 26+: SpeechAnalyzer

@available(iOS 26, *)
private final class AnalyzerSession: ListeningSession, @unchecked Sendable {
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let resultsTask: Task<Void, Never>

    private init(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation,
                 format: AVAudioFormat, inputFormat: AVAudioFormat, resultsTask: Task<Void, Never>) {
        self.analyzer = analyzer
        self.input = input
        self.format = format
        self.converter = inputFormat == format ? nil : AVAudioConverter(from: inputFormat, to: format)
        self.resultsTask = resultsTask
    }

    /// One download shared by every listener, and never cancelled by an
    /// abandoned start: a timeout only stops waiting, so the next tap finds
    /// the download further along (or done) instead of starting over.
    @MainActor private static var download: Task<Void, Error>?

    @MainActor static func modelReady() async throws {
        let task = download ?? Task.detached(priority: .userInitiated) { try await prepareModel() }
        download = task
        do {
            try await task.value
        } catch {
            // Let the next tap try again.
            if download == task { download = nil }
            throw error
        }
    }

    /// Downloads the speech model if the system doesn't have it yet (once).
    private static func prepareModel() async throws {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    static func make(inputFormat: AVAudioFormat, update: @escaping @MainActor (String) -> Void) async throws -> AnalyzerSession {
        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) ?? Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        // The speech model is downloaded once by the system, then kept.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw NSError(domain: "SpeechListener", code: 1)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.prepareToAnalyze(in: format)

        let resultsTask = Task {
            var final = AttributedString()
            do {
                for try await result in transcriber.results {
                    if result.isFinal {
                        final += result.text
                        await update(String(final.characters))
                    } else {
                        await update(String((final + result.text).characters))
                    }
                }
            } catch {}
        }
        try await analyzer.start(inputSequence: stream)
        return AnalyzerSession(analyzer: analyzer, input: continuation, format: format,
                               inputFormat: inputFormat, resultsTask: resultsTask)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { input.yield(AnalyzerInput(buffer: buffer)); return }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
    }

    func finish() async {
        input.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await resultsTask.value
    }

    func cancel() async {
        input.finish()
        await analyzer.cancelAndFinishNow()
        resultsTask.cancel()
    }
}

// MARK: - iOS 18.5–25: on-device SFSpeechRecognizer

private final class RecognizerSession: ListeningSession, @unchecked Sendable {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private var done: CheckedContinuation<Void, Never>?
    /// Set when the recognizer has already ended, possibly before `finish()`
    /// was called; `finish()` then returns at once instead of waiting forever.
    private var finished = false
    private let lock = NSLock()

    static func make(update: @escaping @MainActor (String) -> Void) throws -> RecognizerSession {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            throw NSError(domain: "SpeechListener", code: 2, userInfo: [NSLocalizedDescriptionKey:
                NSLocalizedString("This device can't recognize speech offline in this language.", comment: "")])
        }
        let session = RecognizerSession()
        session.request.shouldReportPartialResults = true
        session.request.requiresOnDeviceRecognition = true
        session.task = recognizer.recognitionTask(with: session.request) { [weak session] result, error in
            if let result {
                let text = result.bestTranscription.formattedString
                Task { @MainActor in update(text) }
            }
            if error != nil || result?.isFinal == true { session?.resumeDone() }
        }
        return session
    }

    func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }

    func finish() async {
        await withCheckedContinuation { c in
            let already = lock.withLock { () -> Bool in
                if finished { return true }
                done = c
                return false
            }
            if already { c.resume() } else { request.endAudio() }
        }
    }

    func cancel() async {
        task?.cancel()
        resumeDone()
    }

    private func resumeDone() {
        let c = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            finished = true
            defer { done = nil }
            return done
        }
        c?.resume()
    }
}

// MARK: - Shared audio session

/// One hold on the app-wide audio session. The session stays on while any
/// hold is out (a listening run, a voice conversation) and turns off when the
/// last one is given back, so one part of the app can't switch audio off under
/// another. All switches run on one serial queue, in the order asked.
@MainActor
final class AudioSessionLease {
    private static var holders = 0
    nonisolated private static let queue = DispatchQueue(label: "control.audio-session", qos: .userInitiated)
    private var held = false

    init() {
        held = true
        Self.holders += 1
    }

    /// Turns the session on (play-and-record) and waits for it.
    func activate() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            Self.queue.async {
                do {
                    let audio = AVAudioSession.sharedInstance()
                    if audio.category != .playAndRecord {
                        // A2DP: spoken answers go to Bluetooth headphones, with
                        // the device's own mic still used for listening.
                        try audio.setCategory(.playAndRecord, mode: .default,
                                              options: [.defaultToSpeaker, .duckOthers, .allowBluetoothA2DP])
                    }
                    // So the voice button's tap can still be felt while the mic is on.
                    try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
                    try audio.setActive(true)
                    c.resume()
                } catch {
                    c.resume(throwing: error)
                }
            }
        }
    }

    /// Gives the hold back; safe to call more than once.
    func release() {
        guard held else { return }
        held = false
        Self.holders -= 1
        guard Self.holders == 0 else { return }
        Self.queue.async {
            let audio = AVAudioSession.sharedInstance()
            // Right after speech stops the session can still be busy; one
            // retry, still in order on the queue.
            if (try? audio.setActive(false, options: .notifyOthersOnDeactivation)) == nil {
                Thread.sleep(forTimeInterval: 0.3)
                try? audio.setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }
}

/// Resumes a continuation exactly once, whichever caller comes first.
@MainActor
private final class ResumeOnce {
    private var continuation: CheckedContinuation<Void, Never>?
    init(_ c: CheckedContinuation<Void, Never>) { continuation = c }
    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
