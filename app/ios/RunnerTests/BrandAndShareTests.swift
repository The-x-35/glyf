import XCTest
import UIKit

/// Glyf purple, the @ and .com option and Share Glyf (Arpit, 2026-12-13/14).
final class BrandAndShareTests: XCTestCase {
    private func rgb(_ c: UIColor) -> [Int] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Int(($0 * 255).rounded()) }
    }

    /// Glyf purple everywhere, always: no brand colour setting (2026-12-14).
    func testAccentAndReturnAreAlwaysGlyfPurple() {
        XCTAssertEqual(rgb(Glass.accentPrimary), [0x7C, 0x5C, 0xFF])
        XCTAssertEqual(rgb(Glass.returnBlue), [0x7C, 0x5C, 0xFF])
        XCTAssertEqual(rgb(Glass.imBlue), [0x7C, 0x5C, 0xFF])
        XCTAssertNotEqual(rgb(Glass.returnBlue), [0, 122, 255])
    }

    func testContextKeysOffGivesTextRows() {
        for c in [KeyboardContext.email, .url, .webSearch, .twitter] {
            XCTAssertEqual(KeyboardLayout.rowContext(c, contextKeys: false), .text)
            XCTAssertEqual(KeyboardLayout.rowContext(c, contextKeys: true), c)
        }
        XCTAssertEqual(KeyboardLayout.rowContext(.numberPad, contextKeys: false), .numberPad)
        XCTAssertEqual(KeyboardLayout.rowContext(.numbers, contextKeys: false), .numbers)
        let plain = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: false,
                                        context: KeyboardLayout.rowContext(.email, contextKeys: false))
        let bottom = plain.last!.map(\.kind)
        XCTAssertFalse(bottom.contains(.char("@")))
        let withKeys = KeyboardLayout.rows(mode: .letters, numberRow: false, globe: false,
                                           context: KeyboardLayout.rowContext(.email, contextKeys: true))
        XCTAssertTrue(withKeys.last!.map(\.kind).contains(.char("@")))
    }

    func testShareOfferAfterTypingGlyf() {
        XCTAssertTrue(ShareGlyf.offer(before: "try glyf ", enabled: true))
        XCTAssertTrue(ShareGlyf.offer(before: "Glyf.", enabled: true))
        XCTAssertTrue(ShareGlyf.offer(before: "use GLYF!", enabled: true))
        XCTAssertFalse(ShareGlyf.offer(before: "try glyf", enabled: true))     // still typing
        XCTAssertFalse(ShareGlyf.offer(before: "glyfs ", enabled: true))
        XCTAssertFalse(ShareGlyf.offer(before: "my glyf is here ", enabled: true))
        XCTAssertFalse(ShareGlyf.offer(before: "try glyf ", enabled: false))
        XCTAssertFalse(ShareGlyf.offer(before: "glyf https://www.tryglyf.com glyf ", enabled: true))
        XCTAssertFalse(ShareGlyf.offer(before: "", enabled: true))
    }

    func testShareTextSpacing() {
        XCTAssertEqual(ShareGlyf.text(before: ""), ShareGlyf.message)
        XCTAssertEqual(ShareGlyf.text(before: "hey "), ShareGlyf.message)
        XCTAssertEqual(ShareGlyf.text(before: "use glyf"), " " + ShareGlyf.message)
        XCTAssertTrue(ShareGlyf.message.contains("https://www.tryglyf.com"))
    }

    func testOfferAddsTheLinkAfterTheWord() {
        XCTAssertEqual(ShareGlyf.chipText(before: "try glyf "), ShareGlyf.link)
        XCTAssertEqual(ShareGlyf.chipText(before: "try glyf."), " " + ShareGlyf.link)
    }

    func testShareIsFree() {
        XCTAssertTrue(Entitlements.allows(plan: "free", "share"))
    }
}
