import AVFoundation
import QuartzCore
import Speech
import os.log

// The recognizers voice typing feeds: shared by the app (VoiceHost, the
// route that opens Glyf) and the keyboard (KeyboardVoice, which hears in
// place through WebAudioCapture). Moved out of VoiceHost.swift 2026-12-11.
// MARK: - Recognizers

/// One utterance's recognizer. `append` comes from the audio thread; the
/// callbacks arrive on main.
class VoiceRecognizer {
    var onPartial: ((String) -> Void)?
    var onFinal: ((String) -> Void)?
    var onError: ((String) -> Void)?
    /// A stand-in loudness (the simulator's script), else nil: the mic's.
    var simulatedLevel: Float? { nil }
    func begin() {}
    func append(_ buffer: AVAudioPCMBuffer) {}
    func finish() {}
    func cancel() {}
}

/// SFSpeechRecognizer, on the phone whenever it can be.
final class SpeechRecognizer: VoiceRecognizer {
    private let recognizer = SFSpeechRecognizer()
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private var latest = ""
    private var done = false
    /// What was said before a pause. Apple's on-device recognizer starts its
    /// transcript over after a pause without marking the earlier words
    /// final, so "hello, how are you … meet me at 5" came back as only
    /// "meet me at 5" (Arpit, 16 Dec). The earlier words are kept here.
    private var committed = ""
    private var firstStart: TimeInterval?

    override func begin() {
        guard let recognizer, recognizer.isAvailable else {
            onError?("Speech recognition isn't available"); return
        }
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        #if targetEnvironment(simulator)
        // The simulator has no on-device speech models (kLSRErrorDomain 300
        // "Failed to initialize recognizer"; SpeechAnalyzer lists no audio
        // formats), so a simulator build hears through Apple's servers.
        let onDevice = false
        #else
        let onDevice = recognizer.supportsOnDeviceRecognition
        #endif
        if onDevice {
            request.requiresOnDeviceRecognition = true
        } else {
            // The usage strings promise speech stays on the iPhone. Only a
            // debug build (the simulator) may use Apple's servers.
            #if !DEBUG
            onError?("Voice typing isn't available in this language yet"); return
            #endif
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, !self.done else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    let start = result.bestTranscription.segments.first?.timestamp
                    if SpeechCarry.restarted(previous: self.latest, previousStart: self.firstStart, next: text, nextStart: start) {
                        self.committed = SpeechCarry.join(self.committed, self.latest)
                    }
                    self.firstStart = start
                    self.latest = text
                    let all = SpeechCarry.join(self.committed, text)
                    if result.isFinal {
                        self.done = true
                        self.onFinal?(all)
                    } else {
                        self.onPartial?(all)
                    }
                } else if let error {
                    self.done = true
                    let e = error as NSError
                    Logger(subsystem: "so.glyf.app", category: "voice")
                        .error("GLYF_VOICE speech error \(e.domain, privacy: .public) \(e.code) \(e.localizedDescription, privacy: .public)")
                    // "No speech detected" after stop is an empty result, not a failure.
                    let all = SpeechCarry.join(self.committed, self.latest)
                    all.isEmpty ? self.onError?("Didn't catch that") : self.onFinal?(all)
                }
            }
        }
    }

    override func append(_ buffer: AVAudioPCMBuffer) { request.append(buffer) }
    override func finish() { request.endAudio() }
    override func cancel() {
        done = true
        task?.cancel()
        request.endAudio()
    }
}

#if DEBUG && targetEnvironment(simulator)
/// The simulator has no speech models: SFSpeechRecognizer fails with
/// kLSRErrorDomain 300 "Failed to initialize recognizer" (on-device and
/// server alike) and SpeechAnalyzer lists no audio formats (iOS 26.5
/// runtime, 2026-11-04). So a simulator build "hears" a script, a word at
/// a time at a speaking pace with pauses after each sentence, punctuated as
/// a recognizer with addsPunctuation writes it, and a loudness that rises
/// and falls with the words. The microphone, the background session and
/// the keyboard round trip stay real. The script is bridge/voice-test.txt in
/// the App Group when present ("#silence" hears nothing).
final class ScriptRecognizer: VoiceRecognizer {
    private var timer: Timer?
    private var said: [String] = []
    private var queue: [String] = []
    private var wait = 0
    private var talking = false
    private let born = CACurrentMediaTime()

    static let standard = "Hey, are you free for dinner on Friday? I was thinking we could try "
        + "that new Thai place downtown. Let me know what works for you!"

