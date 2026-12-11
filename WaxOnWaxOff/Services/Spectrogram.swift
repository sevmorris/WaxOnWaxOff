import Accelerate
import AVFoundation
import Foundation

/// The spectrum of a file over time, for the waveform panel's spectrogram:
/// for each channel, the level of each of `bandCount` frequency bands in each
/// of up to `maximumColumns` columns of time.
///
/// It is a short-time Fourier transform (`SpectrogramAnalyzer`): segments of
/// 2048 frames, Hann-windowed, one centred on every 1024th frame. A column
/// holds the mean power of the segments centred in it, so a column of a long
/// file is the spectrum of its whole stretch rather than of one segment
/// picked out of it. The bands are spaced evenly in log frequency from 20 Hz
/// to the file's Nyquist frequency (`SpectrogramBands`). Levels are one byte,
/// in half-dB steps from −120 dBFS (0) to 0 dBFS (240), where a full-scale
/// sine reads 0 dBFS.
///
/// Once zoomed in on a long file, a column is wider than a point, so the view
/// computes the stretch it shows from the file instead (`SpectrogramStretch`),
/// with the same segments and the same arithmetic.
nonisolated struct Spectrogram: Sendable, Equatable {
    /// Frames in a segment. 2048 is 43 ms at 48 kHz, with bins 23 Hz apart.
    static let segmentLength = 2048
    /// Frames from one segment's centre to the next: half a segment, so with
    /// the Hann window every frame counts the same.
    static let hop = 1024
    /// A file holds at most this many columns a channel. Past about 87 s at
    /// 48 kHz, each column holds more than one segment.
    static let maximumColumns = 4096
    static let bandCount = 256
    /// The bottom of the frequency scale.
    static let lowestFrequency = 20.0
    /// The level of a band at 0, the bottom of the colour scale.
    static let floorDecibels: Float = -120
    static let stepsPerDecibel: Float = 2
    /// The level of a band at 0 dBFS, the top of the colour scale.
    static let topLevel = UInt8(-floorDecibels * stepsPerDecibel)
    /// L and R: the waveform draws a lane for the first two channels only,
    /// and so does this.
    static let maximumChannels = 2
    /// The bins of a segment's spectrum, DC to Nyquist.
    static var binCount: Int { segmentLength / 2 + 1 }

    let sampleRate: Double
    /// The file's length in frames, which the timeline spans.
    let frameCount: Int
    let channelCount: Int
    /// Segments each column holds; the last column may hold fewer.
    let segmentsPerColumn: Int
    let columnCount: Int
    /// `levels[channel]` holds `bandCount` levels for each column in turn,
    /// lowest band first.
    let levels: [[UInt8]]
    /// Tells one analysis from another, for the view's image cache.
    let id: UUID

    var duration: TimeInterval {
        sampleRate > 0 ? Double(frameCount) / sampleRate : 0
    }

    /// Frames a column spans: column `c` holds the segments centred on frames
    /// `c × framesPerColumn ..< (c + 1) × framesPerColumn`.
    var framesPerColumn: Int { segmentsPerColumn * Self.hop }

    var bands: SpectrogramBands { SpectrogramBands(sampleRate: sampleRate) }

    /// Segments in a file of `frames` frames: one centred on every hop-th
    /// frame of it.
    static func segmentCount(frames: Int) -> Int {
        max(0, (frames + hop - 1) / hop)
    }

    /// Segments each column holds, so a file of `frames` frames needs at most
    /// `maximumColumns` columns.
    static func segmentsPerColumn(frames: Int, maximumColumns: Int = maximumColumns) -> Int {
        max(1, (segmentCount(frames: frames) + maximumColumns - 1) / max(1, maximumColumns))
    }

    /// What one channel costs, in bytes, for a file of `frames` frames.
    static func bytesPerChannel(frames: Int, maximumColumns: Int = maximumColumns) -> Int {
        let perColumn = segmentsPerColumn(frames: frames, maximumColumns: maximumColumns)
        return (segmentCount(frames: frames) + perColumn - 1) / perColumn * bandCount
    }

    static func decibels(level: UInt8) -> Float {
        Float(level) / stepsPerDecibel + floorDecibels
    }

    /// A level in dBFS as a byte: half-dB steps, held at −120 and at 0.
    static func level(decibels: Float) -> UInt8 {
        guard !decibels.isNaN else { return 0 }
        let steps = ((decibels - floorDecibels) * stepsPerDecibel).rounded()
        return UInt8(min(max(steps, 0), Float(topLevel)))
    }

    /// The level of `band` in `column` of `channel`, or nil outside them.
    func level(channel: Int, column: Int, band: Int) -> UInt8? {
        guard levels.indices.contains(channel), column >= 0, column < columnCount,
              band >= 0, band < Self.bandCount else { return nil }
        return levels[channel][column * Self.bandCount + band]
    }

    /// The column whose stretch holds `frame`, or nil outside the file.
    func column(atFrame frame: Double) -> Int? {
        guard frame >= 0, framesPerColumn > 0 else { return nil }
        let column = Int((frame / Double(framesPerColumn)).rounded(.down))
        return column < columnCount ? column : nil
    }
}

