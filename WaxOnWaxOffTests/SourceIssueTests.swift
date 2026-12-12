import XCTest
@testable import WaxOnWaxOff

/// The rules for telling a damaged source from a healthy one. Each log is what
/// the bundled FFmpeg printed for a file damaged that way, or for a harmless
/// file that looks like one.
final class SourceIssueTests: XCTestCase {
    private let decodeErrors = """
    [mp3float @ 0x766db80700] [error] Header missing
    [aist#0:0/mp3 @ 0x766db80380] [dec:mp3float @ 0x766d828140] [error] Error submitting packet to decoder: Invalid data found when processing input
    """
    private let estimated = "[in#0/mp3 @ 0x7c5980] [warning] Estimating duration from bitrate, this may be inaccurate"
    private let truncatedWAV = """
    [in#0/wav @ 0x7a5b020600] [warning] Packet corrupt (stream = 0, dts = NOPTS).
    [in#0/wav @ 0x7a5b020600] [warning] Estimating duration from bitrate, this may be inaccurate
    [in#0/wav @ 0x7a5b020600] [warning] corrupt input packet in stream 0
    """

    private func assess(_ log: String, _ source: TimeInterval?, _ output: TimeInterval?) -> SourceIssue? {
        SourceIssue.assess(readLog: log, sourceDuration: source, outputDuration: output)
    }

    func testACleanReadHasNoIssue() {
        XCTAssertNil(assess("", 60, 60))
        XCTAssertNil(assess("[aist#0:0/pcm_s16le @ 0x1] [warning] Guessed Channel Layout: stereo", 60, 59.98))
        XCTAssertNil(assess("", nil, 60), "a Matroska file gives its streams no length")
    }

    func testATruncatedMP3IsCaughtByLengthAlone() {
        XCTAssertEqual(assess("[in#0 @ 0x1] [warning] filesize and duration do not match (growing file?)", 60, 30),
                       .audioMissing(seconds: 30))
    }

    func testASmallLossCountsOnlyWithReadErrors() {
        XCTAssertNil(assess("", 60, 59.7))
        XCTAssertEqual(assess(decodeErrors, 60, 59.75), .audioMissing(seconds: 0.25))
    }

    func testJunkAfterTheLastFrameIsNotMissingAudio() {
        XCTAssertEqual(assess(decodeErrors, 60, 60), .readErrors)
    }

    func testAnEstimatedLengthIsNotHeldAgainstTheFile() {
        XCTAssertNil(assess(estimated, 60.4, 60.0))
        XCTAssertNil(assess(estimated, 180, 98.7), "a wrong estimate with a clean read is not a loss")
        XCTAssertEqual(assess(estimated + "\n" + decodeErrors, 120.1, 120.0), .readErrors, "two MP3s joined end to end")
        guard case .audioMissing = assess(estimated + "\n" + decodeErrors, 60.4, 48) else {
            return XCTFail("a fifth of the file gone, with errors, is a loss")
        }
    }

    func testATruncatedWAVIsCaughtThoughItsLengthAgrees() {
        XCTAssertEqual(assess(truncatedWAV, 30, 30), .audioMissing(seconds: nil))
    }

    /// What a recorder that lost power leaves: a blank size, and all the audio.
    func testAWAVWithABlankSizeIsNotTruncated() {
        XCTAssertNil(assess("[in#0 @ 0x1] [warning] Ignoring maximum wav data size, file may be invalid\n" + truncatedWAV, 60, 60))
    }

    func testOnlyMissingAudioRaisesAnAlert() throws {
        XCTAssertNil(SourceIssue.alertMessage([("a.wav", nil), ("b.mp3", .readErrors)]))
        let one = try XCTUnwrap(SourceIssue.alertMessage([("a.wav", nil), ("b.mp3", .audioMissing(seconds: 30))]))
        XCTAssertTrue(one.contains("b.mp3"))
        let two = try XCTUnwrap(SourceIssue.alertMessage([("a.wav", .audioMissing(seconds: nil)), ("b.mp3", .audioMissing(seconds: 30))]))
        XCTAssertTrue(two.hasPrefix("2 files"))
    }

    func testTheConsoleLineSaysHowMuchIsMissing() {
        XCTAssertTrue(SourceIssue.audioMissing(seconds: 0.25).logMessage(filename: "a").contains("about 0.2 s") ||
                      SourceIssue.audioMissing(seconds: 0.25).logMessage(filename: "a").contains("about 0.3 s"))
        XCTAssertTrue(SourceIssue.audioMissing(seconds: 30.2).logMessage(filename: "a").contains("about 30 s"))
        XCTAssertTrue(SourceIssue.audioMissing(seconds: 59.7).logMessage(filename: "a").contains("about 1 min 0 s"))
    }

    func testAFailureMessageHasOnlyTheErrors() {
        let log = "[in#0 @ 0x1] [warning] Estimating duration\n[in#0 @ 0x1] [error] Error opening input: End of file"
        XCTAssertEqual(FFmpegRunner.errorLines(fromTaggedLog: log), "[in#0 @ 0x1] Error opening input: End of file")
        XCTAssertEqual(FFmpegRunner.errorLines(fromTaggedLog: "no tags here"), "no tags here")
    }
}
