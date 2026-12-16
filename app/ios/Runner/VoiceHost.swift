import AVFoundation
import Speech
import UIKit
import os.log

/// The app's half of voice typing (VoiceLink has the protocol). The keyboard
/// can't use the microphone, so Glyf listens for it: glyf://voice (the
/// keyboard's mic, and only that) starts a session that keeps AVAudioEngine's
/// input running in the background (UIBackgroundModes audio, the orange dot)
/// for that one utterance, and feeds Apple's on-device recognizer until the
/// keyboard's stop. Two seconds after it ends the microphone goes
/// (VoiceLink.idleLifetime); the next mic tap opens Glyf again for a moment.
/// Opening Glyf never starts it. Calls, Siri and other apps taking the
/// microphone pause it; it picks up again when they are done.
final class VoiceHost {
    static let shared = VoiceHost()
    private let log = Logger(subsystem: "so.glyf.app", category: "voice")

    private var machine = VoiceMachine(now: Date().timeIntervalSince1970)
    /// Replaced after a media-services reset (the old one is dead).
    private var engine = AVAudioEngine()
    private var tapOn = false
    private var heartbeat: Timer?
    private var recognizer: VoiceRecognizer?
    /// The utterance the recognizer above belongs to.
    private var recognizing: String?
    /// The DictationTranscriber's format once its model is on the phone
    /// (iOS 26+); nil means SFSpeechRecognizer.
    private var analyzerFormat: AVAudioFormat?
    private var observers: [NSObjectProtocol] = []

    /// Touched from the audio thread: where buffers go, and when one came.
    private let lock = NSLock()
    private var sink: ((AVAudioPCMBuffer) -> Void)?
    private var lastBufferAt: Double = 0
    /// A short ring of the last idle buffers, so the first syllable said
    /// right after the tap is not lost while the keyboard's note travels.
    private var preRoll: [AVAudioPCMBuffer] = []
    private var preRollFrames: AVAudioFrameCount = 0
    private var level: Float = 0
    /// The level, about 16 times a second (VoiceLink.levelEvery), for the
    /// keyboard's wave and the listening screen's.
    private var levelTimer: Timer?
    /// Words from earlier stretches of this utterance: a recognizer that
    /// ends by itself after a long pause is followed by a new one, and the
    /// person keeps talking until ✓ (Wispr Flow does the same).
    private var carried = ""
    private var restarts: [Double] = []

    private var overlay: VoiceOverlay?

    /// A start in progress (permissions, recognizer, audio): later callers
    /// wait for it instead of starting the microphone twice.
    private var starting = false
    private var startWaiters: [(Bool) -> Void] = []
    /// The utterance the keyboard's link asked to hear, for the start in
    /// progress.
    private var queuedListen: String?
    private var resumeTry = 0
    private var sessionObservers: [NSObjectProtocol] = []

    /// DEBUG: a recording fed instead of the microphone (simulator tests).
    private var debugFile: URL?
    private var debugFeed: DispatchSourceTimer?

    private static var now: Double { Date().timeIntervalSince1970 }

