import XCTest
import AVFoundation
@testable import WaxOnWaxOff

/// The spectrogram: where a tone lands and at what level, the cap on what a
/// long file keeps, the stretch read from the file for a close zoom, and the
/// scale, colours and readout the view draws it with.
final class SpectrogramTests: XCTestCase {

    private var workDir: URL!
    private let rate = 48_000.0

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-spectrogram-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    /// Feeds `frames` frames of `signal(channel, frame)` to a builder in
    /// chunks of `chunk`, as the analysis pass does.
    private func spectrogram(
        frames: Int,
        channels: Int = 1,
        sampleRate: Double = 48_000,
        chunk: Int = 32_768,
        maximumColumns: Int = Spectrogram.maximumColumns,
        signal: (Int, Int) -> Float
    ) throws -> Spectrogram {
        var builder = SpectrogramBuilder(totalFrames: frames, channels: channels, sampleRate: sampleRate, maximumColumns: maximumColumns)
        // Past two channels a format needs a layout.
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | AudioChannelLayoutTag(channels)))
        let format = channels > 2
            ? AVAudioFormat(standardFormatWithSampleRate: sampleRate, channelLayout: layout)
            : try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk)))
        let data = try XCTUnwrap(buffer.floatChannelData)
        var done = 0
        while done < frames {
            let n = min(chunk, frames - done)
            for ch in 0..<channels {
                for i in 0..<n { data[ch][i] = signal(ch, done + i) }
            }
            buffer.frameLength = AVAudioFrameCount(n)
            try builder.consume(buffer)
            done += n
        }
        return builder.finish()
    }

    private func sine(frequency: Double, amplitude: Float, sampleRate: Double = 48_000) -> (Int) -> Float {
        { i in amplitude * Float(sin(2 * .pi * frequency * Double(i) / sampleRate)) }
    }

    /// The decibels of each band of a column.
    private func column(_ s: Spectrogram, channel: Int = 0, _ c: Int) -> [Float] {
        (0..<Spectrogram.bandCount).map { Spectrogram.decibels(level: s.level(channel: channel, column: c, band: $0)!) }
    }

    /// A 32-bit float WAV of `channels`, so a file reads back the very
    /// samples written.
    private func writeWAV(_ name: String, channels: [[Float]], sampleRate: Double = 48_000) throws -> URL {
        let url = workDir.appendingPathComponent(name)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = channels[0].count
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(frames)))
        buffer.frameLength = AVAudioFrameCount(frames)
        let data = try XCTUnwrap(buffer.floatChannelData)
        for (ch, samples) in channels.enumerated() {
            for (i, x) in samples.enumerated() { data[ch][i] = x }
        }
        try file.write(from: buffer)
        return url
    }

    /// The file's own chunks through a builder, as the analysis pass reads it.
    private func spectrogram(of url: URL, maximumColumns: Int = Spectrogram.maximumColumns) throws -> Spectrogram {
        let file = try AVAudioFile(forReading: url)
        var builder = SpectrogramBuilder(
            totalFrames: Int(file.length),
            channels: Int(file.processingFormat.channelCount),
            sampleRate: file.processingFormat.sampleRate,
            maximumColumns: maximumColumns
        )
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 32_768))
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try builder.consume(buffer)
        }
        return builder.finish()
    }

    /// Noise and a sweep, so neighbouring columns and bands all differ.
    /// Written one typed step at a time: Xcode 26.3's compiler gives up
    /// type-checking it as one closure expression.
    private func busySignal(frames: Int, seed: UInt64) -> [Float] {
        var state = seed
        var samples = [Float]()
        samples.reserveCapacity(frames)
        for i in 0..<frames {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let noise: Float = Float(Int64(bitPattern: state >> 1) % 20_000) / 200_000
            let t: Double = Double(i) / rate
            let phase: Double = 2 * Double.pi * (100 * t + 400 * t * t)
            let sweep: Float = 0.4 * Float(sin(phase))
            samples.append(noise + sweep)
        }
        return samples
    }

    // MARK: - Levels

    func testASineOnABinReadsItsLevelInItsBand() throws {
        // Bin 43 of a 2048-point FFT at 48 kHz.
        let frequency = 43 * rate / Double(Spectrogram.segmentLength)
        let s = try spectrogram(frames: Int(rate) * 2, signal: { _, i in self.sine(frequency: frequency, amplitude: 0.5)(i) })
        XCTAssertEqual(s.segmentsPerColumn, 1)
        XCTAssertEqual(s.columnCount, Spectrogram.segmentCount(frames: Int(rate) * 2))
        let band = s.bands.band(at: frequency)
        for c in [20, 47, 80] {
            let levels = column(s, c)
            XCTAssertEqual(levels[band], -6.02, accuracy: 0.5, "column \(c)")
            XCTAssertEqual(levels.indices.max { levels[$0] < levels[$1] }, band, "column \(c)")
            // An octave or more away, nothing: a tone on a bin leaks nowhere
            // through the Hann window.
            XCTAssertLessThan(levels[s.bands.band(at: frequency / 2)], -100, "column \(c)")
            XCTAssertLessThan(levels[s.bands.band(at: frequency * 2)], -100, "column \(c)")
        }
    }

    func testASineBetweenBinsReadsWithinTheWindowsScallopingLoss() throws {
        for frequency in [62.0, 3_000.0, 10_000.0, 17_500.0] {
            let s = try spectrogram(frames: Int(rate), signal: { _, i in self.sine(frequency: frequency, amplitude: 0.25)(i) })
            let levels = column(s, 23)
            let loudest = try XCTUnwrap(levels.indices.max { levels[$0] < levels[$1] })
            // The loudest band holds the tone's nearest bin, within half a
            // bin of it; a band can be wider than that, high up.
            let bands = s.bands
            let binHz = rate / Double(Spectrogram.segmentLength)
            XCTAssertLessThanOrEqual(bands.edge(loudest), frequency + binHz / 2, "\(frequency) Hz")
            XCTAssertGreaterThanOrEqual(bands.edge(loudest + 1), frequency - binHz / 2, "\(frequency) Hz")
            // −12 dBFS, less at most the Hann window's 1.42 dB between bins.
            XCTAssertEqual(levels[loudest], -12.04, accuracy: 1.5, "\(frequency) Hz")
        }
    }

    func testEachChannelHasItsOwnLane() throws {
        let s = try spectrogram(frames: Int(rate), channels: 2, signal: { ch, i in
            self.sine(frequency: ch == 0 ? 1_000 : 5_000, amplitude: 0.5)(i)
        })
        XCTAssertEqual(s.channelCount, 2)
        let left = column(s, channel: 0, 20)
        let right = column(s, channel: 1, 20)
        XCTAssertEqual(left.indices.max { left[$0] < left[$1] }.map { abs($0 - s.bands.band(at: 1_000)) <= 1 }, true)
        XCTAssertEqual(right.indices.max { right[$0] < right[$1] }.map { abs($0 - s.bands.band(at: 5_000)) <= 1 }, true)
        XCTAssertLessThan(left[s.bands.band(at: 5_000)], -60)
        XCTAssertLessThan(right[s.bands.band(at: 1_000)], -60)
    }

    func testMoreThanTwoChannelsKeepsLAndR() throws {
        let s = try spectrogram(frames: 10_000, channels: 6, signal: { _, _ in 0 })
        XCTAssertEqual(s.channelCount, 2)
        XCTAssertEqual(s.levels.count, 2)
    }

    func testAToneLandsInTheColumnsOfItsTime() throws {
        // Silence for the first second, then 2 kHz.
        let s = try spectrogram(frames: Int(rate) * 2, signal: { _, i in
            i < Int(self.rate) ? 0 : self.sine(frequency: 2_000, amplitude: 0.5)(i)
        })
        let band = s.bands.band(at: 2_000)
        let onset = try XCTUnwrap(s.column(atFrame: rate))
        // A segment reaches half its length either side of its centre.
        let reach = Spectrogram.segmentLength / 2 / s.framesPerColumn + 1
        for c in 0..<(onset - reach) {
            XCTAssertEqual(s.level(channel: 0, column: c, band: band), 0, "column \(c)")
        }
        for c in (onset + reach)..<(s.columnCount - reach) {
            XCTAssertEqual(Spectrogram.decibels(level: s.level(channel: 0, column: c, band: band)!), -6.02, accuracy: 2, "column \(c)")
        }
    }

    func testTheChunkSizeMakesNoDifference() throws {
        let samples = busySignal(frames: 70_000, seed: 3)
        let a = try spectrogram(frames: samples.count, chunk: 32_768, signal: { _, i in samples[i] })
        let b = try spectrogram(frames: samples.count, chunk: 777, signal: { _, i in samples[i] })
        XCTAssertEqual(a.levels, b.levels)
    }

    func testLevelsAreHalfDecibelStepsFromMinus120To0() {
        XCTAssertEqual(Spectrogram.topLevel, 240)
        XCTAssertEqual(Spectrogram.level(decibels: 0), 240)
        XCTAssertEqual(Spectrogram.level(decibels: 3), 240)
        XCTAssertEqual(Spectrogram.level(decibels: -6.02), 228)
        XCTAssertEqual(Spectrogram.level(decibels: -120), 0)
        XCTAssertEqual(Spectrogram.level(decibels: -200), 0)
        XCTAssertEqual(Spectrogram.level(decibels: -.infinity), 0)
        XCTAssertEqual(Spectrogram.level(decibels: .nan), 0)
        XCTAssertEqual(Spectrogram.decibels(level: 228), -6)
        XCTAssertEqual(Spectrogram.decibels(level: 0), -120)
    }

    // MARK: - Size

    func testALongFileKeepsAtMostTheCap() throws {
        // Two hours at 48 kHz: 337,500 segments, 83 to a column.
        let twoHours = 2 * 3_600 * 48_000
        XCTAssertEqual(Spectrogram.segmentCount(frames: twoHours), 337_500)
        XCTAssertEqual(Spectrogram.segmentsPerColumn(frames: twoHours), 83)
        XCTAssertEqual(Spectrogram.bytesPerChannel(frames: twoHours), 4_067 * 256)
        // Even ten hours at 192 kHz.
        let long = 10 * 3_600 * 192_000
        XCTAssertLessThanOrEqual(Spectrogram.bytesPerChannel(frames: long), Spectrogram.maximumColumns * Spectrogram.bandCount)
        // A short file keeps every segment.
        XCTAssertEqual(Spectrogram.segmentsPerColumn(frames: 48_000 * 60), 1)

        // Through the builder: 20 minutes at 8 kHz is 9,375 segments, so
        // three to a column.
        let frames = 20 * 60 * 8_000
        let s = try spectrogram(frames: frames, sampleRate: 8_000, signal: { _, i in Float((i * 7919) % 1_000) / 2_000 - 0.25 })
        XCTAssertEqual(s.segmentsPerColumn, 3)
        XCTAssertEqual(s.columnCount, 3_125)
        XCTAssertLessThanOrEqual(s.columnCount, Spectrogram.maximumColumns)
        XCTAssertEqual(s.levels[0].count, s.columnCount * Spectrogram.bandCount)
        XCTAssertEqual(s.duration, 1_200, accuracy: 1e-9)
    }

    func testALowerCapMakesWiderColumns() throws {
        let s = try spectrogram(frames: 480_000, maximumColumns: 64, signal: { _, i in Float(i % 100) / 400 })
        // 469 segments, 8 to a column.
        XCTAssertEqual(s.segmentsPerColumn, 8)
        XCTAssertEqual(s.columnCount, 59)
        XCTAssertEqual(s.framesPerColumn, 8 * Spectrogram.hop)
        XCTAssertEqual(s.levels[0].count, 59 * Spectrogram.bandCount)
    }

    // MARK: - Stretches read from the file

    func testAStretchOnTheStoredColumnsReadsTheSameLevels() throws {
        let frames = Int(rate) * 12
        let url = try writeWAV("busy.wav", channels: [busySignal(frames: frames, seed: 1), busySignal(frames: frames, seed: 2)])
        // 563 segments, 12 to a column with a cap of 50.
        let stored = try spectrogram(of: url, maximumColumns: 50)
        XCTAssertEqual(stored.segmentsPerColumn, 12)
        XCTAssertEqual(stored.channelCount, 2)
        let perColumn = Double(stored.framesPerColumn)
        let stretch = try SpectrogramStretch.compute(url: url, start: 10 * perColumn, end: 30 * perColumn, columns: 20)
        XCTAssertEqual(stretch.columnCount, 20)
        let bands = Spectrogram.bandCount
        for ch in 0..<2 {
            XCTAssertEqual(Array(stretch.levels[ch]), Array(stored.levels[ch][(10 * bands)..<(30 * bands)]), "channel \(ch)")
        }
        // Up to the end of the file, whose last column holds fewer segments.
        let last = stored.columnCount
        let tail = try SpectrogramStretch.compute(url: url, start: Double(last - 3) * perColumn, end: Double(last) * perColumn, columns: 3)
        XCTAssertEqual(tail.levels[0], Array(stored.levels[0][((last - 3) * bands)...]))
    }

    func testTheAnalysisPassKeepsTheSpectrogram() async throws {
        let frames = Int(rate) * 6
        let url = try writeWAV("tone.wav", channels: [(0..<frames).map(sine(frequency: 440, amplitude: 0.5))])
        let (_, waveform) = try await AudioAnalyzer.analyzeWithWaveform(url: url)
        let s = try XCTUnwrap(waveform.spectrogram)
        XCTAssertEqual(s.frameCount, frames)
        XCTAssertEqual(s.sampleRate, rate)
        XCTAssertEqual(s.channelCount, 1)
        // Every segment its own column, so a stretch one column a hop is the
        // stored columns.
        let stretch = try SpectrogramStretch.compute(url: url, start: 100 * 1_024, end: 200 * 1_024, columns: 100)
        XCTAssertEqual(stretch.levels[0], Array(s.levels[0][(100 * Spectrogram.bandCount)..<(200 * Spectrogram.bandCount)]))
        let levels = column(s, 120)
        let loudest = try XCTUnwrap(levels.indices.max { levels[$0] < levels[$1] })
        XCTAssertLessThanOrEqual(abs(loudest - s.bands.band(at: 440)), 1)
    }

    func testANarrowColumnTakesTheSegmentCentredOnIt() throws {
        let frames = Int(rate) * 4
        let url = try writeWAV("fine.wav", channels: [busySignal(frames: frames, seed: 9)])
        let stored = try spectrogram(of: url)
        XCTAssertEqual(stored.segmentsPerColumn, 1)
        // Half-hop columns, the first centred on segment 100.
        let start = 100 * 1_024.0 - 256
        let stretch = try SpectrogramStretch.compute(url: url, start: start, end: start + 512 * 8, columns: 8)
        let bands = Spectrogram.bandCount
        for (c, segment) in [(0, 100), (2, 101), (4, 102), (6, 103)] {
            XCTAssertEqual(
                Array(stretch.levels[0][(c * bands)..<((c + 1) * bands)]),
                Array(stored.levels[0][(segment * bands)..<((segment + 1) * bands)]),
                "column \(c)"
            )
        }
        // Between them, other segments: the sweep has moved on.
        XCTAssertNotEqual(Array(stretch.levels[0][(1 * bands)..<(2 * bands)]), Array(stretch.levels[0][0..<bands]))
    }

    func testAStretchPastTheFileIsSilence() throws {
        let url = try writeWAV("short.wav", channels: [busySignal(frames: 20_000, seed: 4)])
        let stretch = try SpectrogramStretch.compute(url: url, start: 0, end: 60_000, columns: 30)
        // Columns of 2,000 frames: the file ends in column 10.
        XCTAssertTrue(stretch.levels[0][(12 * Spectrogram.bandCount)...].allSatisfy { $0 == 0 })
        XCTAssertTrue(stretch.levels[0][0..<Spectrogram.bandCount].contains { $0 > 0 })
    }

    func testAStretchStopsWhenItsTaskIsCancelled() async throws {
        let url = try writeWAV("cancel.wav", channels: [busySignal(frames: Int(rate) * 4, seed: 5)])
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try SpectrogramStretch.compute(url: url, start: 0, end: 4 * 48_000, columns: 100)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled read finished")
        } catch is CancellationError {}
    }

    // MARK: - When the view reads a stretch

    /// A spectrogram of `frames` frames at 48 kHz, its levels left empty.
    private func layout(frames: Int) -> Spectrogram {
        let perColumn = Spectrogram.segmentsPerColumn(frames: frames)
        return Spectrogram(
            sampleRate: rate,
            frameCount: frames,
            channelCount: 1,
            segmentsPerColumn: perColumn,
            columnCount: (Spectrogram.segmentCount(frames: frames) + perColumn - 1) / perColumn,
            levels: [[]],
            id: UUID()
        )
    }

    private func stretch(for request: SpectrogramStretch.Request) -> SpectrogramStretch {
        SpectrogramStretch(url: request.url, start: request.start, end: request.end, columnCount: request.columns, channelCount: 1, levels: [[]], id: UUID())
    }

    func testTheStoredColumnsDoUntilEachIsWiderThanTwoPoints() {
        let s = layout(frames: 2 * 3_600 * 48_000)
        let url = workDir.appendingPathComponent("long.wav")
        // 4,067 columns across 1,000 points, and a third of the file, 1,355
        // of them, across 2,000.
        XCTAssertNil(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 0, span: 7_200), width: 1_000, current: nil))
        XCTAssertNil(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 600, span: 2_400), width: 2_000, current: nil))
        // A fifth is 813 columns, under one for every two of 2,000 points.
        XCTAssertNotNil(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 600, span: 1_440), width: 2_000, current: nil))
        // Ten minutes is 339 columns: under one for every two of 1,000 points.
        let request = SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 600, span: 600), width: 1_000, current: nil)
        XCTAssertNotNil(request)
    }

    func testARequestCoversTheWindowAndHalfAWindowEitherSide() throws {
        let s = layout(frames: 2 * 3_600 * 48_000)
        let url = workDir.appendingPathComponent("long.wav")
        let window = TimeWindow(start: 1_000, span: 60)
        let request = try XCTUnwrap(SpectrogramStretch.request(url: url, spectrogram: s, window: window, width: 1_000, current: nil))
        XCTAssertLessThanOrEqual(request.start, (1_000 - 30) * rate)
        XCTAssertGreaterThanOrEqual(request.end, (1_060 + 30) * rate)
        let perPoint = 60 * rate / 1_000
        XCTAssertEqual((request.end - request.start) / Double(request.columns), perPoint / 1.5, accuracy: perPoint * 0.01)

        // Once read, it fits, and a short pan or a little zoom needs no other.
        let read = stretch(for: request)
        XCTAssertTrue(read.fits(url: url, spectrogram: s, window: window, width: 1_000))
        XCTAssertNil(SpectrogramStretch.request(url: url, spectrogram: s, window: window, width: 1_000, current: read))
        XCTAssertNil(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 1_020, span: 60), width: 1_000, current: read))
        XCTAssertNil(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 1_010, span: 45), width: 1_000, current: read))
        // Zoomed in twice as far, its columns are wider than a point, so a
        // finer one is read; until it is in, this one still beats the stored
        // columns.
        let closer = TimeWindow(start: 1_015, span: 30)
        XCTAssertNotNil(SpectrogramStretch.request(url: url, spectrogram: s, window: closer, width: 1_000, current: read))
        XCTAssertFalse(read.fits(url: url, spectrogram: s, window: closer, width: 1_000))
        XCTAssertTrue(read.isFiner(url: url, spectrogram: s, window: closer))
        // Panned out of it.
        let elsewhere = TimeWindow(start: 1_100, span: 60)
        XCTAssertNotNil(SpectrogramStretch.request(url: url, spectrogram: s, window: elsewhere, width: 1_000, current: read))
        XCTAssertFalse(read.isFiner(url: url, spectrogram: s, window: elsewhere))
        // Another file.
        XCTAssertFalse(read.fits(url: workDir.appendingPathComponent("other.wav"), spectrogram: s, window: window, width: 1_000))
    }

    func testARequestStaysInsideTheFile() throws {
        let s = layout(frames: 30 * 48_000)
        let url = workDir.appendingPathComponent("short.wav")
        // A short file's columns are a hop wide: 1,407 across 1,500 points is
        // under one a point, so even the whole file reads a stretch.
        let whole = try XCTUnwrap(SpectrogramStretch.request(url: url, spectrogram: s, window: TimeWindow(start: 0, span: 30), width: 3_000, current: nil))
        XCTAssertEqual(whole.start, 0)
        XCTAssertEqual(whole.end, Double(s.frameCount))
        XCTAssertTrue(stretch(for: whole).fits(url: url, spectrogram: s, window: TimeWindow(start: 0, span: 30), width: 3_000))
    }

    // MARK: - Scale, colours and readout

    func testTheBandsRunFrom20HzToNyquistInLogSteps() {
        let bands = SpectrogramBands(sampleRate: rate)
        XCTAssertEqual(bands.count, 256)
        XCTAssertEqual(bands.edge(0), 20, accuracy: 1e-9)
        XCTAssertEqual(bands.edge(256), 24_000, accuracy: 1e-6)
        XCTAssertEqual(bands.frequency(atFraction: 0.5), (20 * 24_000.0).squareRoot(), accuracy: 1e-6)
        XCTAssertEqual(bands.band(at: 20), 0)
        XCTAssertEqual(bands.band(at: 24_000), 255)
        XCTAssertEqual(bands.band(at: 5), 0)
        XCTAssertEqual(bands.band(at: 96_000), 255)
        // Each band the same ratio wide.
        let ratio = bands.edge(1) / bands.edge(0)
        XCTAssertEqual(bands.edge(201) / bands.edge(200), ratio, accuracy: 1e-9)

        let sources = bands.sources()
        XCTAssertEqual(sources.count, 256)
        // Low bands are narrower than a bin, and take the level between two.
        XCTAssertNotNil(sources[0].fraction)
        XCTAssertEqual(sources[0].high, sources[0].low + 1)
        // High ones span many, and the top one keeps the Nyquist bin.
        XCTAssertNil(sources[255].fraction)
        XCTAssertGreaterThan(sources[255].high - sources[255].low, 5)
        XCTAssertEqual(sources[255].high, 1_024)
        // Every bin from 20 Hz up is the loudest-of for the band it is in.
        let held = Set(sources.filter { $0.fraction == nil }.flatMap { $0.low...$0.high })
        XCTAssertTrue(Set(1...1_024).isSubset(of: held))
    }

    func testTheScaleLabelsTheDecadesFirst() {
        let bands = SpectrogramBands(sampleRate: rate)
        let ticks = FrequencyScale.ticks(bands: bands, height: 100)
        let frequencies = ticks.map(\.frequency)
        XCTAssertTrue([100, 1_000, 10_000].allSatisfy(frequencies.contains))
        for (a, b) in zip(ticks, ticks.dropFirst()) {
            XCTAssertGreaterThanOrEqual(abs(a.y - b.y), 12)
        }
        XCTAssertTrue(ticks.allSatisfy { $0.y >= 6 && $0.y <= 94 })
        // Up the lane as the frequency rises.
        XCTAssertEqual(ticks.map(\.y), ticks.map(\.y).sorted(by: >))
        // A short lane has room for fewer.
        XCTAssertLessThan(FrequencyScale.ticks(bands: bands, height: 40).count, ticks.count)
        XCTAssertEqual(FrequencyScale.label(100), "100")
        XCTAssertEqual(FrequencyScale.label(1_000), "1k")
        XCTAssertEqual(FrequencyScale.label(20_000), "20k")
        XCTAssertEqual(FrequencyScale.label(50), "50")
    }

    func testTheColoursGetBrighterWithTheLevel() {
        let table = SpectrogramColors.table
        XCTAssertEqual(table.count, Int(Spectrogram.topLevel) + 1)
        func luminance(_ pixel: UInt32) -> Double {
            func linear(_ byte: UInt32) -> Double {
                let v = Double(byte & 0xFF) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(pixel) + 0.7152 * linear(pixel >> 8) + 0.0722 * linear(pixel >> 16)
        }
        let lightness = table.map(luminance)
        for i in 1..<lightness.count {
            XCTAssertGreaterThanOrEqual(lightness[i], lightness[i - 1] - 1e-4, "level \(i)")
        }
        XCTAssertLessThan(lightness.first!, 0.01)
        XCTAssertGreaterThan(lightness.last!, 0.8)
    }

    func testTheImageHasTheHighestBandOnTop() throws {
        var levels = [UInt8](repeating: 0, count: 3 * Spectrogram.bandCount)
        // Column 1, the top band, at full level.
        levels[1 * Spectrogram.bandCount + Spectrogram.bandCount - 1] = Spectrogram.topLevel
        let image = try XCTUnwrap(SpectrogramColors.image(levels: levels, columns: 3))
        XCTAssertEqual(image.width, 3)
        XCTAssertEqual(image.height, Spectrogram.bandCount)
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let pixels = data.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        XCTAssertEqual(pixels[1], SpectrogramColors.table[Int(Spectrogram.topLevel)])
        XCTAssertEqual(pixels[0], SpectrogramColors.table[0])
        XCTAssertEqual(pixels[3 * (Spectrogram.bandCount - 1) + 1], SpectrogramColors.table[0])
    }

    func testTheReadoutGivesTheFrequencyAndLevelUnderThePointer() throws {
        let s = try spectrogram(frames: Int(rate) * 2, channels: 2, signal: { ch, i in
            self.sine(frequency: ch == 0 ? 1_000 : 5_000, amplitude: 0.5)(i)
        })
        let probe = SpectrogramProbe(spectrogram: s, stretch: nil)
        XCTAssertEqual(probe.lanes, 2)
        // A 203 pt overlay: lanes of 100 round a 3 pt gap. 1 kHz in the top
        // lane is this far down it.
        let bands = s.bands
        let y = (1 - bands.fraction(of: 1_000)) * 100
        let reading = try XCTUnwrap(probe.reading(time: 1, y: y, height: 203))
        XCTAssertTrue(reading.hasPrefix("1.00 kHz"), reading)
        XCTAssertTrue(reading.hasSuffix("dBFS"), reading)
        let level = try XCTUnwrap(Float(reading.split(separator: " ").dropLast().last ?? ""))
        XCTAssertEqual(level, -6, accuracy: 1.5)
        // The same height in the bottom lane: R has nothing at 1 kHz.
        let below = try XCTUnwrap(probe.reading(time: 1, y: y + 103, height: 203))
        XCTAssertTrue(below.hasPrefix("1.00 kHz"), below)
        XCTAssertFalse(below.contains("-6."), below)
        XCTAssertEqual(SpectrogramProbe.frequencyText(62.4), "62 Hz")
        XCTAssertEqual(SpectrogramProbe.frequencyText(12_345), "12.3 kHz")
    }

    func testTheDisplayIsStoredByName() {
        // These are what defaults keeps; renaming one forgets the choice.
        XCTAssertEqual(WaveformDisplay.storageKey, "waveformDisplay")
        XCTAssertEqual(WaveformDisplay.waveform.rawValue, "waveform")
        XCTAssertEqual(WaveformDisplay.spectrogram.rawValue, "spectrogram")
    }
}