    static var script: [String] {
        let custom = AppGroupStore.bridgeDir
            .flatMap { try? String(contentsOf: $0.appendingPathComponent("voice-test.txt"), encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if custom == "#silence" { return [] }
        let text = (custom?.isEmpty == false ? custom! : standard)
        return text.split(separator: " ").map(String.init)
    }

    override var simulatedLevel: Float? {
        guard talking else { return 0.04 + Float.random(in: 0...0.03) }
        let t = CACurrentMediaTime() - born
        let syllables = 0.5 + 0.5 * sin(t * 13.0)
        let phrase = 0.65 + 0.35 * sin(t * 2.9)
        return Float(min(1, 0.22 + 0.7 * syllables * phrase + Double.random(in: -0.06...0.06)))
    }

    override func begin() {
        queue = Self.script
        // Ticks of 0.1 s: a word every three, a breath after a sentence.
        wait = 4
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.step()
        }
    }

    private func step() {
        guard !queue.isEmpty else { talking = false; return }
        if wait > 0 {
            wait -= 1
            if wait <= 2 { talking = true }
            return
        }
        let word = queue.removeFirst()
        said.append(word)
        onPartial?(said.joined(separator: " "))
        if let last = word.last, ".?!".contains(last) {
            wait = 8; talking = false
        } else if word.hasSuffix(",") {
            wait = 4
        } else {
            wait = 2
        }
    }

    override func finish() {
        timer?.invalidate()
        talking = false
        var text = said.joined(separator: " ")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            guard !text.isEmpty else { self.onError?("Didn't catch that"); return }
            if let last = text.last, !".?!".contains(last) { text += "." }
            self.onFinal?(text.prefix(1).uppercased() + text.dropFirst())
        }
    }

    override func cancel() { timer?.invalidate(); talking = false }
}
#endif

/// iOS 26's SpeechAnalyzer with a DictationTranscriber: on the phone, with
/// punctuation, and no one-minute cap.
@available(iOS 26, *)
final class AnalyzerRecognizer: VoiceRecognizer {
    private let format: AVAudioFormat
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private var converter: AVAudioConverter?
    private var finalized = ""
    private var volatile = ""
    private var cancelled = false

    private static var locale: Locale { Locale.current }

    /// Long, progressive dictation with the recognizer's own punctuation.
    private static var preset: DictationTranscriber.Preset {
        var p = DictationTranscriber.Preset.progressiveLongDictation
        p.transcriptionOptions.insert(.punctuation)
        return p
    }

    /// The analyzer's audio format when the dictation model for this
    /// phone's language is installed; otherwise asks for it (for next time)
    /// and answers nil.
    static func readyFormat() async -> AVAudioFormat? {
        let log = Logger(subsystem: "so.glyf.app", category: "voice")
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Self.locale) else {
            log.log("GLYF_VOICE analyzer: \(Self.locale.identifier, privacy: .public) unsupported")
            return nil
        }
        let module = DictationTranscriber(locale: locale, preset: preset)
        let status = await AssetInventory.status(forModules: [module])
        log.log("GLYF_VOICE analyzer: \(locale.identifier, privacy: .public) status=\(String(describing: status), privacy: .public)")
        guard status == .installed else {
            guard status == .supported else { return nil }
            Task.detached {
                do {
                    if let req = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
                        try await req.downloadAndInstall()
                    }
                    log.log("GLYF_VOICE analyzer model installed")
                } catch {
                    log.error("GLYF_VOICE analyzer install failed \(error.localizedDescription, privacy: .public)")
                }
            }
            return nil
        }
        if let best = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) {
            return best
        }
        let formats = await module.availableCompatibleAudioFormats
        log.log("GLYF_VOICE analyzer: no best format, \(formats.count) compatible: \(formats.map(\.description).joined(separator: " | "), privacy: .public)")
        return formats.first
    }

    init(format: AVAudioFormat) {
        self.format = format
        transcriber = DictationTranscriber(locale: Self.locale, preset: Self.preset)
        analyzer = SpeechAnalyzer(modules: [transcriber])
        (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
        super.init()
    }

    override func begin() {
        let transcriber = self.transcriber
        Task { [weak self] in
            do {
                for try await r in transcriber.results {
                    let text = String(r.text.characters)
                    await MainActor.run {
                        guard let self, !self.cancelled else { return }
                        if r.isFinal {
                            self.finalized = Self.join(self.finalized, text)
                            self.volatile = ""
                        } else {
                            self.volatile = text
                        }
                        self.onPartial?(Self.join(self.finalized, self.volatile))
                    }
                }
                await MainActor.run {
                    guard let self, !self.cancelled else { return }
                    self.onFinal?(Self.join(self.finalized, self.volatile))
                }
            } catch {
                await MainActor.run {
                    guard let self, !self.cancelled else { return }
                    let heard = Self.join(self.finalized, self.volatile)
                    heard.isEmpty ? self.onError?("Didn't catch that") : self.onFinal?(heard)
                }
            }
        }
        let analyzer = self.analyzer, input = self.input, format = self.format
        Task {
            do {
                try await analyzer.prepareToAnalyze(in: format)
                try await analyzer.start(inputSequence: input)
            } catch {
                await MainActor.run { [weak self] in self?.onError?("Speech recognition isn't available") }
            }
        }
    }

    private static func join(_ a: String, _ b: String) -> String {
        let a = a.trimmingCharacters(in: .whitespaces), b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    override func append(_ buffer: AVAudioPCMBuffer) {
        guard let converted = convert(buffer) else { return }
        feed.yield(AnalyzerInput(buffer: converted))
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        guard let converter else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }

    override func finish() {
        feed.finish()
        let analyzer = self.analyzer
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    override func cancel() {
        cancelled = true
        feed.finish()
        let analyzer = self.analyzer
        Task { await analyzer.cancelAndFinishNow() }
    }
}
