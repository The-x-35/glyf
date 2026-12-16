import XCTest

/// The 123 and #+= pages as iOS 27 draws them (2026-12-13): the region's
/// currency key and Apple's exact face and pixel for every symbol.
final class KeySymbolsTests: XCTestCase {
    private var saved: String?
    override func setUp() { super.setUp(); saved = KeyboardLayout.region }
    override func tearDown() { KeyboardLayout.region = saved; super.tearDown() }

    private func chars(_ mode: KeyboardMode) -> [String] {
        KeyboardLayout.rows(mode: mode, numberRow: false, globe: false).flatMap { $0 }.compactMap {
            if case .char(let c) = $0.kind { return KeyLegend.shownAs[c] ?? c }
            return nil
        }
    }

    func testCurrencyFollowsTheRegionLikeApple() {
        KeyboardLayout.region = "IN"
        XCTAssertEqual(KeyboardLayout.localCurrency, "₹")
        XCTAssertEqual(KeyboardLayout.otherCurrencies, ["$", "£", "€"])   // Apple's India #+= page
        XCTAssertTrue(chars(.symbols1).contains("₹"))
        XCTAssertFalse(chars(.symbols1).contains("$"))
        KeyboardLayout.region = "US"
        XCTAssertEqual(KeyboardLayout.localCurrency, "$")
        XCTAssertEqual(KeyboardLayout.otherCurrencies, ["€", "£", "¥"])
        KeyboardLayout.region = "DE"
        XCTAssertEqual(KeyboardLayout.localCurrency, "€")
        XCTAssertEqual(KeyboardLayout.otherCurrencies, ["$", "£", "¥"])
        KeyboardLayout.region = "GB"
        XCTAssertEqual(KeyboardLayout.otherCurrencies, ["$", "€", "¥"])
    }

    func testCurrencyKeyHoldsTheOthers() {
        KeyboardLayout.region = "IN"
        let key = KeyboardLayout.rows(mode: .symbols1, numberRow: false, globe: false)[1][6]
        XCTAssertEqual(key.kind, .char("₹"))
        XCTAssertTrue(key.accents.contains("$"))
        XCTAssertFalse(key.accents.contains("₹"))
    }

    func testEverySymbolOnApplesPagesHasItsExactSpot() {
        for region in ["IN", "US"] {
            KeyboardLayout.region = region
            for mode in [KeyboardMode.symbols1, .symbols2] {
                for c in chars(mode) where !(region == "US" && c == "¥") {
                    XCTAssertNotNil(KeyLetterFace.appleSymbols[c], "\(region) \(c)")
                }
            }
        }
        XCTAssertEqual(KeyLetterFace.appleSymbols["."]?.wide, true)
        XCTAssertEqual(KeyLetterFace.appleSymbols["1"]?.baseline, 84)
        XCTAssertEqual(KeyLetterFace.appleSymbols[":"]?.face, .lower27)
        XCTAssertEqual(KeyLetterFace.appleSymbols["("]?.face, .upperCase)
    }
}

/// The press balloon (2026-12-13): letters and symbols, never a bound key.
final class KeyBalloonTests: XCTestCase {
    func testBoundKeysShowNoBalloon() {
        let c = KeySpec(kind: .char("c"))
        XCTAssertTrue(KeyLegend.showsBalloon(spec: c, isBound: false))
        XCTAssertFalse(KeyLegend.showsBalloon(spec: c, isBound: true))
        XCTAssertFalse(KeyLegend.showsBalloon(spec: KeySpec(kind: .char(".com")), isBound: false))
        XCTAssertFalse(KeyLegend.showsBalloon(spec: KeySpec(kind: .char("5"), pad: true), isBound: false))
        XCTAssertFalse(KeyLegend.showsBalloon(spec: KeySpec(kind: .space), isBound: false))
    }

    /// The press bubble's letter is the key's own ink, never the brand
    /// colour (Arpit, 2026-12-14: "the overlay should not be in brand colour").
    func testBubbleInkIsTheKeysInk() {
        for dark in [false, true] {
            Glass.isDark = dark
            XCTAssertEqual(Glass.popupInk, Glass.keyInk)
            XCTAssertNotEqual(Glass.popupInk, Glass.accentPrimary)
        }
        Glass.isDark = false
    }

    /// iOS 27 dark keys draw their face as their own rounded fill, never
    /// the pixel overlay, so every key shows from the start (Arpit,
    /// 2026-12-14, iPhone 16 Pro on iOS 27); light keeps Apple's corners.
    func testDarkKeysDrawTheirOwnFace() {
        Glass.isDark = true
        XCTAssertEqual(Glass.plainFaceRadius(board: nil), Glass.radiusKey)
        XCTAssertEqual(Glass.plainFaceRadius(board: 9), 9)
        Glass.isDark = false
        XCTAssertNil(Glass.plainFaceRadius(board: nil))
        XCTAssertEqual(Glass.plainFaceRadius(board: 9), 9)
    }
}

