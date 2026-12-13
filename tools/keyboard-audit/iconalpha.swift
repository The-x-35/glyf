import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
// iconalpha in.png out.png keyGray : a dark-mode icon cut opaque over a key of grey keyGray
// becomes white at the coverage that gives those pixels over that key (premultiplied),
// so it lands right over any sheet the translucent key sits on. Pixels darker than
// the key (the corner fade) go clear: the corner overlay draws those.
let a = CommandLine.arguments
let k = Double(a[3])!
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let w = cg.width, h = cg.height
let space = CGColorSpace(name: CGColorSpace.sRGB)!
var px = [UInt8](repeating: 0, count: w * h * 4)
let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
var n = 0
for i in stride(from: 0, to: px.count, by: 4) where px[i + 3] == 255 {
    let v = (Double(px[i]) + Double(px[i + 1]) + Double(px[i + 2])) / 3
    let al = max(0, min(1, (v - k) / (255 - k)))
    let a8 = UInt8((al * 255).rounded())
    px[i] = a8; px[i + 1] = a8; px[i + 2] = a8; px[i + 3] = a8
    if a8 > 0 { n += 1 }
}
let out = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, out.makeImage()!, nil); CGImageDestinationFinalize(dest)
print(a[2].split(separator: "/").last!, "\(w)x\(h)", n, "px")
