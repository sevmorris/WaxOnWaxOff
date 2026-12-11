import XCTest
import AVFoundation
@testable import WaxOnWaxOff

/// Waveform zoom: the finer detail the analysis pass keeps, the samples read
/// for the closest zoom, the viewport that holds the window, and the ruler.
final class WaveformZoomTests: XCTestCase {

    private var workDir: URL!
    private let rate = 48_000.0

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-zoom-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        try super.tearDownWithError()
    }

    // MARK: - Detail

    /// A deterministic signal with no pattern a bin could hide.
    private func noise(_ count: Int, seed: UInt64 = 1) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int64(bitPattern: state >> 1) % 20_000) / 20_000
        }
    }

    private func detail(_ channels: [[Float]], chunk: Int) throws -> WaveformDetail {
        var builder = WaveformDetailBuilder(totalFrames: channels[0].count, channels: channels.count, sampleRate: rate)
        for buffer in try TestAudio.buffers(TestAudio.chunked(channels, size: chunk), sampleRate: rate) {
            try builder.consume(buffer)
        }
        return builder.finish()
    }

    func testEachBinHoldsItsLowestAndHighestSample() throws {
        let samples = noise(10_000)
        // 1000-frame chunks cross the 512-frame bins at a different place each time.
        let d = try detail([samples], chunk: 1_000)
        XCTAssertEqual(d.framesPerBin, 512)
        XCTAssertEqual(d.frameCount, 10_000)
        XCTAssertEqual(d.duration, 10_000 / rate, accuracy: 1e-12)
        let bins = d.levels[0][0]
        XCTAssertEqual(bins.count, 2 * 20)
        for b in 0..<20 {
            let slice = samples[(b * 512)..<min(10_000, (b + 1) * 512)]
            XCTAssertEqual(bins[2 * b], WaveformDetailBuilder.quantize(slice.min()!), "bin \(b) low")
            XCTAssertEqual(bins[2 * b + 1], WaveformDetailBuilder.quantize(slice.max()!), "bin \(b) high")
        }
    }

    func testTheChunkSizeMakesNoDifference() throws {
        let samples = noise(20_000, seed: 7)
        let a = try detail([samples], chunk: 32_768)
        let b = try detail([samples], chunk: 333)
        XCTAssertEqual(a, b)
    }

    func testEachLevelHalvesTheOneBelow() throws {
        let d = try detail([noise(600_000, seed: 3)], chunk: 32_768)
        XCTAssertGreaterThan(d.levels.count, 2)
        for k in 1..<d.levels.count {
            let below = d.levels[k - 1][0]
            let level = d.levels[k][0]
            let belowCount = below.count / 2
            XCTAssertEqual(level.count / 2, (belowCount + 1) / 2)
            for i in 0..<(level.count / 2) {
                let a = 2 * i, b = min(2 * i + 1, belowCount - 1)
                XCTAssertEqual(level[2 * i], min(below[2 * a], below[2 * b]))
                XCTAssertEqual(level[2 * i + 1], max(below[2 * a + 1], below[2 * b + 1]))
            }
        }
        XCTAssertLessThanOrEqual(d.levels.last![0].count / 2, WaveformDetail.coarsestBins)
        XCTAssertGreaterThan(d.levels[d.levels.count - 2][0].count / 2, WaveformDetail.coarsestBins)
    }

    func testLongFilesGetWiderBins() {
        XCTAssertEqual(WaveformDetail.framesPerBin(totalFrames: 1_000), 512)
        XCTAssertEqual(WaveformDetail.framesPerBin(totalFrames: 512 * WaveformDetail.maximumBins), 512)
        // Three times the frames the first level holds at 512: bins three times as wide.
        XCTAssertEqual(WaveformDetail.framesPerBin(totalFrames: 3 * 512 * WaveformDetail.maximumBins), 3 * 512)
    }

    func testSamplesPastFullScaleAreHeldAtIt() {
        XCTAssertEqual(WaveformDetailBuilder.quantize(1), Int16.max)
        XCTAssertEqual(WaveformDetailBuilder.quantize(1.7), Int16.max)
        XCTAssertEqual(WaveformDetailBuilder.quantize(-1), -Int16.max)
        XCTAssertEqual(WaveformDetailBuilder.quantize(-3), Int16.min)
        XCTAssertEqual(WaveformDetailBuilder.quantize(.nan), 0)
        XCTAssertEqual(WaveformDetailBuilder.quantize(0.5), 16_384)
    }

    func testBinsNoSampleReachedAreZero() throws {
        // The file says 2048 frames, and the read stops at 1024, as a short
        // read of a damaged file does.
        var builder = WaveformDetailBuilder(totalFrames: 2_048, channels: 1, sampleRate: rate)
        for buffer in try TestAudio.buffers([[Array(repeating: 0.5, count: 1_024)]], sampleRate: rate) {
            try builder.consume(buffer)
        }
        let bins = builder.finish().levels[0][0]
        XCTAssertEqual(Array(bins[0..<4]), [16_384, 16_384, 16_384, 16_384])
        XCTAssertEqual(Array(bins[4..<8]), [0, 0, 0, 0])
    }

    func testChannelsAreKeptApart() throws {
        let left = Array(repeating: Float(0.25), count: 2_048)
        let right = Array(repeating: Float(-0.75), count: 2_048)
        let d = try detail([left, right], chunk: 1_000)
        XCTAssertEqual(d.channelCount, 2)
        XCTAssertEqual(d.levels[0][0][0], WaveformDetailBuilder.quantize(0.25))
        XCTAssertEqual(d.levels[0][1][1], WaveformDetailBuilder.quantize(-0.75))
    }

    func testAColumnBoundsEverySampleInIt() throws {
        let samples = noise(200_000, seed: 11)
        let d = try detail([samples], chunk: 32_768)
        let tolerance: Float = 1 / 32_767
        for (start, end, count) in [(0.0, 200_000.0, 300), (10_000.0, 30_000.0, 17), (123_456.0, 124_000.0, 4), (0.0, 200_000.0, 1)] {
            let (low, high) = d.columns(channel: 0, start: start, end: end, count: count)
            XCTAssertEqual(low.count, count)
            let perColumn = (end - start) / Double(count)
            for c in 0..<count {
                let i0 = Int(start + Double(c) * perColumn)
                let i1 = min(samples.count, Int((start + Double(c + 1) * perColumn).rounded(.up)))
                let slice = samples[i0..<i1]
                XCTAssertLessThanOrEqual(low[c], slice.min()! + tolerance)
                XCTAssertGreaterThanOrEqual(high[c], slice.max()! - tolerance)
            }
        }
        // One column over the whole file is the file's own lowest and highest.
        let (low, high) = d.columns(channel: 0, start: 0, end: 200_000, count: 1)
        XCTAssertEqual(low[0], samples.min()!, accuracy: tolerance)
        XCTAssertEqual(high[0], samples.max()!, accuracy: tolerance)
    }

    func testColumnsReadTheFirstLevelWhenTheyAreNarrowerThanABin() throws {
        let samples = noise(4_096, seed: 5)
        let d = try detail([samples], chunk: 4_096)
        // 8 columns over 8 bins: one bin each.
        let (low, high) = d.columns(channel: 0, start: 0, end: 4_096, count: 8)
        for b in 0..<8 {
            XCTAssertEqual(low[b], Float(d.levels[0][0][2 * b]) / 32_767, accuracy: 1e-6)
            XCTAssertEqual(high[b], Float(d.levels[0][0][2 * b + 1]) / 32_767, accuracy: 1e-6)
        }
    }

    func testTheAnalyzerKeepsTheDetail() async throws {
        let url = workDir.appendingPathComponent("clip.wav")
        // A tone pushed past full scale for its second half: the writer holds
        // it at the rails, which the detail must show on both of them.
        try TestAudio.write16BitWAV(at: url, seconds: 2, sampleRate: rate) { t in
            Float(sin(2 * .pi * 440 * t)) * (t < 1 ? 0.5 : 2)
        }
        let (_, wave) = try await AudioAnalyzer.analyzeWithWaveform(url: url)
        let d = try XCTUnwrap(wave.detail)
        XCTAssertEqual(d.frameCount, 96_000)
        XCTAssertEqual(d.sampleRate, rate)
        XCTAssertEqual(d.duration, 2, accuracy: 1e-9)
        // Clear of the bin that holds the change at 1 s.
        let (low, high) = d.columns(channel: 0, start: 0, end: 47_000, count: 1)
        XCTAssertEqual(high[0], 0.5, accuracy: 0.001)
        XCTAssertEqual(low[0], -0.5, accuracy: 0.001)
        let (clippedLow, clippedHigh) = d.columns(channel: 0, start: 49_000, end: 96_000, count: 1)
        XCTAssertGreaterThan(clippedHigh[0], 0.999)
        XCTAssertLessThan(clippedLow[0], -0.999)
    }

    // MARK: - Samples

    func testSamplesAreReadFromTheFile() throws {
        let url = workDir.appendingPathComponent("ramp.wav")
        try TestAudio.write16BitWAV(at: url, seconds: 1, sampleRate: rate) { t in Float(t) - 0.5 }
        let s = try WaveformSamples.read(url: url, start: 12_000, count: 4_800)
        XCTAssertEqual(s.startFrame, 12_000)
        XCTAssertEqual(s.frameCount, 4_800)
        XCTAssertEqual(s.channels.count, 1)
        for i in stride(from: 0, to: 4_800, by: 397) {
            XCTAssertEqual(s.channels[0][i], Float(Double(12_000 + i) / rate) - 0.5, accuracy: 1 / 16_384)
        }
        XCTAssertTrue(s.covers(url: url, start: 12_000, end: 16_800))
        XCTAssertFalse(s.covers(url: url, start: 11_999, end: 16_000))
        XCTAssertFalse(s.covers(url: url, start: 12_000, end: 16_801))
        XCTAssertFalse(s.covers(url: workDir.appendingPathComponent("other.wav"), start: 12_000, end: 13_000))
    }

    func testAReadPastTheEndStopsThere() throws {
        let url = workDir.appendingPathComponent("short.wav")
        try TestAudio.write16BitWAV(at: url, seconds: 0.5, sampleRate: rate) { _ in 0.25 }
        let s = try WaveformSamples.read(url: url, start: 20_000, count: 10_000)
        XCTAssertEqual(s.startFrame, 20_000)
        XCTAssertEqual(s.frameCount, 4_000)
        let none = try WaveformSamples.read(url: url, start: 30_000, count: 100)
        XCTAssertEqual(none.frameCount, 0)
    }

    func testSampleColumnsHoldEachColumnsLowestAndHighest() {
        let values: [Float] = [0, 0.5, -0.25, 0.1, 0.9, -0.8, 0.3, 0.2]
        let s = WaveformSamples(url: URL(fileURLWithPath: "/x.wav"), startFrame: 100, channels: [values])
        let (low, high) = s.columns(channel: 0, start: 100, end: 108, count: 4)
        XCTAssertEqual(low, [0, -0.25, -0.8, 0.2])
        XCTAssertEqual(high, [0.5, 0.1, 0.9, 0.3])
        // Columns narrower than a sample take the sample they fall in.
        let (fineLow, _) = s.columns(channel: 0, start: 104, end: 106, count: 4)
        XCTAssertEqual(fineLow, [0.9, 0.9, -0.8, -0.8])
    }

    // MARK: - Viewport

    private func viewport(duration: TimeInterval = 100) -> WaveformViewport {
        let v = WaveformViewport()
        v.duration = duration
        return v
    }

    func testTheWholeFileShowsUntilZoomed() {
        let v = viewport()
        XCTAssertFalse(v.isZoomed)
        XCTAssertEqual(v.visibleStart, 0)
        XCTAssertEqual(v.visibleSpan, 100)
        XCTAssertTrue(v.canZoomIn)
        XCTAssertFalse(v.canZoomOut)
    }

    func testZoomKeepsTheAnchorWhereItIsOnScreen() {
        let v = viewport()
        v.zoom(by: 0.5, around: 25)
        XCTAssertTrue(v.isZoomed)
        XCTAssertEqual(v.visibleSpan, 50, accuracy: 1e-9)
        // 25 s was a quarter of the way across, and still is.
        XCTAssertEqual((25 - v.visibleStart) / v.visibleSpan, 0.25, accuracy: 1e-9)
        v.zoom(by: 0.1, around: 30)
        XCTAssertEqual(v.visibleSpan, 5, accuracy: 1e-9)
        XCTAssertEqual(v.x(at: 30, width: 1_000), 1_000 * (30 - 12.5) / 50, accuracy: 1e-6)
    }

    func testZoomStopsAtTenMilliseconds() {
        let v = viewport()
        v.zoom(by: 1e-9, around: 50)
        XCTAssertEqual(v.visibleSpan, WaveformViewport.minimumSpan, accuracy: 1e-12)
        XCTAssertFalse(v.canZoomIn)
        XCTAssertEqual(v.visibleStart, 50 - WaveformViewport.minimumSpan / 2, accuracy: 1e-9)
    }

    func testZoomingOutPastTheFileShowsItWhole() {
        let v = viewport()
        v.zoom(by: 0.25, around: 100)
        XCTAssertEqual(v.visibleStart, 75, accuracy: 1e-9)
        // Around 80, a fifth of the way across: 70 to 120, held inside the file.
        v.zoom(by: 2, around: 80)
        XCTAssertEqual(v.visibleSpan, 50, accuracy: 1e-9)
        XCTAssertEqual(v.visibleEnd, 100, accuracy: 1e-9)
        v.zoom(by: 2, around: 80)
        XCTAssertFalse(v.isZoomed)
        XCTAssertEqual(v.visibleStart, 0)
    }

    func testPanStopsAtEitherEnd() {
        let v = viewport()
        v.zoom(by: 0.1, around: 50)
        v.pan(by: -1_000)
        XCTAssertEqual(v.visibleStart, 0)
        v.pan(by: 1_000)
        XCTAssertEqual(v.visibleEnd, 100, accuracy: 1e-9)
        v.pan(by: -15)
        XCTAssertEqual(v.visibleStart, 75, accuracy: 1e-9)
        v.center(on: 40)
        XCTAssertEqual(v.visibleStart, 35, accuracy: 1e-9)
    }

    func testPanDoesNothingUnzoomed() {
        let v = viewport()
        v.pan(by: 10)
        v.center(on: 70)
        XCTAssertFalse(v.isZoomed)
        XCTAssertEqual(v.visibleStart, 0)
    }

    func testRevealCentresAFindingAndHoldsFollowing() {
        let v = viewport()
        v.reveal(40.000...40.002)
        XCTAssertEqual(v.visibleSpan, 0.1, accuracy: 1e-9, "a short gap gets the minimum window")
        XCTAssertEqual(v.visibleStart + v.visibleSpan / 2, 40.001, accuracy: 1e-9)
        XCTAssertTrue(v.holdFollow)
        v.reveal(10...13)
        XCTAssertEqual(v.visibleSpan, 6, accuracy: 1e-9, "twice a long stretch")
        XCTAssertEqual(v.visibleStart, 8.5, accuracy: 1e-9)
        v.reveal(0...80)
        XCTAssertFalse(v.isZoomed, "a window as long as the file is the file")
    }

    func testFollowTurnsAPageWhenThePlayheadLeaves() {
        let v = viewport()
        v.zoom(by: 0.1, around: 0)
        XCTAssertEqual(v.visibleStart, 0)
        v.follow(5)
        XCTAssertEqual(v.visibleStart, 0, "in view: nothing moves")
        v.follow(10.5)
        XCTAssertEqual(v.visibleStart, 10, accuracy: 1e-9, "the playhead lands 5% in")
        v.follow(3)
        XCTAssertEqual(v.visibleStart, 2.5, accuracy: 1e-9, "a seek back is followed too")
        v.follow(99.9)
        XCTAssertEqual(v.visibleEnd, 100, accuracy: 1e-9)
    }

    func testAHoldWaitsForThePlayheadToComeIntoView() {
        let v = viewport()
        v.reveal(50...50.002)
        v.follow(49)
        XCTAssertEqual(v.visibleStart, 49.951, accuracy: 1e-9, "playback starting a second early does not pull the view")
        XCTAssertTrue(v.holdFollow)
        v.follow(49.99)
        XCTAssertFalse(v.holdFollow, "in view: the hold ends")
        v.follow(50.1)
        XCTAssertEqual(v.visibleStart, 50.1 - 0.005, accuracy: 1e-9, "and following resumes")
    }

    func testTimeAndXAreInverse() {
        let v = viewport()
        v.zoom(by: 0.02, around: 61)
        for x in [0.0, 123.4, 800] {
            XCTAssertEqual(v.x(at: v.time(atX: x, width: 800), width: 800), x, accuracy: 1e-6)
        }
    }

    func testAShorterFileKeepsTheWindowInside() {
        let v = viewport()
        v.zoom(by: 0.1, around: 100)
        XCTAssertEqual(v.visibleEnd, 100, accuracy: 1e-9)
        v.duration = 99.5
        XCTAssertEqual(v.visibleEnd, 99.5, accuracy: 1e-9)
        v.duration = 5
        XCTAssertFalse(v.isZoomed)
    }

    func testResetShowsTheWholeFile() {
        let v = viewport()
        v.reveal(10...11)
        v.reset()
        XCTAssertFalse(v.isZoomed)
        XCTAssertFalse(v.holdFollow)
    }

    // MARK: - Ruler

    func testTheRulerPicksTheSmallestStepThatFits() {
        XCTAssertEqual(TimeRulerScale.step(span: 3_600, width: 1_000), 300)
        XCTAssertEqual(TimeRulerScale.step(span: 60, width: 1_000), 5)
        XCTAssertEqual(TimeRulerScale.step(span: 1, width: 1_000), 0.1)
        XCTAssertEqual(TimeRulerScale.step(span: 0.01, width: 1_000), 0.001)
        XCTAssertEqual(TimeRulerScale.step(span: 100_000, width: 100), 3_600)
    }

    func testRulerLabels() {
        XCTAssertEqual(TimeRulerScale.label(65, decimals: 0), "1:05")
        XCTAssertEqual(TimeRulerScale.label(3_600, decimals: 0), "1:00:00")
        XCTAssertEqual(TimeRulerScale.label(1.5, decimals: 1), "0:01.5")
        XCTAssertEqual(TimeRulerScale.label(0.25, decimals: 3), "0:00.250")
        XCTAssertEqual(TimeRulerScale.label(59.96, decimals: 1), "1:00.0")
        XCTAssertEqual(TimeRulerScale.decimals(forStep: 5), 0)
        XCTAssertEqual(TimeRulerScale.decimals(forStep: 0.2), 1)
        XCTAssertEqual(TimeRulerScale.decimals(forStep: 0.05), 2)
        XCTAssertEqual(TimeRulerScale.decimals(forStep: 0.002), 3)
    }

    func testTheReadoutIsPreciseToAboutAPoint() {
        XCTAssertEqual(TimeRulerScale.label(83.27, secondsPerPoint: 3.6), "1:23")
        XCTAssertEqual(TimeRulerScale.label(83.27, secondsPerPoint: 0.02), "1:23.3")
        XCTAssertEqual(TimeRulerScale.label(83.2712, secondsPerPoint: 0.00001), "1:23.271")
    }

    func testTheWindowMapsTimeToX() {
        let window = TimeWindow(start: 10, span: 4)
        XCTAssertEqual(window.end, 14)
        XCTAssertEqual(window.x(at: 11, width: 400), 100, accuracy: 1e-9)
        XCTAssertEqual(window.time(atX: 300, width: 400), 13, accuracy: 1e-9)
        XCTAssertLessThan(window.x(at: 9, width: 400), 0, "out of view to the left")
    }
}
