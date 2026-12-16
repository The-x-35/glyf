import UIKit
import XCTest

/// Runs a long dictation through the real voice panel, light and dark, and
/// saves a frame every half second (GLYF_FRAMES_DIR), so the river, the
/// rising letters and the text scrolling up can be looked at before a build
/// goes to a phone (Arpit, 16 Dec: "open the simulator and test it yourself").
/// Without GLYF_FRAMES_DIR it still runs and checks the text stays clear of
/// the river.
final class VoicePanelFrames: XCTestCase {
    private let said = "Hey, are you free for dinner on Friday? I was thinking we could try the new italian place downtown, they have amazing pasta and the reviews are great. Let me know what time works for you, and I will book a table for four."

    func testLongDictationScrollsUpAndStaysClearOfTheRiver() throws {
        let dir = ProcessInfo.processInfo.environment["GLYF_FRAMES_DIR"]
        for dark in [false, true] {
            try run(dark: dark, dir: dir)
        }
    }

    private func run(dark: Bool, dir: String?) throws {
        Glass.isDark = dark
        defer { Glass.isDark = false }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 402, height: 262)
        window.backgroundColor = dark ? .black : .white
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.isHidden = false

        let panel = VoicePanel()
        panel.frame = window.bounds
        window.addSubview(panel)
        panel.style = .clean
        panel.applyPalette()
        panel.present(alongside: {})
        panel.show(.listening(""))

        let step = Double(ProcessInfo.processInfo.environment["GLYF_FRAME_STEP"] ?? "") ?? 0.5
        // The river starts low and stays there when the words come.
        let river = panel.subviews.flatMap(\.subviews).first { $0 is VoiceLetters } as? VoiceLetters
        panel.layoutIfNeeded()
        let firstBand = river?.band
        let words = said.split(separator: " ").map(String.init)
        var shown = ""
        var frame = 0
        let start = Date()
        var nextWord = start.addingTimeInterval(0.4)
        var nextShot = start
        var i = 0
        let end = start.addingTimeInterval(Double(words.count) * 0.28 + 4.5)
        // The words on screen, as drawn this frame (not where they are headed).
        let label = { panel.subviews.flatMap(\.subviews).first { $0.accessibilityIdentifier == nil && $0.clipsToBounds && $0.layer.mask != nil }?.subviews.first as? UILabel }
        var lastY: CGFloat?
        var biggestStep: CGFloat = 0
        var moves = 0
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(1.0 / 60))
            let now = Date()
            if let l = label() {
                let y = l.layer.presentation()?.frame.minY ?? l.frame.minY
                if let lastY, abs(y - lastY) > 0.01 { biggestStep = max(biggestStep, abs(y - lastY)); moves += 1 }
                lastY = y
            }
            if i < words.count, now >= nextWord {
                shown += (shown.isEmpty ? "" : " ") + words[i]
                i += 1
                // The recognizer revises words it already sent (a capital
                // here): those letters stay put, nothing flies up again.
                if i == 22 { shown = shown.replacingOccurrences(of: "italian", with: "Italian") }
                // A bigger rewrite right after a line scrolled, while letters
                // are still in the air: the last words come back different.
                if i == 31 { shown = words[0..<29].joined(separator: " ") + " Let me make" }
                panel.show(.listening(shown))
                nextWord = now.addingTimeInterval(i == 8 ? 1.2 : 0.28)  // a pause after the question
            }
            panel.setLevel(i < words.count ? Float.random(in: 0.35...0.95) : 0.05)
            if now >= nextShot, let dir {
                let img = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                    window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                let name = String(format: "%@-%03d.png", dark ? "dark" : "light", frame)
                try img.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
                frame += 1
                nextShot = now.addingTimeInterval(step)
            }
        }
        // A new line slides the text up over several frames; it never jumps
        // a whole line at once (Arpit, 16 Dec: "it restarts ... make it smooth").
        XCTAssertGreaterThan(moves, 0, "the text never scrolled")
        XCTAssertLessThan(biggestStep, 12, "the text jumped \(biggestStep)pt in one frame")
        print("voice-scroll: \(moves) moving frames, biggest step \(biggestStep)pt")
        // Every letter has landed: none is left hidden in the text.
        if let l = label(), let a = l.attributedText {
            var clear = 0
            a.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: a.length)) { v, r, _ in
                if let c = v as? UIColor, c.cgColor.alpha == 0 { clear += r.length; print("voice-hidden: \(r.location) \((a.string as NSString).substring(with: r))") }
            }
            XCTAssertEqual(clear, 0, "letters still hidden in the text after it settled")
            XCTAssertTrue(a.string.contains("Let me make"), a.string)
        }
        XCTAssertEqual(river?.band, firstBand, "the river moved once words came")
        XCTAssertGreaterThan(firstBand?.minY ?? 0, window.bounds.height * 0.6, "the river starts mid-panel")
        // The words never run into the river: the text box ends above it.
        let text = panel.subviews.flatMap(\.subviews).first { $0.accessibilityIdentifier == nil && $0.clipsToBounds && $0.layer.mask != nil }
        if let text, let river = panel.subviews.flatMap(\.subviews).first(where: { $0 is VoiceLetters }) as? VoiceLetters {
            XCTAssertLessThanOrEqual(text.frame.maxY, river.band.minY, "text runs into the river")
            // Three lines at most on screen; the rest scrolls up.
            XCTAssertLessThanOrEqual(text.frame.height, 3 * 30 + 0.5, "more than three lines show")
        }
        window.isHidden = true
    }
}
