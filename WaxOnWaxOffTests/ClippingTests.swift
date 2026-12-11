import XCTest
import AVFoundation
@testable import WaxOnWaxOff

/// Find Clipping: the detector's runs, stretches and channels, fed buffers
/// directly at 1 kHz so frames read as milliseconds, then the analyzer end to
/// end on a 16-bit file that clips where it was written to.
final class ClippingTests: XCTestCase {

    private var workDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-clipping-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        try super.tearDownWithError()
    }

    private let rate = 1000.0
    private let full = ClipDetector.fullScale

    // MARK: - Runs

    func testThreeSamplesAtFullScaleAreClipping() throws {
        var samples = [Float](repeating: 0.2, count: 100)
        samples.replaceSubrange(10..<13, with: [full, full, full])
        let report = try detect([[samples]])
        XCTAssertEqual(report.stretches.count, 1)
        XCTAssertEqual(report.first ?? -1, 0.010, accuracy: 1e-9)
        XCTAssertEqual(report.stretches[0].end, 0.013, accuracy: 1e-9)
        XCTAssertEqual(report.duration, 0.1, accuracy: 1e-9)
    }

    func testTwoSamplesAreNot() throws {
        var samples = [Float](repeating: 0.2, count: 100)
        samples.replaceSubrange(10..<12, with: [full, full])
        samples.replaceSubrange(50..<52, with: [-1, -1])
        XCTAssertTrue(try detect([[samples]]).isEmpty)
    }

    func testBothRailsAndPastThemCount() throws {
        var samples = [Float](repeating: 0, count: 3000)
        samples.replaceSubrange(100..<103, with: [-1, -1, -1])
        samples.replaceSubrange(1000..<1003, with: [1.5, -2, 1.5])
        samples.replaceSubrange(2000..<2003, with: [full, full, full])
        let report = try detect([[samples]])
        XCTAssertEqual(report.stretches.map(\.start), [0.1, 1.0, 2.0])
    }

    func testJustBelowFullScaleIsNot() throws {
        let samples = [Float](repeating: 0.9999, count: 100)
        XCTAssertTrue(try detect([[samples]]).isEmpty)
    }

    func testRunsCloseTogetherAreOneStretch() throws {
        var near = [Float](repeating: 0, count: 3000)
        near.replaceSubrange(1000..<1003, with: [full, full, full])
        near.replaceSubrange(1400..<1404, with: [full, full, full, full])
        let one = try detect([[near]])
        XCTAssertEqual(one.stretches.count, 1)
        XCTAssertEqual(one.stretches[0].start, 1.0, accuracy: 1e-9)
        XCTAssertEqual(one.stretches[0].end, 1.404, accuracy: 1e-9)

        var apart = [Float](repeating: 0, count: 3000)
        apart.replaceSubrange(1000..<1003, with: [full, full, full])
        apart.replaceSubrange(1600..<1603, with: [full, full, full])
        XCTAssertEqual(try detect([[apart]]).stretches.count, 2)
    }

    func testARunAcrossTwoChunksCounts() throws {
        var first = [Float](repeating: 0, count: 50)
        first.replaceSubrange(48..<50, with: [full, full])
        var second = [Float](repeating: 0, count: 50)
        second.replaceSubrange(0..<2, with: [full, full])
        let report = try detect([[first], [second]])
        XCTAssertEqual(report.stretches.count, 1)
        XCTAssertEqual(report.first ?? -1, 0.048, accuracy: 1e-9)
        XCTAssertEqual(report.stretches[0].end, 0.052, accuracy: 1e-9)
    }

    func testARunStillOpenAtTheEndIsClosed() throws {
        var samples = [Float](repeating: 0, count: 100)
        samples.replaceSubrange(96..<100, with: [full, full, full, full])
        let report = try detect([[samples]])
        XCTAssertEqual(report.stretches.count, 1)
        XCTAssertEqual(report.stretches[0].end, report.duration, accuracy: 1e-9)
    }

    func testChannelsAreKeptApartAndMergedForTheCount() throws {
        var left = [Float](repeating: 0, count: 4000)
        var right = left
        left.replaceSubrange(1000..<1003, with: [full, full, full])
        right.replaceSubrange(1100..<1103, with: [full, full, full])
        right.replaceSubrange(3000..<3003, with: [full, full, full])
        let report = try detect([[left, right]])
        XCTAssertEqual(report.channels.map { $0.map(\.start) }, [[1.0], [1.1, 3.0]])
        XCTAssertEqual(report.stretches.map(\.start), [1.0, 3.0])
        XCTAssertEqual(report.stretches[0].end, 1.103, accuracy: 1e-9)
    }

    // MARK: - What CLIPPED shows

    func testAnOutputShowsItsSourceClippingMarkedAsTheSources() throws {
        var samples = [Float](repeating: 0, count: 100)
        samples.replaceSubrange(10..<13, with: [full, full, full])
        let clipped = try detect([[samples]])
        let clean = try detect([[[Float](repeating: 0, count: 100)]])

        let output = try XCTUnwrap(FileInfoStatsView.clipping(shown: clean, source: clipped, showingOutput: true))
        XCTAssertTrue(output.fromSource)
        XCTAssertEqual(output.report, clipped)

        let source = try XCTUnwrap(FileInfoStatsView.clipping(shown: clipped, source: clipped, showingOutput: false))
        XCTAssertFalse(source.fromSource)

        let neither = try XCTUnwrap(FileInfoStatsView.clipping(shown: clean, source: clean, showingOutput: true))
        XCTAssertFalse(neither.fromSource)
        XCTAssertTrue(neither.report.isEmpty)

        XCTAssertNil(FileInfoStatsView.clipping(shown: nil, source: nil, showingOutput: false))
    }

    func testAnOutputFromOneChannelShowsThatChannelsClipping() throws {
        var left = [Float](repeating: 0, count: 4000)
        var right = left
        left.replaceSubrange(1000..<1003, with: [full, full, full])
        left.replaceSubrange(3000..<3003, with: [full, full, full])
        right.replaceSubrange(3000..<3003, with: [full, full, full])
        let source = try detect([[left, right]])
        let clean = try detect([[[Float](repeating: 0, count: 4000)]])

        let fromRight = try XCTUnwrap(FileInfoStatsView.clipping(shown: clean, source: source, showingOutput: true, sourceChannel: 1))
        XCTAssertTrue(fromRight.fromSource)
        XCTAssertEqual(fromRight.report.stretches.map(\.start), [3.0])

        let fromBoth = try XCTUnwrap(FileInfoStatsView.clipping(shown: clean, source: source, showingOutput: true))
        XCTAssertEqual(fromBoth.report.stretches.map(\.start), [1.0, 3.0])

        // A channel the source does not have leaves the report whole.
        XCTAssertEqual(source.channel(5), source)
    }

    // MARK: - The analyzer

    func testAnalyzerFindsWhereA16BitFileClips() async throws {
        let url = workDir.appendingPathComponent("clipped.wav")
        // A 200 Hz tone at half scale, driven three times past full scale
        // from 1.0 to 1.2 s and one and a half times from 2.5 to 2.6 s; the
        // 16-bit file holds those stretches at its rails.
        try write16BitWAV(at: url, seconds: 3) { t in
            let gain: Float = (1.0..<1.2).contains(t) ? 3 : (2.5..<2.6).contains(t) ? 1.5 : 0.5
            return gain * Float(sin(2 * .pi * 200 * t))
        }
        let (stats, _) = try await AudioAnalyzer.analyzeWithWaveform(url: url)
        let clipping = try XCTUnwrap(stats.clipping)
        XCTAssertEqual(clipping.stretches.count, 2)
        XCTAssertEqual(clipping.first ?? -1, 1.0, accuracy: 0.005)
        XCTAssertEqual(clipping.stretches[0].end, 1.2, accuracy: 0.005)
        XCTAssertEqual(clipping.stretches[1].start, 2.5, accuracy: 0.005)
        XCTAssertEqual(clipping.channels.count, 1)
        XCTAssertEqual(clipping.duration, 3, accuracy: 1e-6)
    }

    func testAnalyzerReportsNoClippingForACleanFile() async throws {
        let url = workDir.appendingPathComponent("clean.wav")
        try write16BitWAV(at: url, seconds: 2) { t in 0.89 * Float(sin(2 * .pi * 200 * t)) }
        let stats = try await AudioAnalyzer.analyze(url: url)
        let clipping = try XCTUnwrap(stats.clipping)
        XCTAssertTrue(clipping.isEmpty)
        XCTAssertNil(clipping.first)
    }

    // MARK: - Helpers

    /// Feeds the detector one buffer per element of `chunks`, each a list of
    /// channels of equal length.
    private func detect(_ chunks: [[[Float]]]) throws -> ClippingReport {
        let channels = chunks.first?.count ?? 1
        var detector = ClipDetector(channels: channels, sampleRate: rate)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        for chunk in chunks {
            let frames = chunk[0].count
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let data = try XCTUnwrap(buffer.floatChannelData)
            for (ch, samples) in chunk.enumerated() {
                for (i, sample) in samples.enumerated() { data[ch][i] = sample }
            }
            detector.consume(buffer)
        }
        return detector.finish()
    }

    private func write16BitWAV(at url: URL, seconds: Double, sampleRate: Double = 48_000, signal: (Double) -> Float) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            // Clamped here, as a converter does: what is past full scale is
            // held at it.
            data[0][i] = min(1, max(-1, signal(Double(i) / sampleRate)))
        }
        try file.write(from: buffer)
    }
}
