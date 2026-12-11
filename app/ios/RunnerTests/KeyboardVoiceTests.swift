import XCTest

/// Voice heard in the keyboard itself (Arpit, 2026-12-11: like Amical and
/// Wispr Flow, "by not keeping mic open in bg"): when a tap stays in the
/// keyboard, and the audio WebKit hands back.
final class KeyboardVoiceTests: XCTestCase {

    func testHearsInKeyboardOnlyWhenEverythingIsGranted() {
        XCTAssertTrue(VoiceLink.hearsInKeyboard(fullAccess: true, broken: false, permitted: true, recognizerReady: true))
        XCTAssertFalse(VoiceLink.hearsInKeyboard(fullAccess: false, broken: false, permitted: true, recognizerReady: true),
                       "no Full Access: the panel says so, as before")
        XCTAssertFalse(VoiceLink.hearsInKeyboard(fullAccess: true, broken: false, permitted: false, recognizerReady: true),
                       "the first tap opens Glyf, which asks for the microphone")
        XCTAssertFalse(VoiceLink.hearsInKeyboard(fullAccess: true, broken: true, permitted: true, recognizerReady: true),
                       "a keyboard microphone that failed once (Lockdown Mode) opens Glyf from then on")
        XCTAssertFalse(VoiceLink.hearsInKeyboard(fullAccess: true, broken: false, permitted: true, recognizerReady: false),
                       "no recognizer on the phone yet: the app fetches its model")
    }

    /// The page posts 16-bit little-endian samples; the recognizers get
    /// Float32 at 16 kHz, one channel.
    func testSamplesBecomeAFloatBuffer() throws {
        let samples: [Int16] = [0, 16384, -16384, 32767, -32768]
        var data = Data()
        for s in samples { withUnsafeBytes(of: s.littleEndian) { data.append(contentsOf: $0) } }
        let buffer = try XCTUnwrap(WebAudioCapture.buffer(data))
        XCTAssertEqual(buffer.format.sampleRate, 16_000)
        XCTAssertEqual(buffer.format.channelCount, 1)
        XCTAssertEqual(Int(buffer.frameLength), samples.count)
        let out = try XCTUnwrap(buffer.floatChannelData?[0])
        XCTAssertEqual(out[0], 0)
        XCTAssertEqual(out[1], 0.5, accuracy: 1e-6)
        XCTAssertEqual(out[2], -0.5, accuracy: 1e-6)
        XCTAssertEqual(out[3], 32767.0 / 32768.0, accuracy: 1e-6)
        XCTAssertEqual(out[4], -1)
    }

    func testNothingFromNoSamples() {
        XCTAssertNil(WebAudioCapture.buffer(Data()))
        XCTAssertNil(WebAudioCapture.buffer(Data([0x01])), "half a sample is no audio")
    }
}
