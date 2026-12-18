import Foundation

/// Loud Spots: leveling that only turns down. It finds the stretches of a
/// recording whose short-term loudness is well above the file's typical speech
/// level and lowers them to a line `threshold` LU above it, like a slow hand on
/// a fader. Everything below the line keeps unity gain, sample for sample, and
/// nothing is ever turned up, so pauses cannot pump the way they can under
/// Dynamic Leveling.
///
/// The measurement is FFmpeg's `ebur128` short-term loudness (3 s windows,
/// every 100 ms). "Typical" is the median of it over the hops that hold
/// speech, so one loud stretch cannot drag the reference up the way it drags
/// up integrated loudness. The gain curve starts down about a second before a
/// loud stretch and comes back about a second after it (a minimum filter),
/// then a Gaussian smooths the steps away. Hops gated out as silence take the
/// gain of the speech around them.
///
/// `AudioProcessor` applies the curve with `amultiply`, from a 1 kHz control
/// signal this type writes; see `controlSignal`.
nonisolated enum LoudSpotLeveler {
    /// What the user sets: how far above typical a stretch may be before it is
    /// turned down, in LU.
    static let thresholdRange: ClosedRange<Double> = 2...8
    static let defaultThreshold: Double = 4

    /// ebur128 reports every 100 ms.
    static let hopSeconds = 0.1
    /// Short-term loudness covers 3 s; a value describes the window ending at
    /// its hop, so it is centred 1.5 s earlier.
    static let windowSeconds = 3.0
    /// The gain goes down this long before a loud stretch, and stays down this
    /// long after it.
    static let holdSeconds = 1.0
    /// Width of the Gaussian that smooths the curve.
    static let smoothingSeconds = 0.5
    /// A hop holds speech when its short-term loudness is within this many LU
    /// of the file's integrated loudness (the BS.1770 relative gate)…
    static let relativeGateLU = 20.0
    /// …and its momentary loudness is above the BS.1770 absolute gate.
    static let absoluteGateLUFS = -70.0
    /// The rate of the control signal `amultiply` reads, resampled to the
    /// audio's rate by FFmpeg. The curve is smooth well below this.
    static let controlRate = 1000

    /// FFmpeg's resampler leaves a ripple of about 1e-5 on the control signal,
    /// so a gain of 1 comes out as 0.99999 here and there, and a cut ending can
    /// overshoot 1 by as much. This puts every value within 1e-4 of unity
    /// (under 0.001 dB) back to exactly 1, so what is not turned down stays
    /// sample for sample what it was, and nothing is ever turned up.
    static let unitySnap = "aeval='if(gt(val(0),0.9999),1,val(0))'"

    /// One `ebur128` report: when its 100 ms frame starts, and the momentary
    /// and short-term loudness after it.
    struct Hop: Equatable, Sendable {
        let time: Double
        let momentary: Double
        let shortTerm: Double
    }

    struct Measurement: Equatable, Sendable {
        var hops: [Hop]
        /// The file's integrated loudness: the last value `ebur128` printed.
        var integrated: Double
    }

    struct Curve: Equatable, Sendable {
        /// Gain in dB (≤ 0) at the centre of each 100 ms hop.
        let gainsDB: [Double]
        /// The median short-term loudness of the speech hops (LUFS).
        let typical: Double
        /// The line loud stretches are turned down to (LUFS).
        let threshold: Double

        /// The largest cut, in dB (≤ 0), and the time of its hop's centre.
        var deepest: (gainDB: Double, time: Double) {
            guard var best = gainsDB.indices.first else { return (0, 0) }
            for i in gainsDB.indices where gainsDB[i] < gainsDB[best] { best = i }
            return (gainsDB[best], LoudSpotLeveler.hopCentre(best))
        }

        /// How long the curve turns the audio down by more than `dB`.
        func seconds(below dB: Double) -> Double {
            Double(gainsDB.filter { $0 < dB }.count) * LoudSpotLeveler.hopSeconds
        }

        /// Whether the curve changes anything at all.
        var isUnity: Bool { gainsDB.allSatisfy { $0 >= -0.01 } }
    }

    static func hopCentre(_ i: Int) -> Double { (Double(i) + 0.5) * hopSeconds }

    /// The `-af` chain that measures a file for `parse`.
    static let measureFilter = "ebur128=metadata=1,ametadata=mode=print:file=-"

    /// Reads `ametadata=mode=print` output of `ebur128=metadata=1`. Returns nil
    /// when it holds no frames or no integrated loudness.
    static func parse(_ output: String) -> Measurement? {
        var hops: [Hop] = []
        var time: Double?
        var momentary: Double?
        var shortTerm: Double?
        var integrated: Double?

        func flush() {
            if let time, let momentary, let shortTerm {
                hops.append(Hop(time: time, momentary: momentary, shortTerm: shortTerm))
            }
            momentary = nil
            shortTerm = nil
        }

        for line in output.split(separator: "\n") {
            if line.hasPrefix("frame:") {
                flush()
                if let range = line.range(of: "pts_time:") {
                    time = Double(line[range.upperBound...].trimmingCharacters(in: .whitespaces))
                } else {
                    time = nil
                }
            } else if line.hasPrefix("lavfi.r128.M=") {
                momentary = Double(line.dropFirst("lavfi.r128.M=".count))
            } else if line.hasPrefix("lavfi.r128.S=") {
                shortTerm = Double(line.dropFirst("lavfi.r128.S=".count))
            } else if line.hasPrefix("lavfi.r128.I=") {
                integrated = Double(line.dropFirst("lavfi.r128.I=".count)) ?? integrated
            }
        }
        flush()

        guard !hops.isEmpty, let integrated else { return nil }
        return Measurement(hops: hops, integrated: integrated)
    }

    /// The gain curve for a measurement, or nil when there is nothing to level
    /// against: a file shorter than one short-term window, or no speech.
    static func curve(for measurement: Measurement, threshold over: Double) -> Curve? {
        let hops = measurement.hops
        let windowHops = Int((windowSeconds / hopSeconds).rounded())
        guard hops.count >= windowHops, measurement.integrated > absoluteGateLUFS else { return nil }

        // Hop j's centre is (j + 0.5) hops in; the short-term value printed
        // after hop i covers the 3 s ending (i + 1) hops in, so the window
        // centred on hop j is the one printed `windowHops / 2 - 1` hops later.
        // The last 1.5 s have no centred window and take the last one there is.
        let lead = windowHops / 2 - 1
        let centred = hops.indices.map { hops[min(hops.count - 1, $0 + lead)].shortTerm }

        let gate = max(absoluteGateLUFS, measurement.integrated - relativeGateLU)
        let speech = hops.indices.filter { centred[$0] > gate && hops[$0].momentary > absoluteGateLUFS }
        guard !speech.isEmpty else { return nil }

        let typical = median(speech.map { centred[$0] })
        let threshold = typical + over

        // Each speech hop's own cut; silence takes the cut of the speech
        // around it, interpolated across the gap and held at either end.
        var raw = [Double](repeating: 0, count: hops.count)
        for (k, j) in speech.enumerated() {
            raw[j] = min(0, threshold - centred[j])
            if k == 0 {
                for i in 0..<j { raw[i] = raw[j] }
            } else {
                let p = speech[k - 1]
                if j - p > 1 {
                    for i in (p + 1)..<j {
                        let f = Double(i - p) / Double(j - p)
                        raw[i] = raw[p] + f * (raw[j] - raw[p])
                    }
                }
            }
        }
        if let last = speech.last, last + 1 < hops.count {
            for i in (last + 1)..<hops.count { raw[i] = raw[last] }
        }

        let holdHops = Int((holdSeconds / hopSeconds).rounded())
        let held = minimumFilter(raw, radius: holdHops)
        let smoothed = gaussianFilter(held, sigma: smoothingSeconds / hopSeconds)
        return Curve(gainsDB: smoothed.map { min(0, $0) }, typical: typical, threshold: threshold)
    }

    /// The curve as linear gain at `controlRate`, linearly interpolated
    /// between hop centres, covering at least `duration` seconds plus one
    /// second. `amultiply` stops at the shorter of its inputs, so the control
    /// signal has to outlast the audio, never fall short of it.
    static func controlSignal(_ curve: Curve, duration: Double) -> [Float] {
        let count = Int(((duration + 1) * Double(controlRate)).rounded(.up))
        let gains = curve.gainsDB
        guard !gains.isEmpty else { return [Float](repeating: 1, count: count) }
        var out = [Float](repeating: 1, count: count)
        for n in 0..<count {
            let t = Double(n) / Double(controlRate)
            // Position in hops, measured from the first hop's centre.
            let x = t / hopSeconds - 0.5
            let dB: Double
            if x <= 0 {
                dB = gains[0]
            } else if x >= Double(gains.count - 1) {
                dB = gains[gains.count - 1]
            } else {
                let i = Int(x)
                let f = x - Double(i)
                dB = gains[i] + f * (gains[i + 1] - gains[i])
            }
            out[n] = Float(pow(10, dB / 20))
        }
        return out
    }

    /// Little-endian 32-bit float bytes, FFmpeg's `f32le`.
    static func f32leData(_ samples: [Float]) -> Data {
        let words = samples.map { $0.bitPattern.littleEndian }
        return words.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: - Filters

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
    }

    /// Each value becomes the smallest within `radius` of it; the ends see
    /// only the values that exist.
    static func minimumFilter(_ x: [Double], radius: Int) -> [Double] {
        guard radius > 0, !x.isEmpty else { return x }
        // Monotonic deque: indices whose values increase from front to back.
        var out = [Double](repeating: 0, count: x.count)
        var deque: [Int] = []
        var head = 0
        var next = 0
        for i in x.indices {
            let hi = min(x.count - 1, i + radius)
            while next <= hi {
                while deque.count > head, x[deque[deque.count - 1]] >= x[next] { deque.removeLast() }
                deque.append(next)
                next += 1
            }
            while deque[head] < i - radius { head += 1 }
            out[i] = x[deque[head]]
        }
        return out
    }

    /// A Gaussian of `sigma` samples, cut at 4 σ, with the ends padded by
    /// their own value so a cut at the start or end of a file holds its depth.
    static func gaussianFilter(_ x: [Double], sigma: Double) -> [Double] {
        guard sigma > 0, !x.isEmpty else { return x }
        let r = Int((4 * sigma).rounded(.up))
        let weights = (-r...r).map { exp(-Double($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +)
        let last = x.count - 1
        return x.indices.map { i in
            var sum = 0.0
            for (k, w) in weights.enumerated() {
                sum += w * x[min(last, max(0, i + k - r))]
            }
            return sum / total
        }
    }
}
