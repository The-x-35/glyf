import Foundation
import CoreGraphics
import ImageIO
// diffimg apple.png ax ay glyf.png gx gy w h out.png : apple | glyf | diff(amplified x4, grey = same)
func load(_ path: String) -> (Int, Int, [UInt8]) {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
    var px = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
    let ctx = CGContext(data: &px, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: cg.width * 4,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return (cg.width, cg.height, px)
}
let a = CommandLine.arguments
let (aw, _, ap) = load(a[1]); let ax = Int(a[2])!, ay = Int(a[3])!
let (gw, _, gp) = load(a[4]); let gx = Int(a[5])!, gy = Int(a[6])!
let w = Int(a[7])!, h = Int(a[8])!
let W = w * 3
var out = [UInt8](repeating: 255, count: W * h * 4)
for y in 0..<h { for x in 0..<w { for c in 0..<3 {
    let va = Int(ap[((ay + y) * aw + ax + x) * 4 + c]), vg = Int(gp[((gy + y) * gw + gx + x) * 4 + c])
    out[(y * W + x) * 4 + c] = UInt8(va); out[(y * W + w + x) * 4 + c] = UInt8(vg)
    out[(y * W + 2 * w + x) * 4 + c] = UInt8(max(0, min(255, 128 + (vg - va) * 4)))
} ; for k in 0..<3 { out[(y * W + k * w + x) * 4 + 3] = 255 } } }
let ctx = CGContext(data: &out, width: W, height: h, bitsPerComponent: 8, bytesPerRow: W * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[9]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil); CGImageDestinationFinalize(dest)
