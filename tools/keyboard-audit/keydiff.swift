import Foundation
import CoreGraphics
import ImageIO
// keydiff apple.png apple-boxes.txt glyf.png glyf-boxes.txt [inset]
// Per key: pixels that differ at all (RGB), comparing each key's box aligned
// at its top-left, with an inset to leave the neighbours out.
struct Img { let w: Int; let h: Int; let p: [UInt8] }
func load(_ path: String) -> Img {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
    let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return Img(w: cg.width, h: cg.height, p: px)
}
func boxes(_ path: String) -> [(Int, Int, Int, Int)] {
    try! String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("key ") }.compactMap {
        let f = $0.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }
        return f[4] > 110 ? (f[1], f[2], f[3], f[4]) : nil
    }
}
let a = load(CommandLine.arguments[1]), ab = boxes(CommandLine.arguments[2])
let g = load(CommandLine.arguments[3]), gb = boxes(CommandLine.arguments[4])
let inset = CommandLine.arguments.count > 5 ? Int(CommandLine.arguments[5])! : 0
let names = "qwertyuiopasdfghjkl".map(String.init) + ["shift"] + "zxcvbnm".map(String.init) + ["delete", "123", "emoji", "space", "return"]
var totalDiff = 0
for (i, (ka, kg)) in zip(ab, gb).enumerated() {
    let w = max(ka.2, kg.2) + 2, h = max(ka.3, kg.3) + 2
    var n = 0, mx = 0
    for y in (inset - 1)..<(h - inset - 1) { for x in (inset - 1)..<(w - inset - 1) {
        let ia = ((ka.1 + y) * a.w + ka.0 + x) * 4, ig = ((kg.1 + y) * g.w + kg.0 + x) * 4
        var d = 0
        for c in 0..<3 { d = max(d, abs(Int(a.p[ia + c]) - Int(g.p[ig + c]))) }
        if d > 0 { n += 1; mx = max(mx, d) }
    }}
    totalDiff += n
    print(String(format: "%-7@ differing px %5d  max %3d", i < names.count ? names[i] : "?", n, mx))
}
print("TOTAL differing px:", totalDiff)
