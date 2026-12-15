import XCTest

/// The Buy panel takes the keys' place plus 30pt (PaySurface.extraHeight). PaySurface pins
/// its button to the panel's foot and shrinks its cards down to 66 + 56 pt,
/// so everything fits while the keys stand at least 211 pt tall: 6 top,
/// 66 You pay, 6 gap, 56 You get, 8, 42 Buy, 8, and 19 for the route line.
/// (Arpit, 16 Dec: "the buy button is being cut".)
final class PayPanelFitTests: XCTestCase {
    func testEveryIPhoneHasRoomForTheBuyPanel() {
        let needs: CGFloat = 6 + 66 + 6 + 56 + 8 + 42 + 8 + 19
        for width in [375.0, 393.0, 402.0, 420.0, 440.0] as [CGFloat] {
            let keys = Glass.keysHeight(width: width) + 30 // PaySurface.extraHeight
            print("PANELFIT width=\(width) keys=\(keys) needs=\(needs)")
            XCTAssertGreaterThanOrEqual(keys, needs, "width \(width)")
        }
    }
}
