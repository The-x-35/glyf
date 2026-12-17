import AVFoundation
import XCTest
@testable import Runner

/// The steps that float over Settings (Arpit, 18 Dec): what each guide
/// says, which step is lit when, and that the video comes out playable.
final class SettingsGuideTests: XCTestCase {

    func testKeyboardStepsInOrder() {
        let steps = SettingsGuide.steps(.keyboard).map(\.text)
        XCTAssertEqual(steps, ["Tap **Keyboards**", "Turn on **Glyf**", "Turn on **Allow Full Access**",
                               "Tap **Allow** on the popup", "**Go back** to Glyf"])
        XCTAssertEqual(SettingsGuide.steps(.paste).first?.text, "Tap **Paste from Other Apps**")
    }

    func testOneStepLitAtATimeAndItLoops() {
        let per = GuideVideo.perStep
        XCTAssertEqual(GuideVideo.phase(at: 0, steps: 5).step, 0)
        XCTAssertEqual(GuideVideo.phase(at: per * 1.5, steps: 5).step, 1)
        XCTAssertEqual(GuideVideo.phase(at: per * 1.5, steps: 5).progress, 0.5, accuracy: 0.001)
        XCTAssertEqual(GuideVideo.phase(at: per * 4.99, steps: 5).step, 4)
        XCTAssertEqual(GuideVideo.phase(at: per * 5.2, steps: 5).step, 0, "starts over")
    }

    func testBoldPartsAreBold() {
        let s = GuideVideo.styled("Tap **Keyboards**", size: 30, ink: .white)
        XCTAssertEqual(s.string, "Tap Keyboards")
        let bold = s.attribute(.font, at: 5, effectiveRange: nil) as? UIFont
        let plain = s.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertTrue(bold?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        XCTAssertFalse(plain?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
    }

    func testVideoIsMadeAndLastsOneLoop() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("guide-test.mp4")
        let steps = SettingsGuide.steps(.paste)
        try GuideVideo.render(steps, to: url)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, Double(steps.count) * GuideVideo.perStep, accuracy: 0.15)
        let track = try await asset.loadTracks(withMediaType: .video).first
        let size = try await track?.load(.naturalSize)
        XCTAssertEqual(size, GuideVideo.size)
        // Keep a frame to look at.
        let gen = AVAssetImageGenerator(asset: asset)
        let frame = try await gen.image(at: CMTime(seconds: GuideVideo.perStep * 1.5, preferredTimescale: 600)).image
        let png = UIImage(cgImage: frame).pngData()
        if let dir = ProcessInfo.processInfo.environment["GLYF_FRAMES_DIR"] {
            try png?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("guide-paste.png"))
            let kb = FileManager.default.temporaryDirectory.appendingPathComponent("guide-kb.mp4")
            try GuideVideo.render(SettingsGuide.steps(.keyboard), to: kb)
            let g2 = AVAssetImageGenerator(asset: AVURLAsset(url: kb))
            let f2 = try await g2.image(at: CMTime(seconds: GuideVideo.perStep * 2.5, preferredTimescale: 600)).image
            try UIImage(cgImage: f2).pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("guide-keyboard.png"))
        }
        XCTAssertNotNil(png)
    }
}
