import Accelerate
import AVFoundation
import Foundation

/// The waveform at a finer grain than the overview's 500 buckets, so the
/// waveform can zoom in: for each channel, the lowest and the highest sample
/// of every `framesPerBin` frames. Kept as signed pairs, not a magnitude, so a
/// zoomed view shows which rail a clip sits on and where a gap drops to zero.
///
/// The values are 16-bit (sample × 32767), which is finer than a screen can
/// show and halves the memory of floats. Each level above the first halves
/// the one below, so drawing reads only a few bins for each column at any
/// zoom. Closer than one bin to a point, the view reads the samples from the
/// file instead (`WaveformSamples`).
nonisolated struct WaveformDetail: Sendable, Equatable {
    let sampleRate: Double
    /// The file's length in frames, which the timeline spans.
    let frameCount: Int
    let channelCount: Int
    /// Frames each bin of the first level holds. Level `k` holds
    /// `framesPerBin << k`.
    let framesPerBin: Int
    /// `levels[k][channel]` is that channel's bins at level `k`, as
    /// interleaved (low, high) pairs.
    let levels: [[[Int16]]]

    /// The finest grain: 512 frames is 11 ms at 44.1 kHz. A view zoomed
    /// closer than one bin per point reads samples from the file instead.
    static let baseFramesPerBin = 512
    /// The first level holds at most this many bins a channel, so a long
    /// recording costs at most 4 MB a channel: past about three hours at
    /// 48 kHz, each bin holds more frames.
    static let maximumBins = 1 << 20
    /// No level coarser than this many bins.
    static let coarsestBins = 256

    var duration: TimeInterval {
        sampleRate > 0 ? Double(frameCount) / sampleRate : 0
    }

    static func framesPerBin(totalFrames: Int) -> Int {
        max(baseFramesPerBin, (totalFrames + maximumBins - 1) / maximumBins)
    }

    /// Each column's lowest and highest sample, from -1 to 1, for `count`
    /// equal columns spanning frames `start ..< end` of `channel`. Reads the
    /// coarsest level with at least one bin a column. A column wholly outside
    /// the file is (0, 0).
    func columns(channel: Int, start: Double, end: Double, count: Int) -> (low: [Float], high: [Float]) {
        guard count > 0, end > start, levels.indices.contains(0),
              levels[0].indices.contains(channel) else {
            return ([Float](repeating: 0, count: max(0, count)), [Float](repeating: 0, count: max(0, count)))
        }
        let framesPerColumn = (end - start) / Double(count)
        var level = 0
        while level + 1 < levels.count, Double(framesPerBin << (level + 1)) <= framesPerColumn {
            level += 1
        }
        let bins = levels[level][channel]
        let binCount = bins.count / 2
        let binFrames = Double(framesPerBin << level)
        var low = [Float](repeating: 0, count: count)
        var high = [Float](repeating: 0, count: count)
        let scale = 1 / Float(Int16.max)
        bins.withUnsafeBufferPointer { b in
            for c in 0..<count {
                let f0 = start + Double(c) * framesPerColumn
                let f1 = f0 + framesPerColumn
                var b0 = Int((f0 / binFrames).rounded(.down))
                var b1 = Int((f1 / binFrames).rounded(.up))
                b0 = max(0, b0)
                b1 = min(binCount, max(b1, b0 + 1))
                guard b0 < b1 else { continue }
                var lo = Int16.max
                var hi = Int16.min
                for i in b0..<b1 {
                    lo = min(lo, b[2 * i])
                    hi = max(hi, b[2 * i + 1])
                }
                low[c] = Float(lo) * scale
                high[c] = Float(hi) * scale
            }
        }
        return (low, high)
    }
}

