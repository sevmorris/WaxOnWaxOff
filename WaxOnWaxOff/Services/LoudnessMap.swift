import Foundation

/// Short-term loudness laid over the waveform: one value per waveform bucket,
/// which `WaveformView` paints as a colour relative to the file's integrated
/// loudness, so the loudest stretches of a recording stand out at a glance.
nonisolated struct LoudnessMap: Sendable, Equatable {
    /// Short-term loudness (LUFS, 3 s window) for each waveform bucket: the
    /// loudest window centred in that bucket, so the hottest bucket is exactly
    /// the stretch the LOUDEST stat names.
    let shortTerm: [Float]
    /// The file's integrated loudness (LUFS), which the colours are relative to.
    let integrated: Float
    /// Seconds each waveform bucket spans.
    let bucketSeconds: Double

    /// Short-term loudness of a bucket relative to the integrated loudness, in LU.
    func relative(_ bucket: Int) -> Float {
        shortTerm[bucket] - integrated
    }

    /// The bucket holding the loudest window's centre — where the LOUDEST stat
    /// points. The earliest wins a tie.
    var hottestBucket: Int? {
        guard var best = shortTerm.indices.first else { return nil }
        for i in shortTerm.indices where shortTerm[i] > shortTerm[best] { best = i }
        return best
    }
}

/// EBU Tech 3341 short-term loudness — a 3 s window, here stepped every
/// 100 ms hop — built from the same K-weighted hop energies the analyzer
/// gates for integrated loudness.
nonisolated enum ShortTermLoudness {
    /// 3 s of 100 ms hops.
    static let windowHops = 30

    /// One loudness value (LUFS) per full 3 s window; window `i` starts at hop
    /// `i`. `hopEnergies` are Σ over channels of the K-weighted sum of squares
    /// in each hop, every hop `hopFrames` long. A file shorter than one window
    /// has no short-term loudness and returns an empty array.
    static func series(hopEnergies: [Double], hopFrames: Int) -> [Double] {
        guard hopEnergies.count >= windowHops, hopFrames > 0 else { return [] }
        let windowFrames = Double(windowHops * hopFrames)
        var result: [Double] = []
        result.reserveCapacity(hopEnergies.count - windowHops + 1)
        var sum = hopEnergies[0..<windowHops].reduce(0, +)
        for start in 0...(hopEnergies.count - windowHops) {
            if start > 0 {
                // Sliding sum; clamp at 0 so rounding can't push a silent
                // window below zero energy.
                sum = max(0, sum - hopEnergies[start - 1] + hopEnergies[start + windowHops - 1])
            }
            result.append(-0.691 + 10 * log10(max(sum / windowFrames, 1e-12)))
        }
        return result
    }

    /// The loudest window and when it starts, in seconds. The earliest wins a tie.
    static func loudest(series: [Double], hopSeconds: Double) -> (lufs: Double, start: TimeInterval)? {
        guard var best = series.indices.first else { return nil }
        for i in series.indices where series[i] > series[best] { best = i }
        return (series[best], Double(best) * hopSeconds)
    }

    /// Lays a short-term series over the waveform's buckets. Each bucket takes
    /// the loudest window whose centre falls inside it; a bucket no centre
    /// reaches (a short file's narrow buckets, or the first and last 1.5 s)
    /// takes the window centred nearest it. Returns nil when there is nothing
    /// to colour against — no full window, or no gated integrated loudness.
    static func map(
        series: [Double],
        hopFrames: Int,
        bucketFrames: Int,
        bucketCount: Int,
        sampleRate: Double,
        integrated: Double
    ) -> LoudnessMap? {
        // −70 and −144 are the analyzer's "nothing passed the gate" sentinels.
        guard !series.isEmpty, hopFrames > 0, bucketFrames > 0, bucketCount > 0,
              sampleRate > 0, integrated > -70 else { return nil }

        let centreOffset = windowHops * hopFrames / 2
        var buckets = [Double](repeating: -.infinity, count: bucketCount)
        for (i, lufs) in series.enumerated() {
            let centre = i * hopFrames + centreOffset
            let b = min(bucketCount - 1, centre / bucketFrames)
            buckets[b] = max(buckets[b], lufs)
        }
        for b in buckets.indices where buckets[b] == -.infinity {
            let bucketCentre = Double(b * bucketFrames) + Double(bucketFrames) / 2
            let nearest = ((bucketCentre - Double(centreOffset)) / Double(hopFrames)).rounded()
            let i = min(series.count - 1, max(0, Int(nearest)))
            buckets[b] = series[i]
        }

        return LoudnessMap(
            shortTerm: buckets.map { Float($0) },
            integrated: Float(integrated),
            bucketSeconds: Double(bucketFrames) / sampleRate
        )
    }
}
