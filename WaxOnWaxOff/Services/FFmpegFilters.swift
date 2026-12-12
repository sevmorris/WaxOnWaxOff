import Foundation

/// Shared FFmpeg `filter` fragments for WaxOn/WaxOff processing chains.
enum FFmpegFilters {

    /// Resample to `rate` Hz. Uses SWResample with a large filter — the bundled static
    /// FFmpeg build does not include the SoXR engine (`resampler=soxr` fails at runtime).
    /// Used for both intermediate hops and final-export resamples. No dither is applied:
    /// all outputs are 24-bit PCM, which involves no word-length reduction and therefore
    /// requires no dithering.
    nonisolated static func aresample(to rate: Int) -> String {
        "aresample=\(rate):filter_size=512:cutoff=0.97:phase_shift=10"
    }

    /// Goes first in every chain that reads a source. FFmpeg runs `highpass` and
    /// `allpass` in the source's own sample format, and for 16-bit and 24-bit
    /// files that is integer, where a peak the filter lifts past full scale is
    /// cut flat for good. Both filters lift the peaks of a loud, limited mix.
    /// In 64-bit float the peak survives, and the gain or the limiter at the
    /// end of the chain brings it down.
    nonisolated static let floatInput = "aformat=sample_fmts=dblp"

    /// Phase rotation: a 200 Hz allpass.
    nonisolated static let phaseRotation = "allpass=f=200:t=q:w=0.707"

    /// FFmpeg's default downmix of a source with more than two channels, to
    /// `mono` or `stereo`. For integer audio it scales the matrix so that the
    /// sum cannot exceed full scale; for float it leaves that out, and a 5.1
    /// source comes out about 10 dB louder. `rematrix_maxval` asks for the
    /// scaling whatever the format.
    nonisolated static func downmix(to layout: String) -> String {
        "aresample=ochl=\(layout):rematrix_maxval=1.0"
    }

    /// Muxer options for every WAV the app writes. A plain WAV's sizes are
    /// 32-bit, so past 4 GB (about 4 h 8 min of 24-bit stereo at 48 kHz) FFmpeg
    /// writes a wrong one, warns and still exits 0, and Apple's readers stop
    /// early. `auto` writes RF64 past that size and a plain WAV below it.
    nonisolated static let wavMuxerOptions = ["-rf64", "auto"]

    /// Sanitize a value passed to FFmpeg as `-metadata key=value`. We pass
    /// metadata via `Process.arguments` (no shell), so the characters we
    /// defuse are `=` (FFmpeg splits key=value on the first `=` only, so
    /// `=` inside a value is technically safe, but replaced throughout for
    /// conservatism to avoid any ambiguity) and embedded newlines (which
    /// corrupt single-line tag formats like MP3 ID3). Backslashes are
    /// preserved — substituting them with `/` would silently rewrite titles
    /// like "Episode 12\3" to "Episode 12/3".
    nonisolated static func metadataValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "=", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// Format an `alimiter=limit=N` value: linear amplitude derived from a dBFS
    /// ceiling, rendered to 6 decimal places so the string we pass to FFmpeg is
    /// stable across builds and matches the rounded value documented in
    /// theory.html (e.g. -1.0 dBTP → 0.891251).
    nonisolated static func limiterCeilingAmplitude(dBFS: Double) -> String {
        String(format: "%.6f", pow(10.0, dBFS / 20.0))
    }
}