/// Builds a `WaveformDetail` from the analysis pass's chunks.
nonisolated struct WaveformDetailBuilder {
    private let channels: Int
    private let totalFrames: Int
    private let sampleRate: Double
    let framesPerBin: Int
    private let binCount: Int
    private var bins: [[Int16]]
    private var frame = 0

    init(totalFrames: Int, channels: Int, sampleRate: Double) {
        self.channels = max(1, channels)
        self.totalFrames = max(0, totalFrames)
        self.sampleRate = sampleRate
        framesPerBin = WaveformDetail.framesPerBin(totalFrames: self.totalFrames)
        binCount = (self.totalFrames + framesPerBin - 1) / framesPerBin
        // Low starts at its highest and high at its lowest, so the first
        // sample sets both; a bin no sample reaches is zeroed in finish().
        var empty = [Int16](repeating: 0, count: 2 * binCount)
        for i in 0..<binCount {
            empty[2 * i] = .max
            empty[2 * i + 1] = .min
        }
        bins = Array(repeating: empty, count: self.channels)
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer) throws {
        guard let data = buffer.floatChannelData else {
            throw ProcessingError.analysisError("Could not access channel data")
        }
        let n = Int(buffer.frameLength)
        let bufferChannels = min(channels, Int(buffer.format.channelCount))
        var offset = 0
        while offset < n {
            let bin = (frame + offset) / framesPerBin
            guard bin < binCount else { break }
            let seg = min(n - offset, (bin + 1) * framesPerBin - (frame + offset))
            for ch in 0..<bufferChannels {
                var lo: Float = 0
                var hi: Float = 0
                vDSP_minv(data[ch] + offset, 1, &lo, vDSP_Length(seg))
                vDSP_maxv(data[ch] + offset, 1, &hi, vDSP_Length(seg))
                bins[ch][2 * bin] = min(bins[ch][2 * bin], Self.quantize(lo))
                bins[ch][2 * bin + 1] = max(bins[ch][2 * bin + 1], Self.quantize(hi))
            }
            offset += seg
        }
        frame += n
    }

    /// A sample as a signed 16-bit value; past full scale is held at it.
    static func quantize(_ x: Float) -> Int16 {
        guard x.isFinite else { return 0 }
        return Int16(clamping: Int((x * Float(Int16.max)).rounded()))
    }

    func finish() -> WaveformDetail {
        var first = bins
        for ch in first.indices {
            for i in 0..<binCount where first[ch][2 * i] > first[ch][2 * i + 1] {
                first[ch][2 * i] = 0
                first[ch][2 * i + 1] = 0
            }
        }
        var levels = [first]
        while let last = levels.last, (last.first?.count ?? 0) / 2 > WaveformDetail.coarsestBins {
            levels.append(last.map(Self.halve))
        }
        return WaveformDetail(
            sampleRate: sampleRate,
            frameCount: totalFrames,
            channelCount: channels,
            framesPerBin: framesPerBin,
            levels: levels
        )
    }

    /// The next level up: each bin covers two of the level below.
    private static func halve(_ pairs: [Int16]) -> [Int16] {
        let count = pairs.count / 2
        let half = (count + 1) / 2
        var out = [Int16](repeating: 0, count: 2 * half)
        for i in 0..<half {
            let a = 2 * i
            let b = min(a + 1, count - 1)
            out[2 * i] = min(pairs[2 * a], pairs[2 * b])
            out[2 * i + 1] = max(pairs[2 * a + 1], pairs[2 * b + 1])
        }
        return out
    }
}

/// Samples read from the file for the closest zoom, where a bin of the detail
/// is wider than a point. One window of the file, a little wider than the
/// view, so a small pan needs no new read.
nonisolated struct WaveformSamples: Sendable, Equatable {
    let url: URL
    let startFrame: Int
    /// One array a channel, every one the same length.
    let channels: [[Float]]

    var frameCount: Int { channels.first?.count ?? 0 }
    var endFrame: Int { startFrame + frameCount }

    /// Whether this window holds frames `start ..< end` of `url`.
    func covers(url other: URL, start: Int, end: Int) -> Bool {
        url == other && start >= startFrame && end <= endFrame
    }

    /// Reads frames `start ..< start + count` of the file, or as many of them
    /// as it has.
    static func read(url: URL, start: Int, count: Int) throws -> WaveformSamples {
        try autoreleasepool {
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let channelCount = Int(format.channelCount)
            let first = max(0, min(start, Int(file.length)))
            let wanted = max(0, min(count, Int(file.length) - first))
            var channels = Array(repeating: [Float](), count: channelCount)
            for ch in 0..<channelCount { channels[ch].reserveCapacity(wanted) }
            guard wanted > 0 else { return WaveformSamples(url: url, startFrame: first, channels: channels) }
            let chunk: AVAudioFrameCount = 32768
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
                throw ProcessingError.analysisError("Could not create audio buffer")
            }
            file.framePosition = AVAudioFramePosition(first)
            var read = 0
            while read < wanted {
                try file.read(into: buffer, frameCount: AVAudioFrameCount(min(Int(chunk), wanted - read)))
                let n = Int(buffer.frameLength)
                if n == 0 { break }
                guard let data = buffer.floatChannelData else { break }
                for ch in 0..<channelCount {
                    channels[ch].append(contentsOf: UnsafeBufferPointer(start: data[ch], count: n))
                }
                read += n
            }
            return WaveformSamples(url: url, startFrame: first, channels: channels)
        }
    }

    /// Each column's lowest and highest sample for `count` equal columns
    /// spanning frames `start ..< end` of `channel`. A column holding no
    /// frame of this window is (0, 0); one narrower than a frame takes the
    /// frame it falls in.
    func columns(channel: Int, start: Double, end: Double, count: Int) -> (low: [Float], high: [Float]) {
        var low = [Float](repeating: 0, count: max(0, count))
        var high = [Float](repeating: 0, count: max(0, count))
        guard count > 0, end > start, channels.indices.contains(channel) else { return (low, high) }
        let samples = channels[channel]
        let perColumn = (end - start) / Double(count)
        samples.withUnsafeBufferPointer { s in
            for c in 0..<count {
                let f0 = start + Double(c) * perColumn - Double(startFrame)
                var i0 = Int(f0.rounded(.down))
                var i1 = Int((f0 + perColumn).rounded(.up))
                i0 = max(0, i0)
                i1 = min(s.count, max(i1, i0 + 1))
                guard i0 < i1 else { continue }
                var lo: Float = 0
                var hi: Float = 0
                vDSP_minv(s.baseAddress! + i0, 1, &lo, vDSP_Length(i1 - i0))
                vDSP_maxv(s.baseAddress! + i0, 1, &hi, vDSP_Length(i1 - i0))
                low[c] = lo
                high[c] = hi
            }
        }
        return (low, high)
    }
}
