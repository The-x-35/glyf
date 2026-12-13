import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// iconcrop shot.png boxes.txt keyIndex out.png [fillRRGGBB] : Apple's key box pixels that are not the key's white
// and not in the 28px corner squares, opaque; everything else clear.
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let space = CGColorSpace(name: CGColorSpace.sRGB)!
var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
let boxes: [(Int, Int, Int, Int)] = try! String(contentsOfFile: a[2], encoding: .utf8).split(separator: "\n").filter { $0.hasPrefix("key ") }.compactMap {
    let f = $0.split(separator: " ").map { Int($0.dropFirst()) ?? 0 }; return f[4] > 110 ? (f[1], f[2], f[3], f[4]) : nil }
let b = boxes[Int(a[3])!]
var out = [UInt8](repeating: 0, count: b.2 * b.3 * 4)
// Optional fifth argument: the key fill as RRGGBB (dark mode); default white.
let fill: (UInt8, UInt8, UInt8) = a.count > 5 ? {
    let v = Int(a[5], radix: 16)!; return (UInt8(v >> 16 & 255), UInt8(v >> 8 & 255), UInt8(v & 255)) }() : (255, 255, 255)
var n = 0
for y in 0..<b.3 { for x in 0..<b.2 {
    let inCorner = (x < 28 || x >= b.2 - 28) && (y < 28 || y >= b.3 - 28)
    let i = ((b.1 + y) * cg.width + b.0 + x) * 4
    if inCorner || (px[i] == fill.0 && px[i+1] == fill.1 && px[i+2] == fill.2) { continue }
    let o = (y * b.2 + x) * 4
    out[o] = px[i]; out[o+1] = px[i+1]; out[o+2] = px[i+2]; out[o+3] = 255; n += 1
}}
let octx = CGContext(data: &out, width: b.2, height: b.3, bitsPerComponent: 8, bytesPerRow: b.2 * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[4]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, octx.makeImage()!, nil); CGImageDestinationFinalize(dest)
print(a[4], "\(b.2)x\(b.3)", n, "px")
