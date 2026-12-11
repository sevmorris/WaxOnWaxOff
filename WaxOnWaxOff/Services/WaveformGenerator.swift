import Accelerate
import Foundation
import AVFoundation

struct WaveformData: Sendable, Equatable {
    let samples: [Float]         // Normalized -1 to 1 (mixed down)
    let peaks: [Float]           // Mixed-down peak values per bucket
    let channelPeaks: [[Float]]  // Per-channel peak values; index 0 = L, 1 = R
    let channelCount: Int        // Number of channels in source audio
    /// Short-term loudness per bucket, for the heat-map colouring. nil until
    /// the stats pass has measured it, or for a file shorter than 3 s.
    var loudness: LoudnessMap? = nil
    /// The finer, signed peaks the waveform zooms into. nil where nothing
    /// measured them (previews and tests), which leaves the waveform unzoomable.
    var detail: WaveformDetail? = nil
    /// The spectrum over time, for the panel's spectrogram. nil where nothing
    /// measured it (previews and tests), which leaves the waveform on show.
    var spectrogram: Spectrogram? = nil
}

/// vDSP-accelerated engine for waveform bucketing: per-channel bucket peaks via
/// vDSP_maxmgv over bucket-aligned segments, an elementwise vDSP mono mixdown,
/// and a sequential float accumulation for the bucket sums. Avoids the
/// per-frame integer division and nested-array indexing of a scalar loop.
struct VDSPWaveformAccumulator {
    private let channels: Int
    /// Source frames per bucket (the last bucket may hold fewer).
    let samplesPerBucket: Int
    private let actualBuckets: Int
    private let capacity: Int

    private var bucketSums: [Float]
    private var bucketPeaks: [Float]
    private var bucketCounts: [Int]
    private var channelBucketPeaks: [[Float]]
    private var monoF: [Float]

    private(set) var globalFrame = 0

    init(totalFrames: Int, channels: Int, targetSamples: Int, chunkCapacity: Int) {
        self.channels = channels
        capacity = chunkCapacity
        samplesPerBucket = max(1, totalFrames / targetSamples)
        actualBuckets = (totalFrames + samplesPerBucket - 1) / samplesPerBucket
        bucketSums = [Float](repeating: 0, count: actualBuckets)
        bucketPeaks = [Float](repeating: 0, count: actualBuckets)
        bucketCounts = [Int](repeating: 0, count: actualBuckets)
        channelBucketPeaks = [[Float]](
            repeating: [Float](repeating: 0, count: actualBuckets),
            count: max(channels, 1)
        )
        monoF = [Float](repeating: 0, count: chunkCapacity)
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer) throws {
        guard let channelData = buffer.floatChannelData else {
            throw ProcessingError.analysisError("Could not access channel data")
        }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        guard n <= capacity else {
            throw ProcessingError.analysisError("Waveform chunk exceeds buffer capacity")
        }
        let count = vDSP_Length(n)

        // Mono mixdown — same channel order and divide as the scalar engine.
        monoF.withUnsafeMutableBufferPointer { m in
            if channels == 1 {
                m.baseAddress!.update(from: channelData[0], count: n)
            } else {
                vDSP_vadd(channelData[0], 1, channelData[1], 1, m.baseAddress!, 1, count)
                for ch in 2..<channels {
                    vDSP_vadd(m.baseAddress!, 1, channelData[ch], 1, m.baseAddress!, 1, count)
                }
            }
            var divisor = Float(channels)
            vDSP_vsdiv(m.baseAddress!, 1, &divisor, m.baseAddress!, 1, count)
        }

        // Bucket-aligned segments. Frames past the last bucket are dropped,
        // matching the scalar loop's overflow guard.
        var offset = 0
        while offset < n {
            let bucketIndex = (globalFrame + offset) / samplesPerBucket
            guard bucketIndex < actualBuckets else { break }
            let bucketEnd = (bucketIndex + 1) * samplesPerBucket
            let seg = min(n - offset, bucketEnd - (globalFrame + offset))
            let segCount = vDSP_Length(seg)

            var frameMax: Float = 0
            for ch in 0..<channels {
                var chMax: Float = 0
                vDSP_maxmgv(channelData[ch] + offset, 1, &chMax, segCount)
                channelBucketPeaks[ch][bucketIndex] = max(channelBucketPeaks[ch][bucketIndex], chMax)
                frameMax = max(frameMax, chMax)
            }
            bucketPeaks[bucketIndex] = max(bucketPeaks[bucketIndex], frameMax)

            monoF.withUnsafeBufferPointer { m in
                let base = m.baseAddress!
                var sum = bucketSums[bucketIndex]
                for i in offset..<(offset + seg) {
                    sum += base[i]
                }
                bucketSums[bucketIndex] = sum
            }
            bucketCounts[bucketIndex] += seg
            offset += seg
        }

        // The scalar loop advances by the full chunk even when the bucket
        // guard dropped trailing frames — preserved for identical indexing.
        globalFrame += n
    }

    func finish() -> WaveformData {
        var samples: [Float] = []
        var peaks: [Float] = []
        samples.reserveCapacity(actualBuckets)
        peaks.reserveCapacity(actualBuckets)

        for i in 0..<actualBuckets {
            let avg = bucketCounts[i] > 0 ? bucketSums[i] / Float(bucketCounts[i]) : 0
            samples.append(avg)
            peaks.append(bucketPeaks[i])
        }

        return WaveformData(samples: samples, peaks: peaks, channelPeaks: channelBucketPeaks, channelCount: channels)
    }
}

