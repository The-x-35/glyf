import Foundation
import CoreGraphics
import ImageIO

// Measures keyboard keys in a simulator screenshot: white key caps on the
// grey keyboard, each cap's box, its corner radius, and its ink (glyph) box.
struct Img { let w: Int; let h: Int; let px: [UInt8]
    func lum(_ x: Int, _ y: Int) -> Int { let i = (y * w + x) * 4; return (Int(px[i]) * 299 + Int(px[i+1]) * 587 + Int(px[i+2]) * 114) / 1000 }
    func rgb(_ x: Int, _ y: Int) -> String { let i = (y * w + x) * 4; return String(format: "#%02X%02X%02X", px[i], px[i+1], px[i+2]) }
}
func load(_ path: String) -> Img {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    let w = cg.width, h = cg.height
    var px = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    return Img(w: w, h: h, px: px)
}
let img = load(CommandLine.arguments[1])
let top = Int(CommandLine.arguments[2])!   // only look below this pixel row
// Optional third argument: the key fill as RRGGBB (dark mode); default white.
let fillArg: (Int, Int, Int)? = CommandLine.arguments.count > 3 ? {
    let v = Int(CommandLine.arguments[3], radix: 16)!; return (v >> 16 & 255, v >> 8 & 255, v & 255) }() : nil
func isFill(_ x: Int, _ y: Int) -> Bool {
    guard let f = fillArg else { return img.lum(x, y) >= 248 }
    let i = (y * img.w + x) * 4
    return abs(Int(img.px[i]) - f.0) <= 1 && abs(Int(img.px[i+1]) - f.1) <= 1 && abs(Int(img.px[i+2]) - f.2) <= 1
}
let fillLum = fillArg.map { ($0.0 * 299 + $0.1 * 587 + $0.2 * 114) / 1000 } ?? 255
func isInk(_ x: Int, _ y: Int) -> Bool { abs(img.lum(x, y) - fillLum) > 100 }
// Keyboard ground: the colour at the left edge midway between rows.
var seen = [Bool](repeating: false, count: img.w * img.h)
struct Key { var x0: Int; var y0: Int; var x1: Int; var y1: Int; var ink: (Int, Int, Int, Int)?; var radius: Int; var fill: String }
var keys: [Key] = []
for y in top..<img.h { for x in 0..<img.w {
    let i = y * img.w + x
    if seen[i] || !isFill(x, y) { continue }
    // flood fill white
    var stack = [(x, y)]; seen[i] = true
    var x0 = x, x1 = x, y0 = y, y1 = y, n = 0
    while let (cx, cy) = stack.popLast() {
        n += 1
        x0 = min(x0, cx); x1 = max(x1, cx); y0 = min(y0, cy); y1 = max(y1, cy)
        for (dx, dy) in [(1,0),(-1,0),(0,1),(0,-1)] {
            let nx = cx + dx, ny = cy + dy
            guard nx >= 0, ny >= top, nx < img.w, ny < img.h else { continue }
            let j = ny * img.w + nx
            if !seen[j] && isFill(nx, ny) { seen[j] = true; stack.append((nx, ny)) }
        }
    }
    let bw = x1 - x0 + 1, bh = y1 - y0 + 1
    guard bh > 90, bh < 160, bw > 80, n > bw * bh / 2 else { continue }
    // radius: on the top row of the box, how far in the first white pixel is
    var r = 0; while r < bw / 2 && !isFill(x0 + r, y0) { r += 1 }
    // ink: dark pixels inside the box
    var ix0 = Int.max, iy0 = Int.max, ix1 = -1, iy1 = -1
    for yy in (y0+4)...(y1-4) { for xx in (x0+4)...(x1-4) where isInk(xx, yy) {
        ix0 = min(ix0, xx); ix1 = max(ix1, xx); iy0 = min(iy0, yy); iy1 = max(iy1, yy) } }
    keys.append(Key(x0: x0, y0: y0, x1: x1, y1: y1, ink: ix1 < 0 ? nil : (ix0, iy0, ix1, iy1), radius: r,
                    fill: img.rgb((x0+x1)/2, y0 + 6)))
}}
keys.sort { abs($0.y0 - $1.y0) > 20 ? $0.y0 < $1.y0 : $0.x0 < $1.x0 }
let ground = img.rgb(3, keys.first.map { $0.y0 + 40 } ?? top)
print("ground \(ground) keys \(keys.count)")
for k in keys {
    let ink = k.ink.map { "ink x\($0.0)-\($0.2) y\($0.1)-\($0.3) (\($0.2-$0.0+1)x\($0.3-$0.1+1)) cx\(($0.0+$0.2)/2) cy\(($0.1+$0.3)/2)" } ?? "ink -"
    print("key x\(k.x0) y\(k.y0) w\(k.x1-k.x0+1) h\(k.y1-k.y0+1) r\(k.radius) fill \(k.fill) \(ink)")
}
// Corner profile of the first letter key: how far in the key's white starts
// on each pixel row from its top, fitted to a circle.
if let k = keys.first(where: { $0.y1 - $0.y0 > 110 && $0.x1 - $0.x0 < 110 }) {
    // the key's true top: first row where the middle is not ground
    var insets: [Double] = []
    for dy in 0..<40 {
        var x = k.x0
        while x < k.x0 + 60 && !isFill(x, k.y0 + dy) { x += 1 }
        insets.append(Double(x - k.x0))
    }
    var best = (r: 0.0, err: Double.infinity)
    for r10 in 150...400 {
        let r = Double(r10) / 10
        var err = 0.0
        for (dy, ins) in insets.enumerated() where Double(dy) < r {
            let y = r - (Double(dy) + 0.5)
            let model = r - (r * r - y * y).squareRoot()
            err += (model - ins) * (model - ins)
        }
        if err < best.err { best = (r, err) }
    }
    print(String(format: "corner radius %.1f px = %.2f pt (profile %@)", best.r, best.r / 3, insets.prefix(12).map { String(Int($0)) }.joined(separator: ",")))
}
