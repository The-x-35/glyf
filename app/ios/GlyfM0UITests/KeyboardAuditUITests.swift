import XCTest

/// Pixel-audit capture (skipped unless GLYF_AUDIT_DIR is set): opens a
/// Messages conversation and screenshots Apple's English (US) keyboard and
/// Glyf's in every state (capitals, lowercase, caps lock, 123, #+=), 
/// into GLYF_AUDIT_DIR/<GLYF_AUDIT_LOOK>/{apple,glyf}-{state}.png for
/// tools/keyboard-audit. Keys are found by Apple's labels and Glyf's
/// identifiers, and the page keys by geometry (the 123 key sits under
/// shift, #+= where shift was), so it runs on any iPhone size unattended.
final class KeyboardAuditUITests: XCTestCase {
    private let messages = XCUIApplication(bundleIdentifier: "com.apple.MobileSMS")

    private func find(_ ids: [String]) -> XCUIElement? {
        for id in ids {
            for q in [messages.keys[id], messages.buttons[id], messages.otherElements[id]] {
                let e = q.firstMatch
                if e.exists { return e }
            }
            let e = messages.descendants(matching: .any).matching(identifier: id).firstMatch
            if e.exists { return e }
        }
        return nil
    }

    private func tap(at p: CGPoint) {
        messages.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)).tap()
    }

    private func doubleTap(at p: CGPoint) {
        messages.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: p.x, dy: p.y)).doubleTap()
    }

    /// The state in light and dark, into dir/light and dir/dark. XCUIDevice
    /// can't switch the simulator's appearance and xcodebuild resets it, so
    /// the test asks the Mac: it writes dir/.want-<look>, the capture script
    /// runs `simctl ui appearance` and answers with dir/.done-<look>.
    private func shot(_ dir: String, _ name: String) {
        let fm = FileManager.default
        for look in ["light", "dark"] {
            try? fm.removeItem(atPath: "\(dir)/.done-\(look)")
            fm.createFile(atPath: "\(dir)/.want-\(look)", contents: Data())
            for _ in 0..<60 where !fm.fileExists(atPath: "\(dir)/.done-\(look)") { usleep(250_000) }
            try? fm.removeItem(atPath: "\(dir)/.done-\(look)")
            sleep(1)
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try? fm.createDirectory(atPath: "\(dir)/\(look)", withIntermediateDirectories: true)
            fm.createFile(atPath: "\(dir)/\(look)/\(name).png", contents: png)
        }
    }

    private var glyfUp: Bool { find(["toolbar:glyf", "key:shift"]) != nil }
    private var appleUp: Bool { !glyfUp && find(["shift"]) != nil }

    /// Taps the globe until `want` holds (Apple's board, then Emoji, then Glyf).
    private func switchKeyboard(until want: () -> Bool) -> Bool {
        for _ in 0..<8 {
            if want() { return true }
            guard let globe = find(["Next keyboard", "globe", "key:globe"]) else { break }
            globe.tap()
            sleep(1)
        }
        return want()
    }

    /// Every state of the board that is up, named `prefix-state`. Keys with
    /// an identifier (Glyf's "key:…") are tapped as elements; Apple's page
    /// keys, which have none, by where they sit (123 under shift, #+= where
    /// shift was).
    private func captureStates(_ dir: String, _ prefix: String, shiftIDs: [String], qIDs: [String], aIDs: [String],
                               pageIDs: (numbers: String, symbols: String, letters: String)? = nil) throws {
        let shift = try XCTUnwrap(find(shiftIDs), "\(prefix): no shift key")
        let q = try XCTUnwrap(find(qIDs), "\(prefix): no q key")
        let a = try XCTUnwrap(find(aIDs), "\(prefix): no a key")
        let shiftAt = CGPoint(x: shift.frame.midX, y: shift.frame.midY)
        let pitch = a.frame.midY - q.frame.midY
        let modeAt = CGPoint(x: shift.frame.minX + 18, y: shiftAt.y + pitch)
        func press(_ id: String?, at p: CGPoint, double: Bool = false) {
            if let id, let e = find([id]) {
                if double { e.doubleTap() } else { e.tap() }
            } else if double { doubleTap(at: p) } else { tap(at: p) }
            sleep(1)
        }
        let shiftID = shiftIDs.first { $0.hasPrefix("key:") }
        shot(dir, "\(prefix)-upper")                       // an empty field starts in capitals
        press(shiftID, at: shiftAt)
        shot(dir, "\(prefix)-lower")
        press(shiftID, at: shiftAt, double: true)
        shot(dir, "\(prefix)-caps")
        press(shiftID, at: shiftAt)                         // caps lock off
        press(pageIDs?.numbers, at: modeAt)
        shot(dir, "\(prefix)-123")
        press(pageIDs?.symbols, at: shiftAt)                // #+= sits where shift was
        shot(dir, "\(prefix)-sym")
        press(pageIDs?.letters, at: modeAt)                 // ABC
    }

    func testCaptureBoards() throws {
        guard let dir = ProcessInfo.processInfo.environment["GLYF_AUDIT_DIR"] else { throw XCTSkip("probe") }
        messages.launch()
        sleep(3)
        // The first conversation, then its message field.
        let cell = messages.cells.firstMatch
        if cell.waitForExistence(timeout: 5) { cell.tap(); sleep(2) }
        let candidates = [messages.textViews["messageBodyField"], messages.textViews.firstMatch,
                          messages.textFields.firstMatch]
        if let field = candidates.first(where: { $0.waitForExistence(timeout: 2) }) {
            field.tap()
        } else {
            // Messages' field sits at the bottom of a conversation.
            try? messages.debugDescription.write(toFile: "\(dir)/hierarchy.txt", atomically: true, encoding: .utf8)
            messages.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.955)).tap()
        }
        sleep(2)
        let only = ProcessInfo.processInfo.environment["GLYF_AUDIT_ONLY"]
        if only != "glyf" {
            XCTAssertTrue(switchKeyboard { appleUp }, "Apple's keyboard never came up")
            try captureStates(dir, "apple", shiftIDs: ["shift"], qIDs: ["Q", "q"], aIDs: ["A", "a"])
        }
        if only != "apple" {
            XCTAssertTrue(switchKeyboard { glyfUp }, "Glyf never came up")
            sleep(1)
            try captureStates(dir, "glyf", shiftIDs: ["key:shift"], qIDs: ["key:q"], aIDs: ["key:a"],
                              pageIDs: ("key:mode:123", "key:mode:#+=", "key:mode:ABC"))
        }
    }
}
