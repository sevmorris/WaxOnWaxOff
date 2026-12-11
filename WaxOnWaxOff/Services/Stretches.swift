import Foundation

/// A stretch of a file, in seconds from its start.
nonisolated struct AudioStretch: Equatable, Sendable {
    let start: TimeInterval
    /// Just past the stretch's last sample.
    let end: TimeInterval

    var duration: TimeInterval { end - start }
}

/// Stretches the analysis found in a file: where it clips, drops out or is
/// silent. Detect only. Nothing reads one to change the audio.
nonisolated struct StretchReport: Equatable, Sendable {
    /// Each channel's stretches, in time order. Empty for a finding made on
    /// the channels together, as silence is.
    let channels: [[AudioStretch]]
    /// The channels' stretches merged, so a stretch found in both channels
    /// counts once. What a stat counts.
    let stretches: [AudioStretch]
    /// The file's length, to place the stretches on the waveform.
    let duration: TimeInterval

    var isEmpty: Bool { stretches.isEmpty }
    var first: TimeInterval? { stretches.first?.start }

    /// The same report for one channel alone, as heard in an output made from
    /// that channel. The whole report when there is no such channel.
    func channel(_ index: Int) -> StretchReport {
        guard channels.indices.contains(index) else { return self }
        return StretchReport(channels: [channels[index]], stretches: channels[index], duration: duration)
    }

    /// The stretch that holds a time, give or take `tolerance` seconds.
    func stretch(at time: TimeInterval, tolerance: TimeInterval = 0) -> AudioStretch? {
        stretches.first { $0.start - tolerance <= time && time < $0.end + tolerance }
    }
}

/// Collects a detector's runs, channel by channel, in frames. Runs closer
/// together than `gap` are one stretch: clipping on a shout, or a recorder
/// dropping buffer after buffer, makes many runs a second, and a person goes
/// to listen to the place, not to each run.
nonisolated struct StretchCollector {
    static let defaultGap: TimeInterval = 0.5

    private struct FrameRange {
        var start: Int
        var end: Int
    }

    private let sampleRate: Double
    private let gapFrames: Int
    private let gap: TimeInterval
    private var channels: [[FrameRange]]

    init(channels: Int, sampleRate: Double, gap: TimeInterval = StretchCollector.defaultGap) {
        self.sampleRate = sampleRate > 0 ? sampleRate : 1
        self.gap = gap
        gapFrames = Int((gap * self.sampleRate).rounded())
        self.channels = Array(repeating: [], count: channels)
    }

    /// A run from `start` to just before `end`, in frames. Runs arrive in
    /// time order for each channel.
    mutating func add(channel: Int, start: Int, end: Int) {
        guard channels.indices.contains(channel) else { return }
        if let last = channels[channel].last, start - last.end <= gapFrames {
            channels[channel][channels[channel].count - 1].end = max(last.end, end)
        } else {
            channels[channel].append(FrameRange(start: start, end: end))
        }
    }

    func report(frames: Int) -> StretchReport {
        let perChannel = channels.map { ranges in
            ranges.map { AudioStretch(start: Double($0.start) / sampleRate, end: Double($0.end) / sampleRate) }
        }
        return StretchReport(
            channels: perChannel,
            stretches: Self.merge(Array(perChannel.joined()), gap: gap),
            duration: Double(frames) / sampleRate
        )
    }

    /// Stretches from any number of channels, merged where they overlap or
    /// lie within `gap` of each other.
    static func merge(_ stretches: [AudioStretch], gap: TimeInterval) -> [AudioStretch] {
        var merged: [AudioStretch] = []
        for stretch in stretches.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, stretch.start - last.end <= gap {
                merged[merged.count - 1] = AudioStretch(start: last.start, end: max(last.end, stretch.end))
            } else {
                merged.append(stretch)
            }
        }
        return merged
    }
}