/// A touch iOS stops reporting lets its key go (2026-12-14, "my taped keys
/// staying").
final class TouchBookTests: XCTestCase {
    func testLostTouchesAreTheTrackedOnesNoLongerAlive() {
        XCTAssertEqual(Set(TouchBook.lost(tracked: [1, 2, 3], alive: [2])), [1, 3])
        XCTAssertEqual(TouchBook.lost(tracked: [1, 2], alive: [1, 2, 9]), [])
        XCTAssertEqual(TouchBook.lost(tracked: [Int](), alive: [1]), [])
    }
}

/// Each iPhone width's own board (2026-12-13): Pro and Pro Max measured.
final class AppleBoardTests: XCTestCase {
    override func setUp() { super.setUp(); KeyMetrics.modernGeometryOverride = true }
    override func tearDown() { KeyMetrics.modernGeometryOverride = nil; super.tearDown() }

    func testBoardsPickedByKeyWidth() {
        XCTAssertEqual(KeyLetterFace.board(keyWidth: KeyMetrics.keyWidth(width: 402))?.screenWidth, 402)
        XCTAssertEqual(KeyLetterFace.board(keyWidth: KeyMetrics.keyWidth(width: 440))?.screenWidth, 440)
        XCTAssertNil(KeyLetterFace.board(keyWidth: KeyMetrics.keyWidth(width: 375)))
    }

    func testPlacementsPerWidth() {
        XCTAssertEqual(KeyLetterFace.placement("q", keyWidth: 33.33).map { [$0.x, $0.baseline] }, [30, 84])
        XCTAssertEqual(KeyLetterFace.placement("q", keyWidth: 37.33).map { [$0.x, $0.baseline] }, [35, 87])
        XCTAssertEqual(KeyLetterFace.placement("M", keyWidth: 37.0).map { [$0.x, $0.baseline] }, [28, 87])
        XCTAssertEqual(KeyLetterFace.placement(":", keyWidth: 37.33).map { [$0.x, $0.baseline] }, [46, 90])
        XCTAssertEqual(KeyLetterFace.placement(".", keyWidth: 164.0 / 3).map { [$0.x, $0.baseline] }, [72, 96])
        XCTAssertEqual(KeyLetterFace.placement(".", keyWidth: 148.0 / 3).map { [$0.x, $0.baseline] }, [66, 93])
        XCTAssertNil(KeyLetterFace.placement("q", keyWidth: 30))
        // Every letter and symbol on every board.
        // Boards drawn from Apple's own glyph pixels (the Duo) carry none.
        for b in KeyLetterFace.boards where !b.letterX.isEmpty {
            XCTAssertEqual(b.letterX.count, 52, "\(b.screenWidth)")
            for c in KeyLetterFace.appleSymbols.keys where !(b.symbolX[c] != nil) {
                XCTFail("\(b.screenWidth) has no \(c)")
            }
        }
    }

    func testProMaxGeometry() {
        XCTAssertEqual(KeyMetrics.rowLift(width: 440), 7)
        XCTAssertEqual(KeyMetrics.rowLift(width: 402), 0)
        XCTAssertEqual(KeyMetrics.keysHeight(width: 440), 56 * 4 + 7)
        XCTAssertEqual(KeyMetrics.sideKeyWidth(keyWidth: 37.3), 150.5 / 3, accuracy: 0.001)
        // The rows still end on Apple's: 7pt above the view's bottom.
        let rows = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: false)
        let f = KeyboardLayout.frames(rows: rows, size: CGSize(width: 440, height: KeyMetrics.keysHeight(width: 440)),
                                      context: .text).frames
        XCTAssertEqual(f.last!.maxY, KeyMetrics.keysHeight(width: 440) - 7, accuracy: 0.34)
        XCTAssertEqual(f.last!.height, 45, accuracy: 0.34)
    }
}

/// Half-pixel edges survive summed fractions (iPhone Air 123 page, 2026-12-13).
final class KeySnapTests: XCTestCase {
    override func setUp() { super.setUp(); KeyMetrics.modernGeometryOverride = true; KeyMetrics.pixelScale = 3 }
    override func tearDown() { KeyMetrics.modernGeometryOverride = nil; KeyMetrics.pixelScale = UIScreen.main.scale; super.tearDown() }

