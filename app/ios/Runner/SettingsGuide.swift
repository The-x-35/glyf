import AVFoundation
import AVKit
import UIKit
import os.log

/// The steps to take in Settings, floating over Settings while they are
/// taken (Arpit, 18 Dec, from Amical's onboarding: "when they open the
/// settings app, it turns into a smaller screen ... which shows the steps").
/// iOS lets nothing of an app's own draw over another app except a
/// picture-in-picture video, so the steps are a short silent video, made
/// here on the phone, that plays in picture in picture: one step lights up
/// after another, in a loop. Coming back to Glyf closes it.
@MainActor
final class SettingsGuide: NSObject, AVPictureInPictureControllerDelegate {

    static let shared = SettingsGuide()

    nonisolated enum Kind: String {
        /// Turning the keyboard on with Full Access.
        case keyboard
        /// "Paste from Other Apps" → Allow, so iOS stops asking every paste.
        case paste
    }

    nonisolated struct Step: Equatable {
        let symbol: String
        /// The words, with the part to look for in **bold**.
        let text: String
    }

    nonisolated static func steps(_ kind: Kind) -> [Step] {
        switch kind {
        case .keyboard:
            return [
                Step(symbol: "keyboard", text: "Tap **Keyboards**"),
                Step(symbol: "switch.2", text: "Turn on **Glyf**"),
                Step(symbol: "lock.open", text: "Turn on **Allow Full Access**"),
                Step(symbol: "checkmark.square", text: "Tap **Allow** on the popup"),
                Step(symbol: "arrow.left", text: "**Go back** to Glyf"),
            ]
        case .paste:
            return [
                Step(symbol: "doc.on.clipboard", text: "Tap **Paste from Other Apps**"),
                Step(symbol: "checkmark.circle", text: "Choose **Allow**"),
                Step(symbol: "arrow.left", text: "**Go back** to Glyf"),
            ]
        }
    }

    private let log = Logger(subsystem: "so.glyf.app", category: "guide")
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var holder: UIView?
    private var pip: AVPictureInPictureController?
    private var possibleWatch: NSKeyValueObservation?
    private var activeWatch: NSObjectProtocol?
    private var awayWatch: NSObjectProtocol?
    private var opened = false
    /// Glyf went to the background (Settings came up) since the guide opened.
    private var wentAway = false

    /// Opens Glyf's page in Settings with the steps floating over it. Where
    /// picture in picture can't run, Settings still opens.
    func open(_ kind: Kind) {
        tearDown()
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let window = Self.keyWindow,
              let url = try? GuideVideo.file(for: kind) else {
            openSettings(); return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            log.error("GLYF_GUIDE audio session \(error.localizedDescription, privacy: .public)")
        }
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: item)
        self.player = player

        // The player has to be in a window to go into picture in picture;
        // a speck in the corner is enough.
        let holder = UIView(frame: CGRect(x: 0, y: window.bounds.height - 2, width: 2, height: 2))
        holder.isUserInteractionEnabled = false
        let layer = AVPlayerLayer(player: player)
        layer.frame = holder.bounds
        holder.layer.addSublayer(layer)
        window.addSubview(holder)
        self.holder = holder

        let pip = AVPictureInPictureController(playerLayer: layer)
        pip?.delegate = self
        pip?.canStartPictureInPictureAutomaticallyFromInline = true
        pip?.requiresLinearPlayback = true
        self.pip = pip
        player.play()

        opened = false
        // Starts the moment iOS says it can, then Settings opens under it.
        possibleWatch = pip?.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] p, _ in
            guard p.isPictureInPicturePossible else { return }
            Task { @MainActor in
                guard let self, !self.opened else { return }
                self.opened = true
                p.startPictureInPicture()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.openSettings() }
            }
        }
        // Never more than a second's wait: Settings opens either way.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, !self.opened else { return }
            self.opened = true
            self.openSettings()
        }
        // Back in Glyf: the steps have done their job.
        wentAway = false
        awayWatch = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.wentAway = true }
        }
        activeWatch = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.wentAway else { return }
                self.tearDown()
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    func tearDown() {
        possibleWatch?.invalidate()
        possibleWatch = nil
        for w in [activeWatch, awayWatch].compactMap({ $0 }) { NotificationCenter.default.removeObserver(w) }
        activeWatch = nil
        awayWatch = nil
        if pip?.isPictureInPictureActive == true { pip?.stopPictureInPicture() }
        pip = nil
        player?.pause()
        looper = nil
        player = nil
        holder?.removeFromSuperview()
        holder = nil
    }

    nonisolated func pictureInPictureController(_ c: AVPictureInPictureController,
                                                failedToStartPictureInPictureWithError error: Error) {
        Logger(subsystem: "so.glyf.app", category: "guide")
            .error("GLYF_GUIDE pip failed \(error.localizedDescription, privacy: .public)")
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}

/// The guide's video: a dark card, the steps down it, each one lighting up
/// in Glyf purple in turn, ticked once passed. Made once per kind and kept in
/// Caches (a new `version` makes it again).
enum GuideVideo {
    static let version = 1
    static let size = CGSize(width: 720, height: 720)
    static let fps: Int32 = 20
    /// Seconds each step stays lit.
    static let perStep: Double = 1.6

