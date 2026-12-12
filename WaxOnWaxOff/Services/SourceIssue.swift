import Foundation

/// What a finished render says about its source: FFmpeg exits 0 after skipping
/// audio it could not decode, or after reaching the end of a truncated file, so
/// a damaged recording comes out short and looks like a success.
///
/// FFmpeg's error lines alone do not answer it. Harmless files print them too,
/// such as an MP3 with junk after its last frame, and a truncated MP3 prints
/// none. So the length of what came out is compared with the length the source
/// claims, and the log says how far that claim can be trusted.
nonisolated enum SourceIssue: Equatable, Sendable {
    /// Audio is missing from the output: how many seconds, or nil when the
    /// source only shows that it ends before its header says.
    case audioMissing(seconds: TimeInterval?)
    /// The decoder reported errors, and the length does not show a loss.
    case readErrors

    /// - Parameters:
    ///   - readLog: stderr of the run that decoded the source, from
    ///     `FFmpegRunner.captureLog`, with its `[warning]` and `[error]` tags.
    ///   - sourceDuration: the length the source claims for its audio stream.
    ///   - outputDuration: the measured length of the WAV that run wrote.
    static func assess(
        readLog: String,
        sourceDuration: TimeInterval?,
        outputDuration: TimeInterval?
    ) -> SourceIssue? {
        let lines = readLog.split(whereSeparator: \.isNewline)

        // Only the audio stream is mapped, so a `dec:` line is about its
        // decoder and an `in#` line about the file. Artwork is neither.
        let hasReadErrors = lines.contains {
            $0.contains("[error]") && ($0.contains("[dec:") || $0.contains("[in#"))
        }

        // Raw AAC, and MP3 with no Xing header, carry no length. FFmpeg then
        // divides the file size by a bitrate, which can be off by half.
        let isEstimate = readLog.contains("Estimating duration from bitrate")
            || readLog.contains("using bitrate for duration")

        if let sourceDuration, let outputDuration {
            let missing = sourceDuration - outputDuration
            if isEstimate {
                if hasReadErrors, missing > max(0.5, sourceDuration * 0.05) {
                    return .audioMissing(seconds: missing)
                }
            } else if missing > (hasReadErrors ? 0.05 : 0.5) {
                return .audioMissing(seconds: missing)
            }
        }

        // A truncated WAV claims only what is left of it, so its length agrees
        // with the output. The last packet gives it away. A recorder that was
        // streaming, or that lost power, leaves the size blank instead; FFmpeg
        // says it ignores that size, and the audio is all there.
        let endsEarly = lines.contains {
            $0.contains("corrupt input packet") && ($0.contains("/wav") || $0.contains("/w64"))
        }
        if endsEarly, !readLog.contains("Ignoring maximum wav data size") {
            return .audioMissing(seconds: nil)
        }

        return hasReadErrors ? .readErrors : nil
    }

    var isAudioMissing: Bool {
        if case .audioMissing = self { return true }
        return false
    }

    /// The Console line for a source with this issue.
    func logMessage(filename: String) -> String {
        switch self {
        case .audioMissing(let seconds?):
            return "⚠ \(filename) may be damaged: about \(Self.describe(seconds)) of its audio could not be read, and the output is shorter by that much. Check the output against the original."
        case .audioMissing(nil):
            return "⚠ \(filename) may be cut short: it ends before its header says it should. The output has only the audio that is there."
        case .readErrors:
            return "⚠ \(filename): FFmpeg reported errors while reading this file. Some of its audio may be damaged. Check the output against the original."
        }
    }

    /// The alert for a batch, or nil when none of its sources lost audio.
    /// Read errors with no loss stay on the Console: they are often harmless.
    static func alertMessage(_ sources: [(filename: String, issue: SourceIssue?)]) -> String? {
        let damaged = sources.filter { $0.issue?.isAudioMissing == true }
        guard let first = damaged.first else { return nil }
        let subject = damaged.count == 1
            ? "“\(first.filename)” may be damaged or cut short. Some of its audio is missing from the output."
            : "\(damaged.count) files may be damaged or cut short. Some of their audio is missing from the outputs."
        return subject + " See Console for details."
    }

    private static func describe(_ seconds: TimeInterval) -> String {
        if seconds < 10 { return String(format: "%.1f s", seconds) }
        let whole = Int(seconds.rounded())
        return whole < 60 ? "\(whole) s" : "\(whole / 60) min \(whole % 60) s"
    }
}
