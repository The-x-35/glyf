import Foundation
import CoreGraphics
import ImageIO
// where a.png ax ay b.png bx by w h : list differing pixels (relative coords) with both colours
let a = CommandLine.arguments
func load(_ p: String) -> (Int, [UInt8]) {
    let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil)!; let cg = CGImageSourceCreateImageAtIndex(s, 0, nil)!
    var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
    let c = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height)); return (cg.width, px) }
let (wa, pa) = load(a[1]), (wb, pb) = load(a[4])
let ax = Int(a[2])!, ay = Int(a[3])!, bx = Int(a[5])!, by = Int(a[6])!, w = Int(a[7])!, h = Int(a[8])!
var out: [String] = []
for y in 0..<h { for x in 0..<w {
    let i = ((ay + y) * wa + ax + x) * 4, j = ((by + y) * wb + bx + x) * 4
    if pa[i] != pb[j] || pa[i+1] != pb[j+1] || pa[i+2] != pb[j+2] { out.append("(\(x),\(y)) \(pa[i]),\(pa[i+1]),\(pa[i+2]) vs \(pb[j]),\(pb[j+1]),\(pb[j+2])") } } }
print(out.count, "differ"); print(out.prefix(ProcessInfo.processInfo.environment["ALL"] != nil ? out.count : 24).joined(separator: "\n"))