    static func file(for kind: SettingsGuide.Kind) throws -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("glyf-guide-\(kind.rawValue)-v\(version).mp4")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try render(SettingsGuide.steps(kind), to: url)
        return url
    }

    /// Writes the looping video of `steps` to `url` (H.264, silent).
    static func render(_ steps: [SettingsGuide.Step], to url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let total = Int((Double(steps.count) * perStep * Double(fps)).rounded())
        for i in 0..<total {
            while !input.isReadyForMoreMediaData { usleep(2_000) }
            let t = Double(i) / Double(fps)
            guard let pool = adaptor.pixelBufferPool else { break }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { continue }
            draw(steps, at: t, into: buffer)
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Which step is lit at `t` seconds, and how far into it (0…1).
    static func phase(at t: Double, steps: Int) -> (step: Int, progress: Double) {
        let loop = Double(steps) * perStep
        let local = t.truncatingRemainder(dividingBy: loop)
        let step = min(steps - 1, Int(local / perStep))
        return (step, (local - Double(step) * perStep) / perStep)
    }

    private static func draw(_ steps: [SettingsGuide.Step], at t: Double, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        drawFrame(steps, at: t)
    }

    static let purple = UIColor(red: 0.47, green: 0.36, blue: 0.98, alpha: 1)

    /// One frame, in UIKit's coordinates.
    static func drawFrame(_ steps: [SettingsGuide.Step], at t: Double) {
        let w = size.width, h = size.height
        UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1).setFill()
        UIRectFill(CGRect(origin: .zero, size: size))

        // The g mark and "Set up Glyf" at the top.
        let markR = CGRect(x: 56, y: 52, width: 56, height: 56)
        UIColor.white.setFill()
        UIBezierPath(roundedRect: markR, cornerRadius: 15).fill()
        let g = NSAttributedString(string: "g", attributes: [
            .font: UIFont.systemFont(ofSize: 40, weight: .bold), .foregroundColor: UIColor.black])
        let gs = g.size()
        g.draw(at: CGPoint(x: markR.midX - gs.width / 2, y: markR.midY - gs.height / 2 - 4))
        purple.setFill()
        UIBezierPath(ovalIn: CGRect(x: markR.maxX - 18, y: markR.minY + 7, width: 10, height: 10)).fill()
        NSAttributedString(string: "In Settings", attributes: [
            .font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor.white,
        ]).draw(at: CGPoint(x: markR.maxX + 22, y: markR.midY - 22))

        let (lit, progress) = phase(at: t, steps: steps.count)
        let top: CGFloat = 150, bottom: CGFloat = h - 50
        let rowH = min(112, (bottom - top) / CGFloat(steps.count))
        for (i, step) in steps.enumerated() {
            let y = top + CGFloat(i) * rowH
            let row = CGRect(x: 36, y: y + 6, width: w - 72, height: rowH - 12)
            let isLit = i == lit
            if isLit {
                // The lit row: a soft purple band that fills in over its time.
                purple.withAlphaComponent(0.22).setFill()
                UIBezierPath(roundedRect: row, cornerRadius: 26).fill()
                purple.withAlphaComponent(0.20).setFill()
                UIBezierPath(roundedRect: CGRect(x: row.minX, y: row.minY,
                                                 width: row.width * CGFloat(min(1, progress * 1.15)),
                                                 height: row.height), cornerRadius: 26).fill()
            }
            let done = i < lit
            let ink: UIColor = isLit ? .white : (done ? UIColor.white.withAlphaComponent(0.55) : UIColor.white.withAlphaComponent(0.42))
            let symbol = done ? "checkmark.circle.fill" : step.symbol
            let cfg = UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
            if let image = UIImage(systemName: symbol, withConfiguration: cfg)?
                .withTintColor(isLit || done ? (done ? purple.withAlphaComponent(0.8) : purple) : ink, renderingMode: .alwaysOriginal) {
                let s = image.size
                image.draw(in: CGRect(x: row.minX + 30 + (44 - s.width) / 2, y: row.midY - s.height / 2,
                                      width: s.width, height: s.height))
            }
            let text = styled(step.text, size: isLit ? 36 : 33, ink: ink)
            let ts = text.boundingRect(with: CGSize(width: row.width - 120, height: rowH),
                                       options: [.usesLineFragmentOrigin], context: nil)
            text.draw(with: CGRect(x: row.minX + 100, y: row.midY - ts.height / 2,
                                   width: row.width - 120, height: ts.height),
                      options: [.usesLineFragmentOrigin], context: nil)
        }
    }

    /// "Tap **Keyboards**" with the starred part bold.
    static func styled(_ text: String, size: CGFloat, ink: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, part) in text.components(separatedBy: "**").enumerated() {
            out.append(NSAttributedString(string: part, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: i % 2 == 1 ? .bold : .regular),
                .foregroundColor: ink,
            ]))
        }
        return out
    }
}
