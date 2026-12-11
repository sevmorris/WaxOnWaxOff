import Accelerate
import AVFoundation

/// Where a file clips: each channel's clipped stretches, and the same with the
/// channels merged. Detect only. Nothing reads it to change the audio.
nonisolated struct ClippingReport: Equatable, Sendable {
    struct Stretch: Equatable, Sendable {
        /// Seconds from the start of the file: the first clipped sample.
        let start: TimeInterval
        /// Just past the last clipped sample.
        let end: TimeInterval
    }

    /// Each channel's clipped stretches, in time order.
    let channels: [[Stretch]]
    /// The channels' stretches merged, so a stretch where both channels clip
    /// counts once. What the CLIPPED stat counts.
    let stretches: [Stretch]
    /// The file's length, to place the stretches on the waveform.
    let duration: TimeInterval

    var isEmpty: Bool { stretches.isEmpty }
    var first: TimeInterval? { stretches.first?.start }

    /// The same report for one channel alone, as heard in an output made from
    /// that channel. The whole report when there is no such channel.
    func channel(_ index: Int) -> ClippingReport {
        guard channels.indices.contains(index) else { return self }
        return ClippingReport(channels: [channels[index]], stretches: channels[index], duration: duration)
    }
}

/// Find Clipping, after Audacity's: a run of three or more samples at full
/// scale is clipping, and it ends at three samples that are not. Fed every
/// chunk of the analysis pass. A chunk whose peak is below full scale, which
/// is nearly all of them in a sound recording, costs one vDSP call per channel.
///
/// Audacity labels every such run, and clipping on a shout puts one on each
/// cycle of the voice, hundreds a second. Runs closer together than
/// `stretchGap` are grouped here into one stretch, the part a person goes to
/// listen to.
nonisolated struct ClipDetector {
    /// Full scale: the largest positive 16-bit sample, 32767/32768, which is
    /// where Audacity draws its clipping line. A 16-bit file clips at this or
    /// at −1.0; a 24-bit or float file this close to the rail has run out of
    /// room too; and a float file past ±1.0 clips the moment it is written as
    /// fixed point.
    static let fullScale: Float = 1 - 1 / 32768
    /// Samples at full scale in a row that make a clipped run.
    static let startRun = 3
    /// Samples below full scale in a row that end one.
    static let stopRun = 3
    /// Runs closer together than this are one stretch.
    static let stretchGap: TimeInterval = 0.5

    private struct FrameRange {
        var start: Int
        /// One past the last clipped frame.
        var end: Int
    }

    private struct Channel {
        var clippedRun = 0
        var runStart = 0
        var unclippedRun = 0
        /// Where the open run started, while one is open.
        var openStart: Int?
        var lastClipped = 0
        var stretches: [FrameRange] = []

        mutating func clipped(at frame: Int) {
            if clippedRun == 0 { runStart = frame }
            clippedRun += 1
            unclippedRun = 0
            if openStart != nil {
                lastClipped = frame
            } else if clippedRun >= ClipDetector.startRun {
                openStart = runStart
                lastClipped = frame
            }
        }

        mutating func unclipped(count: Int, gapFrames: Int) {
            clippedRun = 0
            guard openStart != nil else { return }
            unclippedRun += count
            if unclippedRun >= ClipDetector.stopRun { close(gapFrames: gapFrames) }
        }

        mutating func close(gapFrames: Int) {
            guard let start = openStart else { return }
            let run = FrameRange(start: start, end: lastClipped + 1)
            if let last = stretches.last, run.start - last.end <= gapFrames {
                stretches[stretches.count - 1].end = run.end
            } else {
                stretches.append(run)
            }
            openStart = nil
            unclippedRun = 0
        }
    }

    private let sampleRate: Double
    private let gapFrames: Int
    private var channels: [Channel]
    private var frame = 0

    init(channels: Int, sampleRate: Double) {
        self.sampleRate = sampleRate
        gapFrames = Int((Self.stretchGap * sampleRate).rounded())
        self.channels = Array(repeating: Channel(), count: channels)
    }

    mutating func consume(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return }
        for ch in 0..<min(channels.count, Int(buffer.format.channelCount)) {
            let samples = data[ch]
            var peak: Float = 0
            vDSP_maxmgv(samples, 1, &peak, vDSP_Length(n))
            if peak < Self.fullScale {
                channels[ch].unclipped(count: n, gapFrames: gapFrames)
                continue
            }
            for i in 0..<n {
                if abs(samples[i]) >= Self.fullScale {
                    channels[ch].clipped(at: frame + i)
                } else {
                    channels[ch].unclipped(count: 1, gapFrames: gapFrames)
                }
            }
        }
        frame += n
    }

    /// Closes a run still open at the end of the file.
    mutating func finish() -> ClippingReport {
        for ch in channels.indices { channels[ch].close(gapFrames: gapFrames) }
        let sr = sampleRate > 0 ? sampleRate : 1
        let perChannel = channels.map { channel in
            channel.stretches.map {
                ClippingReport.Stretch(start: Double($0.start) / sr, end: Double($0.end) / sr)
            }
        }
        var merged: [ClippingReport.Stretch] = []
        for stretch in perChannel.joined().sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, stretch.start - last.end <= Self.stretchGap {
                merged[merged.count - 1] = .init(start: last.start, end: max(last.end, stretch.end))
            } else {
                merged.append(stretch)
            }
        }
        return ClippingReport(channels: perChannel, stretches: merged, duration: Double(frame) / sr)
    }
}