    private init() {
        DarwinBus.shared.observe(VoiceLink.commandNote) { [weak self] in self?.commandArrived() }
        // Back in their chat: the screen goes, the utterance goes on.
        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.overlay?.dismiss() }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "--glyf-voice-file"), i + 1 < args.count {
            debugFile = URL(fileURLWithPath: args[i + 1])
        } else if let dir = AppGroupStore.bridgeDir {
            let f = dir.appendingPathComponent("voice-test.aiff")
            if FileManager.default.fileExists(atPath: f.path) { debugFile = f }
        }
        #endif
        // A state file left by a session that died with the app says so.
        if let s = VoiceLink.readState(), s.phase != .off {
            VoiceLink.publish(.off(now: Self.now))
        }
        // ...and so does a Live Activity it left behind.
        VoiceActivityHost.shared.end()
    }

    /// Wakes the host up so it hears the keyboard's commands.
    func boot() {}

    // MARK: Opening

    /// Both prompts answered yes before (nothing is asked here).
    static var permissionsGranted: Bool {
        AVAudioApplication.shared.recordPermission == .granted
            && SFSpeechRecognizer.authorizationStatus() == .authorized
    }

    /// Tells the keyboard whether it may hear in place: it can't read these
    /// permissions reliably from inside the extension (16 Dec 2026).
    static func publishPermissions() {
        let granted = permissionsGranted
        guard SettingsStore.current.voicePermitted != granted else { return }
        SettingsStore.update { $0.voicePermitted = granted }
    }

    /// glyf://voice[?u=<utterance>&h=<host bundle id>] from the keyboard's
    /// mic. Once listening is on, Glyf goes back to the app named by `h`
    /// when it knows that app's link (VoiceLink.returnApp); otherwise the
    /// one line says to go back.
    func open(_ url: URL, scene: UIWindowScene?) {
        let link = VoiceLink.parseOpenURL(url)
        showOverlay(in: scene)
        overlay?.show(.starting)
        log.log("GLYF_VOICE open host=\(link.host ?? "-", privacy: .public)")
        start(listenNow: link.utterance) { [weak self] ok in
            guard let self, ok else { return }
            self.goBack(to: link.host, startedAt: Self.now)
        }
    }

    /// Start Glyf Voice from Control Center, the Action button, Siri or
    /// Shortcuts (AudioRecordingIntent): the session in the background,
    /// with the Live Activity iOS asks for. False when the microphone or
    /// speech was never allowed: that needs Glyf in front.
    @MainActor
    func startFromIntent() async -> Bool {
        guard Self.permissionsGranted else { return false }
        VoiceActivityHost.shared.begin()
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            start(listenNow: nil, silent: true) { c.resume(returning: $0) }
        }
        if !ok { VoiceActivityHost.shared.end() }
        log.log("GLYF_VOICE intent start ok=\(ok)")
        return ok
    }

    /// `silent`: no screen and no permission prompt (a plain app open, an
    /// intent). `done` hears whether listening is on.
    private func start(listenNow: String?, silent: Bool = false, done: ((Bool) -> Void)? = nil) {
        if let done { startWaiters.append(done) }
        if let listenNow { queuedListen = listenNow }
        guard !starting else { return }
        starting = true
        let finish: (Bool) -> Void = { [weak self] ok in
            guard let self else { return }
            self.starting = false
            let waiters = self.startWaiters
            self.startWaiters = []
            waiters.forEach { $0(ok) }
        }
        requestPermissions(prompt: !silent) { [weak self] ok, why in
            guard let self else { return }
            guard ok else {
                if !silent {
                    self.overlay?.show(.denied(why))
                    VoiceLink.publish({ var s = VoiceLink.State.off(now: Self.now); s.error = why; return s }())
                }
                self.queuedListen = nil
                finish(false)
                return
            }
            self.prepareRecognizer {
                if !self.machine.isOn || !self.engine.isRunning {
                    do {
                        try self.startAudio()
                    } catch {
                        self.log.error("GLYF_VOICE audio failed \(error.localizedDescription, privacy: .public)")
                        #if DEBUG
                        // The simulator's input can fail; a test file still runs.
                        if self.debugFile == nil {
                            self.overlay?.show(.failed("Microphone unavailable"))
                            self.queuedListen = nil
                            finish(false)
                            return
                        }
                        #else
                        self.overlay?.show(.failed("Microphone unavailable"))
                        self.queuedListen = nil
                        finish(false)
                        return
                        #endif
                    }
                }
                #if DEBUG && targetEnvironment(simulator)
                let engineName = "simulator-script"
                #else
                let engineName = self.debugFile != nil ? "file"
                    : self.analyzerFormat != nil ? "dictation" : "speech"
                #endif
                let listen = self.queuedListen
                self.queuedListen = nil
                self.resumeTry = 0
                self.run(self.machine.open(session: UUID().uuidString, now: Self.now,
                                           listenNow: listen, engine: engineName))
                self.overlay?.show(.listening)
                self.startHeartbeat()
                finish(true)
            }
        }
    }

    // MARK: Back to the app the keyboard was in

    /// Arpit, 2026-11-04: "if Glyf opens because of the voice thing, can you
    /// send it back to the app it came from, so it's a minimum 1 second open
    /// and close". Public API only on this side: the host app's own URL
    /// scheme through UIApplication.open. Which app it was comes from the
    /// keyboard (HostAppID, private, see there); `voiceReturn` = false in
    /// settings turns the whole thing off.
    private func goBack(to host: String?, startedAt: Double) {
        guard SettingsStore.current.voiceReturn != false,
              let app = VoiceLink.returnApp(forHost: host) else { return }
        overlay?.show(.returning(app.name))
        func check() {
            guard machine.isOn else { overlay?.show(.listening); return }
            lock.lock()
            let flowing = Self.now - lastBufferAt < 1 || debugFeed != nil
            lock.unlock()
            switch VoiceLink.returnStep(sinceOpen: Self.now - startedAt, audioFlowing: flowing) {
            case .wait:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { check() }
            case .stay:
                log.log("GLYF_VOICE return: no audio, staying")
                overlay?.show(.listening)
            case .go:
                log.log("GLYF_VOICE return to \(app.name, privacy: .public)")
                UIApplication.shared.open(app.url, options: [:]) { [weak self] ok in
                    if !ok {
                        self?.log.log("GLYF_VOICE return failed")
                        self?.overlay?.show(.listening)
                    }
                }
            }
        }
        check()
    }

    // MARK: Permissions

    /// `prompt` false: only what was answered before counts (a plain open
    /// or an intent never shows a permission alert).
    private func requestPermissions(prompt: Bool = true, _ done: @escaping (Bool, String) -> Void) {
        guard prompt else {
            if AVAudioApplication.shared.recordPermission != .granted {
                done(false, "Allow the microphone in Settings › Glyf")
            } else if SFSpeechRecognizer.authorizationStatus() != .authorized {
                done(false, "Allow Speech Recognition in Settings › Glyf")
            } else {
                done(true, "")
            }
            return
        }
        let mic: (@escaping (Bool) -> Void) -> Void = { cb in
            AVAudioApplication.requestRecordPermission { ok in DispatchQueue.main.async { cb(ok) } }
        }
        mic { micOK in
            guard micOK else { done(false, "Allow the microphone in Settings › Glyf"); return }
            let status = SFSpeechRecognizer.authorizationStatus()
            if status == .authorized { done(true, ""); return }
            guard status == .notDetermined else {
                done(false, "Allow Speech Recognition in Settings › Glyf"); return
            }
            SFSpeechRecognizer.requestAuthorization { st in
                DispatchQueue.main.async {
                    st == .authorized ? done(true, "")
                        : done(false, "Allow Speech Recognition in Settings › Glyf")
                }
            }
        }
    }

    // MARK: Recognizer choice

    /// SFSpeechRecognizer on the phone wherever it can (English and the
    /// other big languages on every iPhone Glyf runs on). Where it can't,
    /// iOS 26's DictationTranscriber, also on the phone, once its model is
    /// installed (fetched the first time it is missing).
    private func prepareRecognizer(_ then: @escaping () -> Void) {
        let onDevice = SFSpeechRecognizer(locale: VoiceLanguage.locale)?.supportsOnDeviceRecognition == true
        guard #available(iOS 26, *), !onDevice || ProcessInfo.processInfo.arguments.contains("--glyf-voice-analyzer")
        else {
            analyzerFormat = nil
            then(); return
        }
        Task { @MainActor in
            let format = await AnalyzerRecognizer.readyFormat()
            self.analyzerFormat = format
            self.log.log("GLYF_VOICE analyzer ready=\(format != nil)")
            then()
        }
    }

    // MARK: Audio

    private func startAudio() throws {
        let session = AVAudioSession.sharedInstance()
        // Mixable: music keeps playing while Glyf listens (Wispr does the same).
        try session.setCategory(.playAndRecord, mode: .default,
                                options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        try installTapAndStart()
        observeSession()
        log.log("GLYF_VOICE audio on")
    }

    private func installTapAndStart() throws {
        let input = engine.inputNode
        if tapOn { input.removeTap(onBus: 0); tapOn = false }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "GlyfVoice", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No microphone input"])
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.heard(buffer, fromMic: true)
        }
        tapOn = true
        engine.prepare()
        try engine.start()
    }

    /// Audio thread.
    private func heard(_ buffer: AVAudioPCMBuffer, fromMic: Bool) {
        lock.lock()
        lastBufferAt = Self.now
        level = Self.rms(buffer)
        // While a test file plays, the microphone only keeps the app alive.
        if fromMic && debugFeed != nil { lock.unlock(); return }
        if let sink {
            lock.unlock()
            sink(buffer)
            return
        }
        preRoll.append(buffer)
        preRollFrames += buffer.frameLength
        let keep = AVAudioFrameCount(buffer.format.sampleRate * 0.4)
        while preRollFrames > keep, let first = preRoll.first {
            preRollFrames -= first.frameLength
            preRoll.removeFirst()
        }
        lock.unlock()
    }

    private static func rms(_ b: AVAudioPCMBuffer) -> Float {
        guard let ch = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += ch[i] * ch[i] }
        return (sum / Float(b.frameLength)).squareRoot()
    }

    private func stopAudio() {
        stopDebugFeed()
        if engine.isRunning { engine.stop() }
        if tapOn { engine.inputNode.removeTap(onBus: 0); tapOn = false }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        for o in observers + sessionObservers { NotificationCenter.default.removeObserver(o) }
        observers = []
        sessionObservers = []
        log.log("GLYF_VOICE audio off")
    }

    private func observeSession() {
        let nc = NotificationCenter.default
        if sessionObservers.isEmpty {
            sessionObservers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification,
                                                   object: nil, queue: .main) { [weak self] note in
                self?.interrupted(note)
            })
            sessionObservers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification,
                                                   object: nil, queue: .main) { [weak self] note in
                // A headset, CarPlay or a call's route: if the input stopped
                // with it, pick it up again.
                guard let self, self.machine.isOn, !self.engine.isRunning else { return }
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
                self.log.log("GLYF_VOICE route change \(raw), input stopped")
                self.resumeAudio()
            })
            sessionObservers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                                   object: nil, queue: .main) { [weak self] _ in
                self?.rebuildAfterReset()
            })
        }
        guard observers.isEmpty else { return }
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange,
                                        object: engine, queue: .main) { [weak self] _ in
            // A headset came or went: the input's format changed under the tap.
            guard let self, self.machine.isOn else { return }
            do { try self.installTapAndStart() } catch { self.resumeAudio() }
        })
    }

    private func interrupted(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            // A call or Siri: what was heard so far stands. The session
            // stays; only the heartbeat pauses while no audio comes in.
            log.log("GLYF_VOICE interrupted")
            if let u = machine.state.utterance, machine.state.phase == .listening {
                run(machine.handle(.init(id: UUID().uuidString, verb: .stop, at: Self.now,
                                         utterance: u), now: Self.now))
            }
        case .ended:
            let opts = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            log.log("GLYF_VOICE interruption ended resume=\(opts.contains(.shouldResume))")
            // Resumed with or without iOS's shouldResume hint: the session is
            // mixable and the person expects voice to still be there. A
            // refusal is retried for a while (resumeAudio).
            resumeTry = 0
            resumeAudio()
        @unknown default:
            break
        }
    }

    /// The input again after an interruption or a route change. Retried
    /// every 2 s for a minute while another app holds the microphone; after
    /// that the session waits, its heartbeat stale, and the next keyboard tap
    /// (which opens Glyf) or the next time Glyf comes to the front starts the
    /// audio again.
    private func resumeAudio() {
        guard machine.isOn else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning || !tapOn { try installTapAndStart() }
            resumeTry = 0
            log.log("GLYF_VOICE audio resumed")
        } catch {
            resumeTry += 1
            log.error("GLYF_VOICE resume \(self.resumeTry) failed \(error.localizedDescription, privacy: .public)")
            guard resumeTry < 30 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.machine.isOn, !self.engine.isRunning else { return }
                self.resumeAudio()
            }
        }
    }

    /// The media server restarted: every audio object is dead. A new
    /// engine, the same session.
    private func rebuildAfterReset() {
        log.log("GLYF_VOICE media services reset")
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        tapOn = false
        engine = AVAudioEngine()
        guard machine.isOn else { return }
        do {
            try startAudio()
        } catch {
            resumeAudio()
        }
    }

    // MARK: Heartbeat

    private func startHeartbeat() {
        startLevels()
        guard heartbeat == nil else { return }
        let t = Timer(timeInterval: VoiceLink.heartbeatEvery, repeats: true) { [weak self] _ in
            self?.beat()
        }
        RunLoop.main.add(t, forMode: .common)
        heartbeat = t
    }

    private func beat() {
        lock.lock()
        let flowing = Self.now - lastBufferAt < 2 || debugFeed != nil
        lock.unlock()
        run(machine.tick(now: Self.now, audioFlowing: flowing))
        if !machine.isOn { heartbeat?.invalidate(); heartbeat = nil }
    }

    private func startLevels() {
        guard levelTimer == nil else { return }
        let t = Timer(timeInterval: VoiceLink.levelEvery, repeats: true) { [weak self] _ in
            self?.levelTick()
        }
        RunLoop.main.add(t, forMode: .common)
        levelTimer = t
    }

    private func stopLevels() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    private func levelTick() {
        guard machine.isOn else { stopLevels(); return }
        lock.lock()
        let rms = level
        lock.unlock()
        let v = recognizer?.simulatedLevel ?? VoiceLink.normalizedLevel(rms: rms)
        overlay?.setLevel(v)
        run(machine.level(v))
    }

    // MARK: Commands

    private func commandArrived() {
        guard let c = VoiceLink.readCommand() else { return }
        log.log("GLYF_VOICE command \(c.verb.rawValue, privacy: .public)")
        run(machine.handle(c, now: Self.now))
    }

    /// The person ended it (the overlay's Turn off).
    func end() {
        run(machine.shutDown(now: Self.now))
        overlay?.dismiss()
    }

    // MARK: Effects

    private func run(_ effects: [VoiceMachine.Effect]) {
        for e in effects {
            switch e {
            case .beginCapture(let u): beginCapture(u)
            case .endCapture(let u): endCapture(u)
            case .abortCapture: abortCapture()
            case .shutDown:
                heartbeat?.invalidate(); heartbeat = nil
                stopLevels()
                stopAudio()
                VoiceActivityHost.shared.end()
            case .publish:
                VoiceLink.publish(machine.state)
            }
        }
    }

    private func beginCapture(_ u: String) {
        abortCapture()
        carried = ""
        restarts = []
        overlay?.setWords("")
        VoiceActivityHost.shared.update(listening: true)
        let r = startRecognizer(u)
        lock.lock()
        let early = preRoll
        preRoll = []
        preRollFrames = 0
        lock.unlock()
        if debugFile != nil {
            startDebugFeed()
        } else {
            for b in early { r.append(b) }
        }
        log.log("GLYF_VOICE listening")
    }

    private func makeRecognizer() -> VoiceRecognizer {
        #if DEBUG && targetEnvironment(simulator)
        return ScriptRecognizer()
        #else
        if #available(iOS 26, *), let format = analyzerFormat {
            return AnalyzerRecognizer(format: format)
        }
        return SpeechRecognizer()
        #endif
    }

    /// A recognizer for one stretch of utterance `u`, fed from the sink.
    @discardableResult
    private func startRecognizer(_ u: String) -> VoiceRecognizer {
        let r = makeRecognizer()
        r.onPartial = { [weak self] text in
            guard let self, self.recognizing == u else { return }
            let all = VoiceLink.joined(self.carried, text)
            self.overlay?.setWords(VoiceLink.live(all))
            self.run(self.machine.partial(all, utterance: u))
        }
        r.onFinal = { [weak self] text in
            guard let self, self.recognizing == u else { return }
            let all = VoiceLink.joined(self.carried, text)
            self.recognizing = nil
            self.recognizer = nil
            // Still listening: the recognizer stopped by itself after a
            // pause. The words carry on into a new stretch.
            if self.machine.continues(utterance: u), self.mayRestart() {
                self.log.log("GLYF_VOICE stretch ended, listening on")
                self.carried = all
                self.startRecognizer(u)
                return
            }
            self.log.log("GLYF_VOICE final chars=\(all.count)")
            self.run(self.machine.finished(all, utterance: u, now: Self.now))
        }
        r.onError = { [weak self] message in
            guard let self, self.recognizing == u else { return }
            self.log.error("GLYF_VOICE error \(message, privacy: .public)")
            self.recognizing = nil
            self.recognizer = nil
            // A quiet stretch ("no speech") mid-utterance is not the end.
            if self.machine.continues(utterance: u), self.mayRestart() {
                self.carried = self.machine.state.partial
                self.startRecognizer(u)
                return
            }
            self.run(self.machine.failed(message, utterance: u, now: Self.now))
        }
        recognizer = r
        recognizing = u
        r.begin()
        lock.lock()
        sink = { [weak r] b in r?.append(b) }
        lock.unlock()
        return r
    }

    /// At most four new stretches in eight seconds: a recognizer that keeps
    /// failing at once ends the utterance instead of spinning.
    private func mayRestart() -> Bool {
        let now = Self.now
        restarts = restarts.filter { now - $0 < 8 }
        guard restarts.count < 4 else { return false }
        restarts.append(now)
        return true
    }

    private func endCapture(_ u: String) {
        guard recognizing == u else { return }
        lock.lock(); sink = nil; lock.unlock()
        stopDebugFeed()
        recognizer?.finish()
        VoiceActivityHost.shared.update(listening: false)
    }

    private func abortCapture() {
        carried = ""
        lock.lock(); sink = nil; lock.unlock()
        stopDebugFeed()
        recognizer?.cancel()
        recognizer = nil
        recognizing = nil
        VoiceActivityHost.shared.update(listening: false)
    }

    // MARK: DEBUG: a recording in place of the microphone

    /// Plays `debugFile` into the sink at real-time pace.
    private func startDebugFeed() {
        guard let url = debugFile, let file = try? AVAudioFile(forReading: url) else { return }
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 4096
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "glyf.voice.file"))
        let every = Double(chunk) / format.sampleRate
        timer.schedule(deadline: .now(), repeating: every)
        timer.setEventHandler { [weak self] in
            guard let self, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
            if (try? file.read(into: buf, frameCount: chunk)) == nil || buf.frameLength == 0 {
                // The file is over: silence, as a person who stopped talking.
                buf.frameLength = chunk
                if let ch = buf.floatChannelData {
                    for c in 0..<Int(format.channelCount) { memset(ch[c], 0, Int(chunk) * 4) }
                }
            }
            self.heard(buf, fromMic: false)
        }
        lock.lock(); debugFeed = timer; lock.unlock()
        timer.resume()
        log.log("GLYF_VOICE feeding \(url.lastPathComponent, privacy: .public)")
    }

    private func stopDebugFeed() {
        lock.lock()
        let t = debugFeed
        debugFeed = nil
        lock.unlock()
        t?.cancel()
    }

    // MARK: Overlay

    private func showOverlay(in scene: UIWindowScene?) {
        let scene = scene ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first
        guard let scene else { return }
        if overlay == nil {
            overlay = VoiceOverlay(scene: scene, onEnd: { [weak self] in self?.end() })
        }
        overlay?.present()
    }
}

