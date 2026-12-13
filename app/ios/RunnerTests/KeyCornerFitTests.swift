import XCTest
import UIKit
import ImageIO

/// Probe (skipped unless GLYF_FIT_SHOT is set): fits the key face's corner
/// to Apple's keyboard pixel for pixel: radius and curve, drawn the way
/// KeyFaces draws a face (a rounded rect on the keyboard's ground at 3x).
final class KeyCornerFitTests: XCTestCase {
    func testFitCorner() throws {
        let env = ProcessInfo.processInfo.environment
        guard let shotPath = env["GLYF_FIT_SHOT"] else { throw XCTSkip("probe") }
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: shotPath) as CFURL, nil))
        let cg = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        var shot = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let sctx = CGContext(data: &shot, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        sctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        // q key on Apple's board: x 20, y 1794, 100 x 129 px (keyaudit); a 3px margin around.
        let kx = Int(env["GLYF_FIT_KX"] ?? "20")!, ky = Int(env["GLYF_FIT_KY"] ?? "1794")!
        let kw = Int(env["GLYF_FIT_KW"] ?? "100")!, kh = Int(env["GLYF_FIT_KH"] ?? "129")!
        let m = 3, W = kw + 2 * m, H = kh + 2 * m
        func at(_ x: Int, _ y: Int) -> (Int, Int, Int) { let i = (y * cg.width + x) * 4; return (Int(shot[i]), Int(shot[i+1]), Int(shot[i+2])) }
        let ground = at(kx - 3, ky + kh / 2)
        // Only the corner regions matter (letters are elsewhere): 34 px squares.
        func cornerPixels(_ x: Int, _ y: Int) -> Bool { (x < m + 26 || x >= W - m - 26) && (y < m + 26 || y >= H - m - 26) }
        var results: [(String, Int, Int, Int)] = []
        for continuous in [true, false] {
            for r1000 in stride(from: 7600, through: 8200, by: 10) {
                let r = CGFloat(r1000) / 1000
                let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 3; fmt.opaque = true; fmt.preferredRange = .standard
                let img = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(W) / 3, height: CGFloat(H) / 3), format: fmt).image { c in
                    UIColor(red: CGFloat(ground.0) / 255, green: CGFloat(ground.1) / 255, blue: CGFloat(ground.2) / 255, alpha: 1).setFill()
                    c.fill(CGRect(x: 0, y: 0, width: CGFloat(W) / 3, height: CGFloat(H) / 3))
                    UIColor.white.setFill()
                    let rect = CGRect(x: CGFloat(m) / 3, y: CGFloat(m) / 3, width: CGFloat(kw) / 3, height: CGFloat(kh) / 3)
                    if continuous { UIBezierPath(roundedRect: rect, cornerRadius: r).fill() }
                    else { let p = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil); c.cgContext.addPath(p); c.cgContext.fillPath() }
                }
                guard let icg = img.cgImage, let data = icg.dataProvider?.data, let p = CFDataGetBytePtr(data) else { continue }
                let bpr = icg.bytesPerRow, bpp = icg.bitsPerPixel / 8
                var e = 0, n = 0, mx = 0
                for y in 0..<H { for x in 0..<W where cornerPixels(x, y) {
                    let a = at(kx - m + x, ky - m + y)
                    let i = y * bpr + x * bpp
                    let d = max(abs(a.0 - Int(p[i])), abs(a.1 - Int(p[i+1])), abs(a.2 - Int(p[i+2])))
                    if d > 1 { e += d; n += 1 }; mx = max(mx, d)
                }}
                results.append((String(format: "%@ r %.3f", continuous ? "continuous" : "circular", r), e, n, mx))
            }
        }
        for r in results.sorted(by: { $0.1 < $1.1 }).prefix(6) { print("CORNER \(r.0): err \(r.1) differing px \(r.2) max \(r.3)") }
    }
}
