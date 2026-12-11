import XCTest
import AVFoundation
@testable import WaxOnWaxOff

/// The silence and dropout map: the dropout detector fed buffers directly at
/// 48 kHz, the silence finder fed block energies, then the analyzer end to end
/// on 16-bit files, and what the stats strip and the file list say.
final class DropoutTests: XCTestCase {

    private var workDir: URL!
    private let rate = 48_000.0

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-dropout-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        try super.tearDownWithError()
    }

    // MARK: - Dropouts

    func testAGapInSoundIsADropout() throws {
        var samples = tone(seconds: 1)
        samples.silence(24_000..<24_240)
        let report = try detect([samples])
        XCTAssertEqual(report.stretches.count, 1)
        XCTAssertEqual(report.first ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertEqual(report.stretches[0].end, 0.505, accuracy: 1e-9)
        XCTAssertEqual(report.duration, 1, accuracy: 1e-9)
    }

    func testOneMillisecondIsTheShortestThatCounts() throws {
        var shortest = tone(seconds: 1)
        shortest.silence(24_000..<24_048)
        XCTAssertEqual(try detect([shortest]).stretches.count, 1)

        var shorter = tone(seconds: 1)
        shorter.silence(24_000..<24_040)
        XCTAssertTrue(try detect([shorter]).isEmpty)
    }

    func testAFadeIntoSilenceIsNot() throws {
        // 100 ms down to nothing, 100 ms of zeros, then the tone again at
        // once: a gap needs sound right up to both of its edges.
        var samples = tone(seconds: 1)
        for i in 19_200..<24_000 { samples[i] *= Float(24_000 - i) / 4_800 }
        samples.silence(24_000..<28_800)
        XCTAssertTrue(try detect([samples]).isEmpty)
    }

    func testSilenceAtTheStartAndTheEndIsNot() throws {
        var samples = tone(seconds: 1)
        samples.silence(0..<9_600)
        samples.silence(38_400..<48_000)
        XCTAssertTrue(try detect([samples]).isEmpty)
    }

    func testAnyChunkingFindsTheSame() throws {
        // Two gaps more than half a second apart, so two places.
        var samples = tone(seconds: 2)
        samples.silence(24_000..<24_240)
        samples.silence(72_001..<72_101)
        let whole = try detect([samples])
        XCTAssertEqual(whole.channels[0].count, 2)
        for size in [7, 23, 24, 25, 1_000, 32_768] {
            XCTAssertEqual(try detect([samples], chunkSize: size), whole, "chunks of \(size)")
        }
    }

    func testDropoutsCloseTogetherAreOnePlace() throws {
        var samples = tone(seconds: 2)
        samples.silence(24_000..<24_100)
        samples.silence(33_600..<33_700)
        samples.silence(43_200..<43_300)
        let report = try detect([samples])
        XCTAssertEqual(report.stretches.count, 1)
        XCTAssertEqual(report.stretches[0].start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(report.stretches[0].end, 43_300 / rate, accuracy: 1e-9)
    }

    func testChannelsAreKeptApartAndMergedForTheCount() throws {
        var left = tone(seconds: 3)
        var right = tone(seconds: 3)
        left.silence(24_000..<24_240)
        right.silence(25_000..<25_240)
        right.silence(96_000..<96_240)
        let report = try detect([left, right])
        XCTAssertEqual(report.channels[0].map(\.start), [0.5])
        XCTAssertEqual(report.channels[1].count, 2)
        XCTAssertEqual(report.stretches.count, 2)
        XCTAssertEqual(report.stretches[0].end, 25_240 / rate, accuracy: 1e-9)
        XCTAssertEqual(report.stretches[1].start, 2, accuracy: 1e-9)
    }

    // MARK: - Silence

    func testSilenceIsALongRunOfQuietBlocks() {
        // Blocks every 100 ms, 400 ms long; 20 through 49 quiet.
        var energies = [Double](repeating: energy(-20), count: 100)
        for k in 20...49 { energies[k] = energy(-70) }
        let found = silence(energies, integrated: -20)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].start, 2.0, accuracy: 1e-9)
        XCTAssertEqual(found[0].end, 5.3, accuracy: 1e-9)
    }

    func testAShortPauseIsNotSilence() {
        var energies = [Double](repeating: energy(-20), count: 100)
        for k in 20...29 { energies[k] = energy(-70) }
        XCTAssertTrue(silence(energies, integrated: -20).isEmpty)
    }

    func testQuietIsMeasuredAgainstTheFilesOwnLoudness() {
        // A finished mix at −16 LUFS: a music bed at −40 is not silence,
        // room tone at −50 is.
        var bed = [Double](repeating: energy(-16), count: 60)
        for k in 10...49 { bed[k] = energy(-40) }
        XCTAssertTrue(silence(bed, integrated: -16).isEmpty)

        var tone = [Double](repeating: energy(-16), count: 60)
        for k in 10...49 { tone[k] = energy(-50) }
        XCTAssertEqual(silence(tone, integrated: -16).count, 1)
    }

    func testQuietRecordingsStillShowTheirPauses() {
        // A raw recording at −40 LUFS: room tone at −62 is less than 30 LU
        // under it but below −60 LUFS, so it counts; at −58 it does not.
        var quiet = [Double](repeating: energy(-40), count: 60)
        for k in 10...49 { quiet[k] = energy(-62) }
        XCTAssertEqual(silence(quiet, integrated: -40).count, 1)

        var louder = [Double](repeating: energy(-40), count: 60)
        for k in 10...49 { louder[k] = energy(-58) }
        XCTAssertTrue(silence(louder, integrated: -40).isEmpty)
    }

    func testDigitalSilenceAtTheEndIsClosed() {
        var energies = [Double](repeating: energy(-20), count: 60)
        for k in 30..<60 { energies[k] = 0 }
        let found = silence(energies, integrated: -20)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].end, 6.3, accuracy: 1e-9)
    }

    // MARK: - The analyzer

    func testAnalyzerFindsADropoutInA16BitFile() async throws {
        let url = workDir.appendingPathComponent("dropout.wav")
        try TestAudio.write16BitWAV(at: url, seconds: 3) { t in
            (1.5..<1.505).contains(t) ? 0 : 0.3 * Float(sin(2 * .pi * 220 * t))
        }
        let (stats, _) = try await AudioAnalyzer.analyzeWithWaveform(url: url)
        let dropouts = try XCTUnwrap(stats.dropouts)
        XCTAssertEqual(dropouts.stretches.count, 1)
        XCTAssertEqual(dropouts.first ?? -1, 1.5, accuracy: 0.001)
        XCTAssertEqual(stats.silence?.isEmpty, true)
        XCTAssertEqual(stats.clipping?.isEmpty, true)
    }

    func testAnalyzerFindsSilenceBetweenFades() async throws {
        let url = workDir.appendingPathComponent("silence.wav")
        // Tone, faded out over 100 ms to nothing at 2 s, three seconds of
        // digital silence, then faded back in.
        try TestAudio.write16BitWAV(at: url, seconds: 7) { t in
            let gain: Double
            switch t {
            case ..<1.9: gain = 1
            case ..<2.0: gain = (2.0 - t) / 0.1
            case ..<5.0: gain = 0
            case ..<5.1: gain = (t - 5.0) / 0.1
            default: gain = 1
            }
            return Float(gain * 0.3 * sin(2 * .pi * 220 * t))
        }
        let stats = try await AudioAnalyzer.analyze(url: url)
        let silence = try XCTUnwrap(stats.silence)
        XCTAssertEqual(silence.stretches.count, 1)
        XCTAssertEqual(silence.stretches[0].start, 2.0, accuracy: 0.05)
        XCTAssertEqual(silence.stretches[0].end, 5.0, accuracy: 0.05)
        XCTAssertTrue(silence.channels.isEmpty)
        // Faded at both ends, so not a dropout.
        XCTAssertEqual(stats.dropouts?.isEmpty, true)
    }

    // MARK: - What the strip and the list say

    func testAnOutputShowsItsSourcesDropoutsWheneverTheSourceHasAny() throws {
        var left = tone(seconds: 3)
        let right = tone(seconds: 3)
        left.silence(96_000..<96_240)
        let source = try detect([left, right])
        var one = tone(seconds: 3)
        one.silence(24_000..<24_048)
        let ownGap = try detect([one])
        let clean = try detect([tone(seconds: 3)])

        let output = try XCTUnwrap(FileInfoStatsView.dropouts(shown: ownGap, source: source, showingOutput: true))
        XCTAssertTrue(output.fromSource)
        XCTAssertEqual(output.report.stretches.map(\.start), [2.0])

        // An output from the right channel, which has none.
        let fromRight = try XCTUnwrap(FileInfoStatsView.dropouts(shown: ownGap, source: source, showingOutput: true, sourceChannel: 1))
        XCTAssertFalse(fromRight.fromSource)
        XCTAssertEqual(fromRight.report, ownGap)

        XCTAssertNil(FileInfoStatsView.dropouts(shown: clean, source: clean, showingOutput: true))
        XCTAssertNil(FileInfoStatsView.dropouts(shown: clean, source: nil, showingOutput: false))
        XCTAssertEqual(FileInfoStatsView.dropouts(shown: source, source: source, showingOutput: false)?.fromSource, false)
    }

    func testTheRowIconNamesWhatIsWrong() throws {
        var gapped = tone(seconds: 3)
        gapped.silence(96_000..<96_240)
        let dropouts = try detect([gapped])
        let clipping = StretchReport(
            channels: [[AudioStretch(start: 4, end: 5)]],
            stretches: [AudioStretch(start: 4, end: 5), AudioStretch(start: 9, end: 10)],
            duration: 12
        )
        let none = StretchReport(channels: [[]], stretches: [], duration: 12)

        let both = try XCTUnwrap(FileRowView.audioProblems(stats(clipping: clipping, dropouts: dropouts)))
        XCTAssertEqual(both.label, "Clipped and drops out")
        XCTAssertEqual(both.summary, "Clips in 2 places, first at 0:04. Drops out once, at 0:02.")

        let onlyDropouts = try XCTUnwrap(FileRowView.audioProblems(stats(clipping: none, dropouts: dropouts)))
        XCTAssertEqual(onlyDropouts.label, "Drops out")

        XCTAssertNil(FileRowView.audioProblems(stats(clipping: none, dropouts: none)))
        XCTAssertNil(FileRowView.audioProblems(nil))
    }

    func testTheHoverReadoutNamesWhatIsUnderThePointer() {
        let findings = WaveformFindings(
            clipping: StretchReport(channels: [[]], stretches: [AudioStretch(start: 4, end: 5)], duration: 100),
            dropouts: StretchReport(channels: [[]], stretches: [AudioStretch(start: 50, end: 50.005)], duration: 100),
            silence: StretchReport(channels: [], stretches: [AudioStretch(start: 70, end: 77.24), AudioStretch(start: 80, end: 150)], duration: 160)
        )
        XCTAssertEqual(findings.duration, 100)
        XCTAssertEqual(findings.notes(at: 4.5, tolerance: 0.1), ["clipped"])
        // Within a point of a short mark counts.
        XCTAssertEqual(findings.notes(at: 50.08, tolerance: 0.1), ["dropout"])
        XCTAssertEqual(findings.notes(at: 50.2, tolerance: 0.1), [])
        XCTAssertEqual(findings.notes(at: 72, tolerance: 0.1), ["silent for 7.2 s"])
        XCTAssertEqual(findings.notes(at: 100, tolerance: 0.1), ["silent for 1:10"])
        XCTAssertTrue(WaveformFindings().isEmpty)
    }

    // MARK: - Helpers

    /// A 220 Hz tone at −10 dBFS. 220 Hz puts no zero crossing on a sample
    /// past the first, so the only zeros are the ones a test writes.
    private func tone(seconds: Double) -> [Float] {
        (0..<Int(seconds * rate)).map { 0.3 * Float(sin(2 * .pi * 220 * Double($0) / rate)) }
    }

    /// Feeds the detector whole channels, in chunks of `chunkSize` frames or
    /// in one.
    private func detect(_ channels: [[Float]], chunkSize: Int? = nil) throws -> StretchReport {
        var detector = DropoutDetector(channels: channels.count, sampleRate: rate)
        let chunks = chunkSize.map { TestAudio.chunked(channels, size: $0) } ?? [channels]
        for buffer in try TestAudio.buffers(chunks, sampleRate: rate) { detector.consume(buffer) }
        return detector.finish()
    }

    private func energy(_ lufs: Double) -> Double { pow(10, (lufs + 0.691) / 10) }

    private func silence(_ energies: [Double], integrated: Double) -> [AudioStretch] {
        SilenceFinder.stretches(blockEnergies: energies, hopSeconds: 0.1, hopsPerBlock: 4, integrated: integrated)
    }

    private func stats(clipping: StretchReport, dropouts: StretchReport) -> AudioStats {
        AudioStats(rms: -20, peak: -3, crest: 17, lufs: -20, clipping: clipping, dropouts: dropouts)
    }
}

private extension Array where Element == Float {
    mutating func silence(_ range: Range<Int>) {
        for i in range { self[i] = 0 }
    }
}
