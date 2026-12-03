import XCTest
import AVFoundation
@testable import WaxOnWaxOff

/// Short-term loudness, the LOUDEST stat, and the heat map laid over the
/// waveform. Native analyzer only — no FFmpeg.
final class LoudnessMapTests: XCTestCase {

    private var workDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-loudness-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        try super.tearDownWithError()
    }

    // MARK: - Series

    /// A steady signal reads the same loudness in every window, and there is
    /// one window per hop from the 30th on.
    func testSeriesOfSteadyEnergyIsFlat() {
        let hopFrames = 4800
        let meanSquare = 0.01
        let energies = [Double](repeating: meanSquare * Double(hopFrames), count: 50)

        let series = ShortTermLoudness.series(hopEnergies: energies, hopFrames: hopFrames)

        XCTAssertEqual(series.count, 50 - ShortTermLoudness.windowHops + 1)
        let expected = -0.691 + 10 * log10(meanSquare)
        for value in series { XCTAssertEqual(value, expected, accuracy: 1e-9) }
    }

    /// Under 3 s there is no full window, so no short-term loudness at all.
    func testSeriesShorterThanOneWindowIsEmpty() {
        let energies = [Double](repeating: 1, count: ShortTermLoudness.windowHops - 1)
        XCTAssertTrue(ShortTermLoudness.series(hopEnergies: energies, hopFrames: 4800).isEmpty)
    }

    /// The loudest window is the first one wholly inside the loud stretch,
    /// and its start is reported in seconds.
    func testLoudestIsEarliestWindowInsideLoudStretch() throws {
        let hopFrames = 4800
        let quiet = 0.0001 * Double(hopFrames), loud = 0.1 * Double(hopFrames)
        let energies = [Double](repeating: quiet, count: 100)
            + [Double](repeating: loud, count: 40)
            + [Double](repeating: quiet, count: 100)
        let series = ShortTermLoudness.series(hopEnergies: energies, hopFrames: hopFrames)

        let loudest = try XCTUnwrap(ShortTermLoudness.loudest(series: series, hopSeconds: 0.1))

        XCTAssertEqual(loudest.start, 10.0, accuracy: 1e-9)
        XCTAssertEqual(loudest.lufs, -0.691 + 10 * log10(0.1), accuracy: 1e-9)
    }

    // MARK: - Map

    /// Buckets wider than a hop take the loudest window centred in them.
    func testWideBucketsTakeTheLoudestCentredWindow() throws {
        // Window centres sit at frame 15·hop + i·hop; with 10-hop buckets,
        // windows 0–4 centre in bucket 1 and 5–14 in bucket 2.
        let series: [Double] = [-30, -20, -25, -22, -24] + [Double](repeating: -40, count: 10)
        let map = try XCTUnwrap(ShortTermLoudness.map(
            series: series, hopFrames: 100, bucketFrames: 1000, bucketCount: 4,
            sampleRate: 1000, integrated: -23
        ))

        XCTAssertEqual(map.shortTerm[1], -20)
        XCTAssertEqual(map.shortTerm[2], -40)
        XCTAssertEqual(map.bucketSeconds, 1.0)
        XCTAssertEqual(map.relative(1), 3)
        XCTAssertEqual(map.hottestBucket, 1)
    }

    /// A bucket no window centre lands in — the first 1.5 s, the last 1.5 s,
    /// or every other bucket of a short file — takes the nearest window.
    func testEmptyBucketsTakeTheNearestWindow() throws {
        let series: [Double] = [-10, -20, -30]
        let map = try XCTUnwrap(ShortTermLoudness.map(
            series: series, hopFrames: 100, bucketFrames: 50, bucketCount: 80,
            sampleRate: 1000, integrated: -20
        ))

        XCTAssertEqual(map.shortTerm.count, 80)
        XCTAssertEqual(map.shortTerm.first, -10, "before the first centre: the first window")
        XCTAssertEqual(map.shortTerm.last, -30, "after the last centre: the last window")
        XCTAssertFalse(map.shortTerm.contains(-.infinity))
    }

    /// Nothing to colour against without a gated integrated loudness.
    func testNoMapWithoutIntegratedLoudness() {
        XCTAssertNil(ShortTermLoudness.map(
            series: [-80, -80], hopFrames: 100, bucketFrames: 100, bucketCount: 2,
            sampleRate: 1000, integrated: -70
        ))
        XCTAssertNil(ShortTermLoudness.map(
            series: [], hopFrames: 100, bucketFrames: 100, bucketCount: 2,
            sampleRate: 1000, integrated: -20
        ))
    }

    // MARK: - Colour scale

    func testColorScaleClampsToItsRange() {
        XCTAssertEqual(LoudnessColorScale.position(relativeLU: -40), 0)
        XCTAssertEqual(LoudnessColorScale.position(relativeLU: -12), 0)
        XCTAssertEqual(LoudnessColorScale.position(relativeLU: -3), 0.5, accuracy: 1e-9)
        XCTAssertEqual(LoudnessColorScale.position(relativeLU: 6), 1)
        XCTAssertEqual(LoudnessColorScale.position(relativeLU: 20), 1)
    }

    // MARK: - Analyzer

    /// 10 s quiet, 4 s loud, 10 s quiet: LOUDEST names the loud stretch's
    /// start and its level, and the waveform's hottest bucket sits inside it.
    /// A 1 kHz sine of amplitude A reads 20·log10(A) − 3.01 LUFS (mono).
    func testAnalyzerFindsTheLoudStretch() async throws {
        let url = workDir.appendingPathComponent("quiet-loud-quiet.wav")
        try writeSegmentsWAV(at: url, segments: [(10, 0.03), (4, 0.3), (10, 0.03)])

        let (stats, waveform) = try await AudioAnalyzer.analyzeWithWaveform(url: url)

        let start = try XCTUnwrap(stats.loudestShortTermStart)
        let lufs = try XCTUnwrap(stats.loudestShortTerm)
        // Every window starting 10.0–11.0 s lies wholly in the loud stretch and
        // reads the same, give or take the filter's settling and rounding.
        XCTAssertTrue((9.95...11.05).contains(start), "loudest window starts at \(start) s")
        XCTAssertEqual(lufs, 20 * log10(0.3) - 3.01, accuracy: 0.2)

        let map = try XCTUnwrap(waveform.loudness)
        XCTAssertEqual(map.shortTerm.count, waveform.peaks.count)
        XCTAssertEqual(map.integrated, Float(stats.lufs))
        let hottest = try XCTUnwrap(map.hottestBucket)
        let hottestTime = Double(hottest) * map.bucketSeconds
        XCTAssertTrue((10.0...14.0).contains(hottestTime), "hottest bucket at \(hottestTime) s")

        // The quiet stretches are 20 dB down: they fall off the cold end.
        let quietBucket = Int(4.0 / map.bucketSeconds)
        XCTAssertLessThan(map.relative(quietBucket), LoudnessColorScale.range.lowerBound)
    }

    /// Under 3 s: no LOUDEST and no heat map, just the plain waveform.
    func testShortFileHasNoShortTermLoudness() async throws {
        let url = workDir.appendingPathComponent("short.wav")
        try writeSegmentsWAV(at: url, segments: [(2, 0.3)])

        let (stats, waveform) = try await AudioAnalyzer.analyzeWithWaveform(url: url)

        XCTAssertNil(stats.loudestShortTerm)
        XCTAssertNil(stats.loudestShortTermStart)
        XCTAssertNil(waveform.loudness)
    }

    // MARK: -

    /// A mono 48 kHz Float32 WAV of 1 kHz sine segments, each (seconds, amplitude).
    private func writeSegmentsWAV(at url: URL, segments: [(Double, Float)]) throws {
        let sampleRate: Double = 48000
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
        ) else {
            throw NSError(domain: "LoudnessMapTests", code: 1)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let omega = 2.0 * Double.pi * 1000 / sampleRate
        var phaseFrame = 0
        for (seconds, amplitude) in segments {
            let frameCount = AVAudioFrameCount(seconds * sampleRate)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                throw NSError(domain: "LoudnessMapTests", code: 2)
            }
            buffer.frameLength = frameCount
            let data = buffer.floatChannelData![0]
            for i in 0..<Int(frameCount) {
                data[i] = Float(sin(Double(phaseFrame + i) * omega)) * amplitude
            }
            phaseFrame += Int(frameCount)
            try file.write(from: buffer)
        }
    }
}
