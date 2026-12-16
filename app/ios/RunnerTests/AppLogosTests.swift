import XCTest
@testable import Runner

/// Search's app marks (16 Dec: "why don't you have the logos of YouTube,
/// Google Search, Google Maps correctly"): each draws at its size, in its
/// own colours.
final class AppLogosTests: XCTestCase {

    private func colour(_ image: UIImage, atX x: CGFloat, y: CGFloat) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        let scale = image.scale
        guard let cg = image.cgImage,
              let data = cg.dataProvider?.data, let p = CFDataGetBytePtr(data) else { return (0, 0, 0, 0) }
        let px = Int(x * scale), py = Int(y * scale)
        let i = py * cg.bytesPerRow + px * (cg.bitsPerPixel / 8)
        let a = CGFloat(p[i + 3]) / 255
        let first = CGFloat(p[i]) / 255, third = CGFloat(p[i + 2]) / 255
        // RGBA or BGRA, as the renderer chose.
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        return (bgra ? third : first, CGFloat(p[i + 1]) / 255, bgra ? first : third, a)
    }

    func testEveryLogoDrawsAtItsSize() {
        for logo in AppLogo.allCases {
            let image = logo.image(size: 24)
            XCTAssertNotNil(image, "\(logo)")
            XCTAssertEqual(image?.size, CGSize(width: 24, height: 24), "\(logo)")
        }
    }

    func testYouTubeIsRedWithAWhitePlay() throws {
        let image = try XCTUnwrap(AppLogos.youtube(size: 48))
        let edge = colour(image, atX: 6, y: 24)
        XCTAssertGreaterThan(edge.r, 0.9); XCTAssertLessThan(edge.g, 0.2)
        let play = colour(image, atX: 23, y: 24)
        XCTAssertGreaterThan(play.g, 0.9)
    }

    func testGoogleGHasItsFourColours() throws {
        let image = try XCTUnwrap(AppLogos.google(size: 48))
        let blue = colour(image, atX: 44, y: 24)    // the bar
        XCTAssertGreaterThan(blue.b, 0.8); XCTAssertLessThan(blue.r, 0.4)
        let red = colour(image, atX: 24, y: 3)      // the top
        XCTAssertGreaterThan(red.r, 0.8); XCTAssertLessThan(red.b, 0.4)
        let yellow = colour(image, atX: 3, y: 24)   // the left
        XCTAssertGreaterThan(yellow.r, 0.8); XCTAssertGreaterThan(yellow.g, 0.6)
        let green = colour(image, atX: 24, y: 45)   // the foot
        XCTAssertGreaterThan(green.g, 0.5); XCTAssertLessThan(green.r, 0.4)
        XCTAssertEqual(colour(image, atX: 16, y: 24).a, 0, accuracy: 0.05, "the G is hollow")
    }

    func testMapsPinHasAWhiteDotAndAPoint() throws {
        let image = try XCTUnwrap(AppLogos.maps(size: 48))
        let dot = colour(image, atX: 24, y: 17)
        XCTAssertGreaterThan(dot.r, 0.9); XCTAssertGreaterThan(dot.g, 0.9); XCTAssertGreaterThan(dot.b, 0.9)
        XCTAssertGreaterThan(colour(image, atX: 24, y: 43).a, 0.5, "the point")
        XCTAssertEqual(colour(image, atX: 3, y: 44).a, 0, accuracy: 0.05, "clear beside the point")
    }
}
