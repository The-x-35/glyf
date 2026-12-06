import XCTest

/// The keyboard's market card (MarketSurface): twin of MarketPanelTest on Android.
final class MarketMathTests: XCTestCase {

    func testChangeIsFirstPointToLast() {
        XCTAssertEqual(MarketMath.change([1, 0.5, 1.1])!, 10, accuracy: 1e-9)
        XCTAssertEqual(MarketMath.change([2, 1])!, -50, accuracy: 1e-9)
    }

    func testNoLineNoChange() {
        XCTAssertNil(MarketMath.change([]))
        XCTAssertNil(MarketMath.change([0, 1]))
    }

    func testPillReadsSignedPercent() {
        XCTAssertEqual(MarketMath.pct(4.2134), "+4.21%")
        XCTAssertEqual(MarketMath.pct(-0.8), "-0.80%")
        XCTAssertEqual(MarketMath.pct(12.34), "+12.3%")
        XCTAssertEqual(MarketMath.pct(0), "+0.00%")
    }

    func testCompactFigures() {
        XCTAssertEqual(MarketMath.compact(164_926_327), "165M")
        XCTAssertEqual(MarketMath.compact(651_559), "652K")
        XCTAssertEqual(MarketMath.compact(1_316_882), "1.3M")
        XCTAssertEqual(MarketMath.compact(3e10), "30B")
        XCTAssertEqual(MarketMath.compact(950), "950")
    }

    func testSeriesReadsNumbersAndNumericStrings() {
        XCTAssertEqual(MarketMath.series(["points": [0.0074, "0.0075", NSNull()]]), [0.0074, 0.0075])
        XCTAssertEqual(MarketMath.series(nil), [])
    }

    func testRangesAreTheServersFour() {
        XCTAssertEqual(MarketMath.ranges.map(\.id), ["1h", "1d", "7d", "30d"])
    }
}
