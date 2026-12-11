import AVFoundation
import Speech
import UIKit
import os.log

/// Voice typing heard in place: the keyboard's own microphone
/// (WebAudioCapture) feeding the same on-device recognizers the app uses
/// (VoiceRecognizers.swift), so the mic no longer opens Glyf and nothing
/// listens between utterances (Arpit, 2026-12-11). The app route (VoiceLink)
/// stays for what this can't do: permissions not granted yet, Lockdown Mode
/// (no WebKit media), a recognizer model still to fetch.
final class KeyboardVoice {
    /// Words so far (live, partial), on main.
    var onPartial: ((String) -> Void)?
    /// Loudness for the wave, 0–1, on main.
    var onLevel: ((Float) -> Void)?
    /// Everything heard, once the last of it is in.
    var onFinal: ((String) -> Void)?
    /// Over without words. `fallBack` is true when the microphone never
    /// opened here, so the app route should take this tap.
    var onFailed: ((_ reason: String, _ fallBack: Bool) -> Void)?

    private let log = Logger(subsystem: "so.glyf.keyboard", category: "voice")
    private let capture = WebAudioCapture()
    private var recognizer: VoiceRecognizer?
    private var carried = ""
    private var restarts: [Double] = []
    private(set) var listening = false
    private var heard = false
    private var run = 0
    /// The microphone must answer this soon, or the app route takes over.
    static let startTimeout: TimeInterval = 4

    /// Microphone and speech both granted (to Glyf, in the app). Until then
    /// the app route asks for them.
    static var permitted: Bool {
        AVAudioApplication.shared.recordPermission == .granted
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Whether the recognizer can run on this phone right now without
    /// fetching a model (the app route fetches it).
    static var recognizerReady: Bool {
        #if DEBUG && targetEnvironment(simulator)
        return true
        #else
        return SFSpeechRecognizer()?.supportsOnDeviceRecognition == true
        #endif
    }

    init() {
        capture.onAudio = { [weak self] buffer, rms in
            guard let self, self.listening else { return }
            self.heard = true
            self.recognizer?.append(buffer)
            self.onLevel?(self.recognizer?.simulatedLevel ?? VoiceLink.normalizedLevel(rms: rms))
        }
        capture.onStarted = { [weak self] in self?.log.log("GLYF_VOICE in-keyboard mic on") }
        capture.onEnded = { [weak self] reason in self?.captureEnded(reason) }
    }

    /// Loads the capture page early, so the first tap starts at once.
    func attach(to view: UIView) { capture.attach(to: view) }

    func start() {
        run += 1
        let thisRun = run
        listening = true
        heard = false
        carried = ""
        restarts = []
        startRecognizer()
        capture.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startTimeout) { [weak self] in
            guard let self, self.run == thisRun, self.listening, !self.heard else { return }
            self.log.error("GLYF_VOICE in-keyboard mic silent, falling back")
            self.stopAll()
            self.onFailed?("The microphone didn't start", true)
        }
    }

    /// ✓: the microphone goes now; the words come once the recognizer has
    /// the last of them.
    func finish() {
        guard listening else { return }
        listening = false
        capture.stop()
        if let recognizer { recognizer.finish() } else { deliver() }
    }

    /// ✕, or the keyboard going away: nothing comes back.
    func cancel() {
        run += 1
        stopAll()
    }

    func tearDown() {
        cancel()
        capture.tearDown()
    }

    private func stopAll() {
        listening = false
        capture.stop()
        recognizer?.cancel()
        recognizer = nil
    }

    private func captureEnded(_ reason: String) {
        log.error("GLYF_VOICE in-keyboard capture ended: \(reason, privacy: .public)")
        guard listening else { return }
        let neverOpened = !heard
        listening = false
        if neverOpened {
            recognizer?.cancel()
            recognizer = nil
            onFailed?(reason, true)
        } else {
            // A call or Siri took the microphone: what was heard goes in.
            recognizer?.finish()
        }
    }

    private func makeRecognizer() -> VoiceRecognizer {
        #if DEBUG && targetEnvironment(simulator)
        return ScriptRecognizer()
        #else
        return SpeechRecognizer()
        #endif
    }

    private func startRecognizer() {
        let r = makeRecognizer()
        let thisRun = run
        r.onPartial = { [weak self] text in
            guard let self, self.run == thisRun else { return }
            self.onPartial?(VoiceLink.live(VoiceLink.joined(self.carried, text)))
        }
        r.onFinal = { [weak self] text in
            guard let self, self.run == thisRun else { return }
            let all = VoiceLink.joined(self.carried, text)
            self.recognizer = nil
            // Stopped by itself after a pause while still listening: the
            // words carry into a new stretch, as in the app.
            if self.listening, self.mayRestart() {
                self.carried = all
                self.startRecognizer()
                return
            }
            self.carried = all
            self.deliver()
        }
        r.onError = { [weak self] message in
            guard let self, self.run == thisRun else { return }
            self.recognizer = nil
            if self.listening, self.mayRestart() {
                self.startRecognizer()
                return
            }
            if self.carried.isEmpty {
                self.stopAll()
                self.onFailed?(message, false)
            } else {
                self.deliver()
            }
        }
        recognizer = r
        r.begin()
    }

    private func deliver() {
        let words = carried
        stopAll()
        if words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            onFailed?("Didn't catch that", false)
        } else {
            onFinal?(words)
        }
    }

    private func mayRestart() -> Bool {
        let now = Date().timeIntervalSince1970
        restarts = restarts.filter { now - $0 < 8 }
        guard restarts.count < 4 else { return false }
        restarts.append(now)
        return true
    }
}