/// The spectrogram's frequency scale: `count` bands spaced evenly in log
/// frequency, from 20 Hz at the bottom to the Nyquist frequency at the top.
nonisolated struct SpectrogramBands: Sendable, Equatable {
    let sampleRate: Double
    let count: Int
    let lowest: Double
    let highest: Double

    init(sampleRate: Double, count: Int = Spectrogram.bandCount) {
        self.sampleRate = sampleRate
        self.count = max(1, count)
        lowest = Spectrogram.lowestFrequency
        highest = max(sampleRate / 2, lowest * 2)
    }

    /// The frequency a fraction of the way up the scale, 0 at the bottom.
    func frequency(atFraction fraction: Double) -> Double {
        lowest * pow(highest / lowest, fraction)
    }

    /// How far up the scale a frequency is, 0 at 20 Hz and 1 at Nyquist.
    func fraction(of frequency: Double) -> Double {
        log(max(frequency, 1e-6) / lowest) / log(highest / lowest)
    }

    /// The band a fraction of the way up the scale, held inside the scale.
    func band(atFraction fraction: Double) -> Int {
        min(count - 1, max(0, Int((fraction * Double(count)).rounded(.down))))
    }

    func band(at frequency: Double) -> Int {
        band(atFraction: fraction(of: frequency))
    }

    /// The bottom edge of band `i`; `edge(count)` is the top of the scale.
    func edge(_ i: Int) -> Double {
        frequency(atFraction: Double(i) / Double(count))
    }

    /// Where a band reads its level from a segment's spectrum, with bin `k`
    /// at `k × sampleRate / segmentLength`. A band holding the centre of one
    /// bin or more takes the loudest of them, so a tone keeps its level
    /// however many bins the band spans. A band between two bins' centres,
    /// as the bands below about 800 Hz are, takes the level between them.
    nonisolated struct Source: Sendable, Equatable {
        /// The first bin, or the bin below.
        let low: Int
        /// The last bin, or the bin above.
        let high: Int
        /// Past `low` towards `high`, for a band between two bins; nil for a
        /// band that holds `low ... high`.
        let fraction: Float?
    }

    func sources(segmentLength: Int = Spectrogram.segmentLength) -> [Source] {
        let binHz = sampleRate / Double(segmentLength)
        let lastBin = segmentLength / 2
        guard binHz > 0 else { return Array(repeating: Source(low: 0, high: 0, fraction: nil), count: count) }
        return (0..<count).map { i in
            let bottom = edge(i) / binHz
            let top = edge(i + 1) / binHz
            // The bins whose centres lie in [bottom, top); the top band also
            // keeps the Nyquist bin, which its edge lands on.
            let first = Int(bottom.rounded(.up))
            var last = Int(top.rounded(.up)) - 1
            if i == count - 1 { last = max(last, lastBin) }
            if first <= min(last, lastBin) {
                return Source(low: min(first, lastBin), high: min(last, lastBin), fraction: nil)
            }
            let centre = min(sqrt(bottom * top), Double(lastBin))
            let low = min(Int(centre.rounded(.down)), lastBin - 1)
            return Source(low: low, high: low + 1, fraction: Float(centre - Double(low)))
        }
    }
}