// MARK: - The screen the mic opens

/// One line and a way to turn it off, over whatever the app was showing,
/// in the keyboard panel's glass: a frosted sheet with a violet bloom and
/// the same ribbon moving with the voice. The person goes back with iOS's
/// "◀ Messages" (or a swipe along the bottom edge), or Glyf takes them back
/// itself when it knows the app they came from (VoiceHost.goBack).
final class VoiceOverlay {
    enum Mode {
        case starting, listening
        /// Listening, and on the way back to this app.
        case returning(String)
        case denied(String)
        case failed(String)
    }

    private let window: UIWindow
    private let blur = UIVisualEffectView(effect: nil)
    private let wash = CAGradientLayer()
    private let ribbon = VoiceRibbon()
    private let line = UILabel()
    private let words = UILabel()
    private let button = UIButton(type: .custom)
    private let onEnd: () -> Void
    private var mode: Mode = .starting
    private static let violet = UIColor(red: 0x7C / 255, green: 0x5C / 255, blue: 0xFF / 255, alpha: 1)

    init(scene: UIWindowScene, onEnd: @escaping () -> Void) {
        self.onEnd = onEnd
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let vc = OverlayController()
        window.rootViewController = vc
        let root = vc.view!
        root.backgroundColor = .clear
        root.accessibilityIdentifier = "voice:overlay"
        vc.onTraits = { [weak self] in self?.applyPalette() }

        blur.effect = UIBlurEffect(style: .systemThickMaterial)
        blur.contentView.layer.addSublayer(wash)
        wash.type = .radial
        wash.startPoint = CGPoint(x: 0.5, y: 0.42)
        wash.endPoint = CGPoint(x: 1.25, y: 0.95)

        line.font = .systemFont(ofSize: 19, weight: .semibold)
        line.textAlignment = .center
        line.numberOfLines = 2
        line.textColor = .label
        line.accessibilityIdentifier = "voice:line"
        words.font = .systemFont(ofSize: 17, weight: .regular)
        words.textColor = .secondaryLabel
        words.textAlignment = .center
        words.numberOfLines = 3
        words.lineBreakMode = .byTruncatingHead
        button.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        button.layer.cornerRadius = 26
        button.layer.cornerCurve = .continuous
        button.layer.borderWidth = 0.5
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowRadius = 12
        button.layer.shadowOffset = CGSize(width: 0, height: 4)
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 34, bottom: 0, right: 34)
        button.accessibilityIdentifier = "voice:button"
        button.addAction(UIAction { [weak self] _ in self?.buttonTapped() }, for: .touchUpInside)

