import Accelerate
import AVFoundation

/// Find Clipping, after Audacity's: a run of three or more samples at full
/// scale is clipping, and it ends at three samples that are not. Fed every
/// chunk of the analysis pass. A chunk whose peak is below full scale, which
/// is nearly all of them in a sound recording, costs one vDSP call per channel.
///
/// Audacity labels every such run, and clipping on a shout puts one on each
/// cycle of the voice, hundreds a second. `StretchCollector` groups runs
/// closer together than half a second into one stretch, the part a person
/// goes to listen to.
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

    private struct Channel {
        var clippedRun = 0
        var runStart = 0
        var unclippedRun = 0
        /// Where the open run started, while one is open.
        var openStart: Int?
        var lastClipped = 0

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

        /// The run that ends here, if one does.
        mutating func unclipped(count: Int) -> (start: Int, end: Int)? {
            clippedRun = 0
            guard openStart != nil else { return nil }
            unclippedRun += count
            return unclippedRun >= ClipDetector.stopRun ? close() : nil
        }

        mutating func close() -> (start: Int, end: Int)? {
            guard let start = openStart else { return nil }
            openStart = nil
            unclippedRun = 0
            return (start, lastClipped + 1)
        }
    }

    private var channels: [Channel]
    private var collector: StretchCollector
    private var frame = 0

    init(channels: Int, sampleRate: Double) {
        self.channels = Array(repeating: Channel(), count: channels)
        collector = StretchCollector(channels: channels, sampleRate: sampleRate)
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
                record(channels[ch].unclipped(count: n), channel: ch)
                continue
            }
            for i in 0..<n {
                if abs(samples[i]) >= Self.fullScale {
                    channels[ch].clipped(at: frame + i)
                } else {
                    record(channels[ch].unclipped(count: 1), channel: ch)
                }
            }
        }
        frame += n
    }

    /// Closes a run still open at the end of the file.
    mutating func finish() -> StretchReport {
        for ch in channels.indices { record(channels[ch].close(), channel: ch) }
        return collector.report(frames: frame)
    }

    private mutating func record(_ run: (start: Int, end: Int)?, channel: Int) {
        if let run { collector.add(channel: channel, start: run.start, end: run.end) }
    }
}