/// The short-time Fourier transform the spectrogram is made of. It takes the
/// samples of each channel in order and, given where a segment starts, gives
/// the segment's power at bins 0 ... 1024: Hann-windowed, and as a fraction
/// of what a full-scale sine puts in its bin.
///
/// A position counts frames from half a segment before the file starts, so
/// the segment centred on frame `f` of the file starts at position `f`, and
/// the half of the first segment that falls before the file is silence.
nonisolated final class SpectrogramAnalyzer {
    let channels: Int
    private let length = Spectrogram.segmentLength
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private let window: [Float]
    /// Per channel, the samples from `start` on.
    private var buffered: [[Float]]
    private(set) var start: Int
    private var windowed: [Float]
    private var real: [Float]
    private var imag: [Float]
    /// Per channel, the last segment's power, bins 0 ... 1024.
    private(set) var power: [[Float]]

    /// - Parameter origin: the position of the first sample to be appended.
    init(channels: Int, origin: Int) {
        self.channels = max(1, channels)
        log2n = vDSP_Length(log2(Double(length)).rounded())
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        var window = [Float](repeating: 0, count: length)
        // Denormalised: 0.5 − 0.5 cos, which sums to length / 2.
        vDSP_hann_window(&window, vDSP_Length(length), Int32(vDSP_HANN_DENORM))
        self.window = window
        buffered = Array(repeating: [], count: self.channels)
        start = origin
        windowed = [Float](repeating: 0, count: length)
        real = [Float](repeating: 0, count: length / 2)
        imag = [Float](repeating: 0, count: length / 2)
        power = Array(repeating: [Float](repeating: 0, count: length / 2 + 1), count: self.channels)
    }

    nonisolated deinit {
        vDSP_destroy_fftsetup(setup)
    }

    /// The position just past the last sample appended.
    var end: Int { start + (buffered.first?.count ?? 0) }

    /// Appends `count` frames from `offset` of each channel; a channel past
    /// `channelCount` gets silence.
    func append(_ data: UnsafePointer<UnsafeMutablePointer<Float>>, channelCount: Int, offset: Int = 0, count: Int) {
        guard count > 0 else { return }
        for ch in 0..<channels {
            if ch < channelCount {
                buffered[ch].append(contentsOf: UnsafeBufferPointer(start: data[ch] + offset, count: count))
            } else {
                buffered[ch].append(contentsOf: repeatElement(0, count: count))
            }
        }
    }

    func appendSilence(_ count: Int) {
        guard count > 0 else { return }
        for ch in 0..<channels { buffered[ch].append(contentsOf: repeatElement(0, count: count)) }
    }

    /// Whether the segment starting at `position` is all in.
    func canCompute(at position: Int) -> Bool {
        position >= start && position + length <= end
    }

    /// Forgets the samples before `position`.
    func discard(before position: Int) {
        let drop = min(max(0, position - start), buffered.first?.count ?? 0)
        guard drop > 0 else { return }
        for ch in 0..<channels { buffered[ch].removeFirst(drop) }
        start += drop
    }

    /// Computes the power of the segment starting at `position` into `power`.
    func compute(at position: Int) {
        precondition(canCompute(at: position))
        let offset = position - start
        let half = length / 2
        // A full-scale sine centred on a bin comes out of vDSP's real FFT at
        // twice the DFT: 2 × ½ × Σw = length / 2. Its power, divided by
        // (length / 2)², is then 1, or 0 dBFS.
        var scale = 1 / Float(half * half)
        for ch in 0..<channels {
            buffered[ch].withUnsafeBufferPointer { samples in
                vDSP_vmul(samples.baseAddress! + offset, 1, window, 1, &windowed, 1, vDSP_Length(length))
            }
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    windowed.withUnsafeBufferPointer { w in
                        w.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { c in
                            vDSP_ctoz(c, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    power[ch].withUnsafeMutableBufferPointer { p in
                        vDSP_zvmags(&split, 1, p.baseAddress!, 1, vDSP_Length(half))
                        // The real FFT packs DC and Nyquist into bin 0, each
                        // at twice the others' scale.
                        p[0] = r[0] * r[0] / 4
                        p[half] = i[0] * i[0] / 4
                        vDSP_vsmul(p.baseAddress!, 1, &scale, p.baseAddress!, 1, vDSP_Length(half + 1))
                    }
                }
            }
        }
    }
}

/// Adds segments' power into one column at a time and turns each column, when
/// done, into band levels. The analysis pass and a stretch read from the file
/// both go through here, so the same segments make the same levels.
nonisolated struct SpectrogramColumnSum {
    private let channels: Int
    private let sources: [SpectrogramBands.Source]
    private var sums: [[Float]]
    private(set) var count = 0

    init(channels: Int, bands: SpectrogramBands) {
        self.channels = channels
        sources = bands.sources()
        sums = Array(repeating: [Float](repeating: 0, count: Spectrogram.binCount), count: channels)
    }

    mutating func add(_ power: [[Float]]) {
        for ch in 0..<channels {
            power[ch].withUnsafeBufferPointer { p in
                sums[ch].withUnsafeMutableBufferPointer { s in
                    vDSP_vadd(s.baseAddress!, 1, p.baseAddress!, 1, s.baseAddress!, 1, vDSP_Length(Spectrogram.binCount))
                }
            }
        }
        count += 1
    }

    /// Appends the column's band levels to each channel's levels and starts
    /// the next column. A column no segment reached is silence.
    mutating func close(into levels: inout [[UInt8]]) {
        guard count > 0 else {
            for ch in 0..<channels { levels[ch].append(contentsOf: repeatElement(0, count: sources.count)) }
            return
        }
        var mean = 1 / Float(count)
        // 10⁻¹⁴ is −140 dB, below the scale, and keeps log10 off zero.
        var tiny: Float = 1e-14
        var reference: Float = 1
        let n = vDSP_Length(Spectrogram.binCount)
        for ch in 0..<channels {
            sums[ch].withUnsafeMutableBufferPointer { s in
                let p = s.baseAddress!
                vDSP_vsmul(p, 1, &mean, p, 1, n)
                vDSP_vsadd(p, 1, &tiny, p, 1, n)
                vDSP_vdbcon(p, 1, &reference, p, 1, n, 0)
                for source in sources {
                    let decibels: Float
                    if let fraction = source.fraction {
                        decibels = p[source.low] + (p[source.high] - p[source.low]) * fraction
                    } else {
                        var loudest: Float = 0
                        vDSP_maxv(p + source.low, 1, &loudest, vDSP_Length(source.high - source.low + 1))
                        decibels = loudest
                    }
                    levels[ch].append(Spectrogram.level(decibels: decibels))
                }
                s.update(repeating: 0)
            }
        }
        count = 0
    }
}

/// Builds a `Spectrogram` from the analysis pass's chunks.
nonisolated struct SpectrogramBuilder {
    private let sampleRate: Double
    private let totalFrames: Int
    private let channels: Int
    private let segmentsPerColumn: Int
    private let segmentCount: Int
    private let analyzer: SpectrogramAnalyzer
    private var column: SpectrogramColumnSum
    private var levels: [[UInt8]]
    private var next = 0
    private var fed = 0

    init(totalFrames: Int, channels: Int, sampleRate: Double, maximumColumns: Int = Spectrogram.maximumColumns) {
        self.sampleRate = sampleRate
        self.totalFrames = max(0, totalFrames)
        self.channels = min(max(1, channels), Spectrogram.maximumChannels)
        segmentCount = Spectrogram.segmentCount(frames: self.totalFrames)
        segmentsPerColumn = Spectrogram.segmentsPerColumn(frames: self.totalFrames, maximumColumns: maximumColumns)
        analyzer = SpectrogramAnalyzer(channels: self.channels, origin: 0)
        // The first segment is centred on the first frame.
        analyzer.appendSilence(Spectrogram.segmentLength / 2)
        column = SpectrogramColumnSum(channels: self.channels, bands: SpectrogramBands(sampleRate: sampleRate))
        let columns = (segmentCount + segmentsPerColumn - 1) / segmentsPerColumn
        levels = Array(repeating: [], count: self.channels)
        for ch in 0..<self.channels { levels[ch].reserveCapacity(columns * Spectrogram.bandCount) }
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer) throws {
        guard let data = buffer.floatChannelData else {
            throw ProcessingError.analysisError("Could not access channel data")
        }
        let n = min(Int(buffer.frameLength), totalFrames - fed)
        guard n > 0 else { return }
        analyzer.append(data, channelCount: Int(buffer.format.channelCount), count: n)
        fed += n
        drain()
    }

    private mutating func drain() {
        while next < segmentCount, analyzer.canCompute(at: next * Spectrogram.hop) {
            analyzer.compute(at: next * Spectrogram.hop)
            column.add(analyzer.power)
            next += 1
            if next % segmentsPerColumn == 0 || next == segmentCount {
                column.close(into: &levels)
            }
        }
        analyzer.discard(before: next * Spectrogram.hop)
    }

    mutating func finish() -> Spectrogram {
        // What the file did not give up to its length, and the half segment
        // past its end, read as silence.
        if next < segmentCount {
            let needed = (segmentCount - 1) * Spectrogram.hop + Spectrogram.segmentLength
            analyzer.appendSilence(needed - analyzer.end)
            drain()
        }
        return Spectrogram(
            sampleRate: sampleRate,
            frameCount: totalFrames,
            channelCount: channels,
            segmentsPerColumn: segmentsPerColumn,
            columnCount: (segmentCount + segmentsPerColumn - 1) / segmentsPerColumn,
            levels: levels,
            id: UUID()
        )
    }
}

/// A stretch of the spectrogram computed from the file, for a zoom at which
/// the stored columns are wider than a point or two. `columnCount` equal
/// columns span frames `start ..< end` of `url`.
///
/// A column at least a hop wide holds the mean of the segments centred in
/// it, as a stored column does, so a stretch on the stored columns' bounds
/// reads the same as they do. A narrower column takes the one segment centred
/// on its middle, which shows changes the hop would miss, down to the
/// segment's own 43 ms. A column past the end of the file is silence.
nonisolated struct SpectrogramStretch: Sendable, Equatable {
    let url: URL
    let start: Double
    let end: Double
    let columnCount: Int
    let channelCount: Int
    let levels: [[UInt8]]
    let id: UUID

    var framesPerColumn: Double { (end - start) / Double(max(1, columnCount)) }

    /// Whether this stretch holds frames `from ..< to` of `other`, give or
    /// take the rounding of a time to a frame.
    func covers(url other: URL, from: Double, to: Double) -> Bool {
        url == other && from >= start - 0.5 && to <= end + 0.5
    }

    /// The level of `band` at `frame` in `channel`, or nil outside the stretch.
    func level(channel: Int, frame: Double, band: Int) -> UInt8? {
        guard levels.indices.contains(channel), frame >= start, frame < end,
              band >= 0, band < Spectrogram.bandCount else { return nil }
        let column = min(columnCount - 1, Int(((frame - start) / framesPerColumn).rounded(.down)))
        return levels[channel][column * Spectrogram.bandCount + band]
    }

    /// Reads frames from `start` to `end` of the file, a chunk at a time, and
    /// computes `columns` columns. Throws `CancellationError` if the task is
    /// cancelled first.
    static func compute(url: URL, start: Double, end: Double, columns: Int) throws -> SpectrogramStretch {
        try autoreleasepool {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let fileFrames = Int(file.length)
            let channels = min(max(1, Int(format.channelCount)), Spectrogram.maximumChannels)
            let columns = max(1, columns)
            let hop = Spectrogram.hop
            let length = Spectrogram.segmentLength
            let perColumn = (end - start) / Double(columns)
            let grid = perColumn >= Double(hop)
            let segmentCount = Spectrogram.segmentCount(frames: fileFrames)

            // The segments to compute, as their positions and columns, in
            // order. On the hop grid: every segment centred in the stretch.
            // Finer: the one centred on each column's middle.
            let firstSegment = max(0, Int((start / Double(hop)).rounded(.up)))
            let endSegment = min(segmentCount, Int((end / Double(hop)).rounded(.up)))
            let planCount = grid ? max(0, endSegment - firstSegment) : columns
            func segment(_ i: Int) -> (position: Int, column: Int)? {
                if grid {
                    let k = firstSegment + i
                    let column = Int((Double(k * hop) - start) / perColumn)
                    return (k * hop, min(columns - 1, max(0, column)))
                }
                let centre = Int((start + (Double(i) + 0.5) * perColumn).rounded(.down))
                return centre >= 0 && centre < fileFrames ? (centre, i) : nil
            }

            var levels = [[UInt8]](repeating: [], count: channels)
            for ch in 0..<channels { levels[ch].reserveCapacity(columns * Spectrogram.bandCount) }
            var sum = SpectrogramColumnSum(channels: channels, bands: SpectrogramBands(sampleRate: format.sampleRate))
            var column = 0

            let first = (0..<planCount).lazy.compactMap(segment).first
            if let first {
                let analyzer = SpectrogramAnalyzer(channels: channels, origin: first.position)
                // The segment centred on frame f starts half a segment before it.
                var readFrame = first.position - length / 2
                if readFrame < 0 {
                    analyzer.appendSilence(-readFrame)
                    readFrame = 0
                }
                let chunk: AVAudioFrameCount = 32768
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
                    throw ProcessingError.analysisError("Could not create audio buffer")
                }
                if readFrame < fileFrames { file.framePosition = AVAudioFramePosition(readFrame) }
                for i in 0..<planCount {
                    guard let (position, target) = segment(i) else { continue }
                    while !analyzer.canCompute(at: position) {
                        if Task.isCancelled { throw CancellationError() }
                        analyzer.discard(before: position)
                        if readFrame < fileFrames {
                            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int(chunk), fileFrames - readFrame)))
                            let n = Int(buffer.frameLength)
                            guard n > 0, let data = buffer.floatChannelData else {
                                readFrame = fileFrames
                                continue
                            }
                            analyzer.append(data, channelCount: Int(format.channelCount), count: n)
                            readFrame += n
                        } else {
                            analyzer.appendSilence(position + length - analyzer.end)
                        }
                    }
                    analyzer.compute(at: position)
                    while column < target {
                        sum.close(into: &levels)
                        column += 1
                    }
                    sum.add(analyzer.power)
                }
            }
            while column < columns {
                sum.close(into: &levels)
                column += 1
            }
            return SpectrogramStretch(
                url: url,
                start: start,
                end: end,
                columnCount: columns,
                channelCount: channels,
                levels: levels,
                id: UUID()
            )
        }
    }
}
