import Accelerate
import AVFoundation

/// Finds dropouts: digital silence that cuts into sound. A recorder that
/// misses a buffer, a USB interface that underruns, or a card write that
/// fails leaves a run of zeros in the middle of a word, often a few
/// milliseconds long, far too short for the waveform to show.
///
/// A run counts when it is at least `minimumLength` long and the audio on
/// both sides of it is at speech or room level right up to its edges. That
/// keeps out what goes silent on purpose, gradually: a fade, a noise gate's
/// release, digital silence at the start or end of a file. A gate that slams
/// shut with no release does count, since it makes the same audible cut.
///
/// Fed every chunk of the analysis pass. A chunk with no sample near zero,
/// nearly every chunk of a recording, costs one vDSP call per channel.
nonisolated struct DropoutDetector {
    /// Below this a sample is digital silence: −120 dBFS, under the noise of
    /// any microphone and preamp, and of a 24-bit converter. In a 16-bit file
    /// only an exact zero is this small.
    static let silence: Float = 1.0 / 1_048_576
    /// The shortest run that counts, in seconds. Shorter runs of zeros are
    /// a waveform crossing zero, or the lowest bits of a quiet 16-bit file.
    static let minimumLength: TimeInterval = 0.001
    /// How much audio on each side of a run is checked, in seconds.
    static let edgeLength: TimeInterval = 0.0005
    /// The peak that audio on each side must reach, −50 dBFS: well under
    /// speech, and over the last half millisecond of a fade or a gate's
    /// release, which ends at the silence it fades into.
    static let edgeLevel: Float = 0.003_162

    private struct Channel {
        /// Near-zero samples in a row so far.
        var silentRun = 0
        var runStart = 0
        /// The peak just before the open run.
        var beforePeak: Float = 0
        /// A run that has ended and is waiting for the audio after it.
        var pending: (start: Int, end: Int, peak: Float, needed: Int)?
        /// The last `edgeFrames` samples of the previous chunk.
        var tail: [Float] = []
    }

    private let minimumFrames: Int
    private let edgeFrames: Int
    private var channels: [Channel]
    private var collector: StretchCollector
    private var frame = 0

    init(channels: Int, sampleRate: Double) {
        let sr = sampleRate > 0 ? sampleRate : 1
        minimumFrames = max(2, Int((Self.minimumLength * sr).rounded()))
        edgeFrames = max(1, Int((Self.edgeLength * sr).rounded()))
        self.channels = Array(repeating: Channel(), count: channels)
        collector = StretchCollector(channels: channels, sampleRate: sr)
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        for ch in 0..<min(channels.count, Int(buffer.format.channelCount)) {
            let samples = data[ch]
            var quietest: Float = 0
            vDSP_minmgv(samples, 1, &quietest, vDSP_Length(n))
            if quietest >= Self.silence, channels[ch].silentRun == 0, channels[ch].pending == nil {
                keepTail(of: samples, count: n, channel: ch)
                continue
            }
            for i in 0..<n {
                let level = abs(samples[i])
                if var pending = channels[ch].pending {
                    pending.peak = max(pending.peak, level)
                    pending.needed -= 1
                    channels[ch].pending = pending.needed > 0 ? pending : nil
                    if pending.needed <= 0 { resolve(pending, channel: ch) }
                }
                if level < Self.silence {
                    if channels[ch].silentRun == 0 {
                        channels[ch].runStart = frame + i
                        channels[ch].beforePeak = peakBefore(i, in: samples, channel: ch)
                    }
                    channels[ch].silentRun += 1
                } else {
                    let run = channels[ch].silentRun
                    channels[ch].silentRun = 0
                    guard run >= minimumFrames, channels[ch].beforePeak >= Self.edgeLevel else { continue }
                    // A run closer to the last than one edge: settle the
                    // last with the audio it has.
                    if let earlier = channels[ch].pending { resolve(earlier, channel: ch) }
                    let ended = (start: channels[ch].runStart, end: frame + i, peak: level, needed: edgeFrames - 1)
                    if ended.needed > 0 {
                        channels[ch].pending = ended
                    } else {
                        channels[ch].pending = nil
                        resolve(ended, channel: ch)
                    }
                }
            }
            keepTail(of: samples, count: n, channel: ch)
        }
        frame += n
    }

    /// Settles a run whose audio after it the file cut short. A run still
    /// open at the end is silence at the end of the file, not a dropout.
    mutating func finish() -> StretchReport {
        for ch in channels.indices {
            if let pending = channels[ch].pending { resolve(pending, channel: ch) }
            channels[ch].pending = nil
        }
        return collector.report(frames: frame)
    }

    private mutating func resolve(_ run: (start: Int, end: Int, peak: Float, needed: Int), channel: Int) {
        if run.peak >= Self.edgeLevel {
            collector.add(channel: channel, start: run.start, end: run.end)
        }
    }

    /// The peak of the `edgeFrames` samples before index `i` of this chunk,
    /// reaching back into the previous chunk's tail. Zero at the start of the
    /// file, where nothing comes before.
    private func peakBefore(_ i: Int, in samples: UnsafeMutablePointer<Float>, channel ch: Int) -> Float {
        guard frame + i >= edgeFrames else { return 0 }
        var peak: Float = 0
        let inChunk = min(i, edgeFrames)
        if inChunk > 0 {
            vDSP_maxmgv(samples + (i - inChunk), 1, &peak, vDSP_Length(inChunk))
        }
        let fromTail = edgeFrames - inChunk
        if fromTail > 0 {
            for sample in channels[ch].tail.suffix(fromTail) { peak = max(peak, abs(sample)) }
        }
        return peak
    }

    private mutating func keepTail(of samples: UnsafeMutablePointer<Float>, count n: Int, channel ch: Int) {
        if n >= edgeFrames {
            channels[ch].tail = Array(UnsafeBufferPointer(start: samples + (n - edgeFrames), count: edgeFrames))
        } else {
            channels[ch].tail = Array((channels[ch].tail + UnsafeBufferPointer(start: samples, count: n)).suffix(edgeFrames))
        }
    }
}

