import XCTest

/// iOS 27's key geometry, as its keyboard draws it at 402pt (2026-12-13
/// pixel audit): edges on whole pixels at 3x, each rounded on its own, and
/// shift / delete 45.5pt wide.
final class KeyMetricsModernTests: XCTestCase {
    override func setUp() { super.setUp(); KeyMetrics.modernGeometryOverride = true; KeyMetrics.pixelScale = 3 }
    override func tearDown() { KeyMetrics.modernGeometryOverride = nil; KeyMetrics.pixelScale = UIScreen.main.scale; super.tearDown() }

    func testSideKeysAreAppleWidth() {
        XCTAssertEqual(KeyMetrics.sideKeyWidth(keyWidth: 33.5), 45.5, accuracy: 0.0001)
    }

    func testEdgesSnapToPixelsEachOnItsOwn() {
        // q: 6.5pt (19.5px) to 40pt (120px) -> 20 to 120 px, 100 px wide.
        let q = KeyMetrics.snapped(CGRect(x: 6.5, y: 11, width: 33.5, height: 43), pad: false)
        XCTAssertEqual(q.minX * 3, 20, accuracy: 0.0001)
        XCTAssertEqual(q.width * 3, 100, accuracy: 0.0001)
        // w: 46pt (138px) to 79.5pt (238.5px) -> 138 to 239 px, 101 px wide.
        let w = KeyMetrics.snapped(CGRect(x: 46, y: 11, width: 33.5, height: 43), pad: false)
        XCTAssertEqual(w.minX * 3, 138, accuracy: 0.0001)
        XCTAssertEqual(w.width * 3, 101, accuracy: 0.0001)
        // Pads keep their frames.
        let pad = CGRect(x: 5.5, y: 3, width: 126, height: 48.25)
        XCTAssertEqual(KeyMetrics.snapped(pad, pad: true), pad)
    }

    func testAppleLetterTablesCoverEveryLetter() {
        for c in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ" {
            XCTAssertNotNil(KeyLetterFace.appleOriginX[c], String(c))
        }
        XCTAssertEqual(KeyLetterFace.appleBaseline, 84)
    }
}