        for v in [blur, ribbon, line, words, button] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: root.topAnchor),
            blur.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ribbon.centerYAnchor.constraint(equalTo: root.centerYAnchor, constant: -70),
            ribbon.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            ribbon.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            ribbon.heightAnchor.constraint(equalToConstant: 140),
            line.topAnchor.constraint(equalTo: ribbon.bottomAnchor, constant: 28),
            line.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 28),
            line.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -28),
            words.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 14),
            words.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32),
            words.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32),
            button.bottomAnchor.constraint(equalTo: root.safeAreaLayoutGuide.bottomAnchor, constant: -28),
            button.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            button.heightAnchor.constraint(equalToConstant: 52),
        ])
        vc.onLayout = { [weak self] in
            guard let self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.wash.frame = root.bounds
            CATransaction.commit()
        }
        applyPalette()
    }

    private func applyPalette() {
        let dark = window.traitCollection.userInterfaceStyle == .dark
        wash.colors = [Self.violet.withAlphaComponent(dark ? 0.30 : 0.16).cgColor,
                       Self.violet.withAlphaComponent(0).cgColor]
        ribbon.colors = dark
            ? [UIColor(red: 0.80, green: 0.73, blue: 1, alpha: 1), UIColor(red: 0.58, green: 0.45, blue: 1, alpha: 1),
               UIColor(red: 0.40, green: 0.60, blue: 1, alpha: 1)]
            : [UIColor(red: 0.66, green: 0.55, blue: 1, alpha: 1), Self.violet,
               UIColor(red: 0.30, green: 0.50, blue: 1, alpha: 1)]
        styleButton()
    }

    private func styleButton() {
        let dark = window.traitCollection.userInterfaceStyle == .dark
        let primary: Bool = { if case .denied = mode { return true }; return false }()
        button.backgroundColor = primary ? Self.violet
            : (dark ? UIColor.white.withAlphaComponent(0.14) : UIColor.white.withAlphaComponent(0.85))
        button.setTitleColor(primary ? .white : .label, for: .normal)
        button.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.14)
                                         : UIColor.black.withAlphaComponent(0.06)).cgColor
        button.layer.shadowOpacity = primary ? 0.35 : (dark ? 0.3 : 0.08)
        button.layer.shadowColor = (primary ? Self.violet : UIColor.black).cgColor
    }

    func present() {
        window.isHidden = false
        words.text = nil
        applyPalette()
    }

    func dismiss() {
        window.isHidden = true
    }

    func show(_ mode: Mode) {
        self.mode = mode
        switch mode {
        case .starting:
            line.text = "Starting…"
            button.setTitle(nil, for: .normal)
        case .listening:
            line.text = "Listening is on · go back to keep typing"
            button.setTitle("Turn off", for: .normal)
        case .returning(let app):
            line.text = "Listening is on · back to \(app)"
            button.setTitle("Turn off", for: .normal)
        case .denied(let why), .failed(let why):
            line.text = why
            button.setTitle(nil, for: .normal)
            if case .denied = mode { button.setTitle("Open Settings", for: .normal) }
        }
        button.isHidden = button.title(for: .normal) == nil
        let live: Bool = {
            switch mode {
            case .listening, .returning: return true
            default: return false
            }
        }()
        ribbon.calm = !live
        ribbon.alpha = live ? 1 : 0.4
        if !live { ribbon.level = 0 }
        styleButton()
    }

    func setWords(_ text: String) {
        words.text = text
    }

    func setLevel(_ level: Float) {
        guard !window.isHidden else { return }
        switch mode {
        case .listening, .returning: ribbon.level = level
        default: break
        }
    }

    private func buttonTapped() {
        switch mode {
        case .denied:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        default:
            onEnd()
        }
    }
}

/// Tells the overlay when its size or appearance changed.
private final class OverlayController: UIViewController {
    var onLayout: (() -> Void)?
    var onTraits: (() -> Void)?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayout?()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        onTraits?()
    }
}