/// Finds silence: stretches of at least `minimumLength` where the file's
/// momentary loudness (BS.1770's 400 ms blocks, every 100 ms) stays far below
/// its integrated loudness. That is room tone with nobody talking, pre-roll,
/// a track gone quiet, or dead air an edit left behind. Measured on the
/// channels together, so on a file with one voice on each channel, it is
/// where neither voice is talking.
nonisolated enum SilenceFinder {
    static let minimumLength: TimeInterval = 2
    /// How far below the integrated loudness a block counts as silent.
    static let belowIntegrated = 30.0
    /// A block below this counts as silent whatever the file's loudness, so a
    /// quiet raw recording, whose room tone is less than 30 LU under its
    /// speech, still shows its pauses.
    static let absoluteLevel = -60.0

    /// - Parameters:
    ///   - blockEnergies: each block's channel-summed mean square, the
    ///     analyzer's `blockLoudnessEnergies`; block k starts at hop k.
    ///   - hopSeconds: the hop between blocks.
    ///   - hopsPerBlock: hops in one block.
    ///   - integrated: the file's integrated loudness, LUFS.
    static func stretches(
        blockEnergies: [Double],
        hopSeconds: Double,
        hopsPerBlock: Int,
        integrated: Double
    ) -> [AudioStretch] {
        let threshold = max(integrated - belowIntegrated, absoluteLevel)
        let blockSeconds = hopSeconds * Double(hopsPerBlock)
        var found: [AudioStretch] = []
        var runStart: Int?
        func close(_ last: Int) {
            guard let first = runStart else { return }
            let stretch = AudioStretch(start: Double(first) * hopSeconds, end: Double(last) * hopSeconds + blockSeconds)
            if stretch.duration >= minimumLength - 1e-9 { found.append(stretch) }
            runStart = nil
        }
        for (k, energy) in blockEnergies.enumerated() {
            let loudness = energy > 0 ? -0.691 + 10 * log10(energy) : -.infinity
            if loudness < threshold {
                if runStart == nil { runStart = k }
            } else {
                close(k - 1)
            }
        }
        close(blockEnergies.count - 1)
        return found
    }
}