    func testDeleteOnTheAirsSymbolPageEndsOnApplesPixel() {
        let rows = KeyboardLayout.rows(mode: .symbols1, numberRow: false, globe: false)
        let f = KeyboardLayout.frames(rows: rows, size: CGSize(width: 420, height: KeyMetrics.keysHeight(width: 420)),
                                      context: .text).frames
        let delete = f[rows[0].count + rows[1].count + rows[2].count - 1]
        XCTAssertEqual(delete.maxX * 3, 1241, accuracy: 0.001)
        XCTAssertEqual(delete.width * 3, 144, accuracy: 0.001)
    }
}

/// The iPhone Duo (2026-12-13): keys edge to edge upright, and Apple's
/// bottom row with a mic where the system draws no bar under the keys.
final class DuoBoardTests: XCTestCase {
    override func setUp() { super.setUp(); KeyMetrics.modernGeometryOverride = true }
    override func tearDown() { KeyMetrics.modernGeometryOverride = nil; super.tearDown() }

    func testSideInsetsOnlyOnItsSide() {
        let safe = UIEdgeInsets(top: 0, left: 7, bottom: 0, right: 7)
        XCTAssertEqual(KeyMetrics.sideInsets(safeArea: safe, sideways: false).left, 0)
        XCTAssertEqual(KeyMetrics.sideInsets(safeArea: safe, sideways: true).right, 7)
    }

    func testGlobeRowIsApplesWithAMic() {
        let row = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: true).last!
        XCTAssertEqual(row.map(\.kind), [.mode("123"), .globe, .emoji, .space, .mic, .ret])
        XCTAssertEqual(row.map(\.units), [1, 1, 1, -1, 1, 1.5])
        // No globe (the system's bar has it): the usual row, no mic.
        let plain = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: false).last!
        XCTAssertFalse(plain.map(\.kind).contains(.mic))
    }
}

final class ScreenBleedTests: XCTestCase {
    func testDuoWindowBleedsToTheScreen() {
        XCTAssertEqual(KeyMetrics.screenBleed(screenWidth: 466, windowWidth: 452), 7)
        XCTAssertEqual(KeyMetrics.screenBleed(screenWidth: 402, windowWidth: 402), 0)
        XCTAssertEqual(KeyMetrics.screenBleed(screenWidth: 1024, windowWidth: 320), 0)   // floating, iPad-like
    }
}

/// The iPhone Duo opened (2026-12-13): Apple's own board in its 800.67pt
/// keyboard window: 69.11pt keys on a 79.11 pitch, rows 51.78 apart and
/// 38.78 tall on the bottom edge less 3.89, and its globe row's widths.
final class DuoInnerBoardTests: XCTestCase {
    override func setUp() { super.setUp(); KeyMetrics.modernGeometryOverride = true; KeyMetrics.pixelScale = 3 }
    override func tearDown() { KeyMetrics.modernGeometryOverride = nil; KeyMetrics.pixelScale = UIScreen.main.scale; super.tearDown() }

    func testInnerScreenBoardIsApples() {
        let rows = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: true)
        let size = CGSize(width: 800.67, height: 260)   // iOS hands the view more than it asks
        let f = KeyboardLayout.frames(rows: rows, size: size, context: .text).frames
        XCTAssertEqual(f[0].width, 69.11, accuracy: 0.34)
        XCTAssertEqual(f[1].minX - f[0].minX, 79.11, accuracy: 0.34)
        XCTAssertEqual(f[10].minY - f[0].minY, 51.78, accuracy: 0.34)
        XCTAssertEqual(f[0].height, 38.78, accuracy: 0.34)
        XCTAssertEqual(f.last!.maxY, 260 - 3.89, accuracy: 0.34)
        let bottom = Array(f.suffix(6)).map(\.width)
        for (w, want) in zip(bottom, [64, 64, 63.67, 374.67, 63.67, 101] as [CGFloat]) {
            XCTAssertEqual(w, want, accuracy: 0.67)
        }
        // Centred: the same margin either side.
        XCTAssertEqual(f[0].minX, 800.67 - f[9].maxX, accuracy: 0.34)
    }
}

/// Tapping the chat's text box while Search is open leaves Search; the caret
/// move a pasted result causes does not (16 Dec 2026).
final class HostTapTests: XCTestCase {
    func testATapInTheFieldLeavesSearch() {
        XCTAssertTrue(HostTap.leavesSearch(sinceOwnWrite: 3))
    }

    func testTheKeyboardsOwnPasteDoesNot() {
        XCTAssertFalse(HostTap.leavesSearch(sinceOwnWrite: 0.05))
        XCTAssertFalse(HostTap.leavesSearch(sinceOwnWrite: HostTap.ownWriteWindow))
    }
}
