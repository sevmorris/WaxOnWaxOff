import SwiftUI

/// The measurements of the file shown — RMS, peak, crest, loudness, the loudest
/// stretch and the noise floor — as a row of boxes under the waveform.
///
/// The facts about the file itself (format, sample rate, channels, bit depth,
/// duration, bit rate) used to be a second row of boxes above these, with a
/// divider between. They are one line under the file's name now
/// (`FileFormatLine`): they need no box each to be read, and the waveform gets
/// the height the row took.
struct FileInfoStatsView: View {
    let file: FileItem
    /// When false (WaxOff), the FLOOR stat is still shown but never warning/critical-
    /// colored — the high-noise-floor heuristic targets raw speech, not finished mixes.
    var applyFloorWarnings: Bool = true
    /// Plays from a time, so a click on LOUDEST plays the loudest stretch.
    var onPlayLoudest: ((TimeInterval) -> Void)? = nil

    private var output: OutputFile? { file.selectedOutput }
    private var showingOutput: Bool { output?.stats != nil || output?.fileInfo != nil }

    var body: some View {
        statsRow(output?.stats ?? file.stats)
            .padding(.top, 6)
    }

    private func statsRow(_ stats: AudioStats?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                statBlock("RMS",   stats.map { String(format: "%.1f dBFS", $0.rms)   } ?? "---")
                statBlock("PEAK", stats.map { String(format: "%.1f dBFS", $0.peak) } ?? "---",
                          valueColor: stats.map { peakColor($0.peak) } ?? .primary,
                          help: "Sample peak (max absolute sample). Orange ≥ −3 dBFS; red ≥ 0 dBFS.")
                statBlock("CREST", stats.map { String(format: "%.1f dB",   $0.crest) } ?? "---")
                statBlock(showingOutput ? "LUFS" : "LUFS (src)", stats.map { String(format: "%.1f", $0.lufs) } ?? "---",
                          help: showingOutput
                            ? "Integrated loudness (ITU-R BS.1770) of the processed file."
                            : "Integrated loudness of the source file before WaxOn/WaxOff processing.")
                if let loudest = stats?.loudestShortTerm, let start = stats?.loudestShortTermStart {
                    let block = statBlock("LOUDEST", String(format: "%.1f @ ", loudest) + ClockTime.string(start),
                              help: "The loudest 3 seconds: short-term loudness (LUFS, EBU R128) and where that stretch starts. ▼ on the waveform marks it — a good spot to check a compressor."
                                + (onPlayLoudest == nil ? "" : " Click to play it."))
                    if let onPlayLoudest {
                        Button { onPlayLoudest(start) } label: { block }
                            .buttonStyle(.plain)
                            .accessibilityHint("Plays the loudest stretch")
                    } else {
                        block
                    }
                }
                if let nf = stats?.noiseFloor {
                    statBlock("FLOOR", String(format: "%.1f dBFS", nf),
                              valueColor: noiseFloorColor(nf),
                              help: applyFloorWarnings
                                ? "Orange: high noise floor (> −50 dBFS)  •  Red: very high (> −40 dBFS)"
                                : "Estimated noise floor. Not flagged in WaxOff — a finished mix may legitimately carry continuous low-level content (music beds, room tone).")
                }
            }
        }
    }

    private func peakColor(_ peak: Double) -> Color {
        if peak >= 0   { return .meterCritical }
        if peak >= -3  { return .meterWarning }
        return .primary
    }

    /// Severity of a measured noise floor (dBFS). Warnings only make sense for raw,
    /// unedited speech (WaxOn); a finished delivery mix (WaxOff) may legitimately carry
    /// continuous low-level content (music beds, room tone under a mix), so callers
    /// pass `applyWarnings: false` there to classify everything as `.normal`.
    enum FloorSeverity: Equatable { case normal, warning, critical }

    static func floorSeverity(dBFS nf: Double, applyWarnings: Bool) -> FloorSeverity {
        guard applyWarnings else { return .normal }
        if nf > -40 { return .critical }
        if nf > -50 { return .warning }
        return .normal
    }

    private func noiseFloorColor(_ nf: Double) -> Color {
        switch Self.floorSeverity(dBFS: nf, applyWarnings: applyFloorWarnings) {
        case .normal:   return .primary
        case .warning:  return .meterWarning
        case .critical: return .meterCritical
        }
    }

    @ViewBuilder
    private func statBlock(_ label: String, _ value: String, valueColor: Color = .primary, help: String = "") -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(AppFont.sectionLabel)
                .foregroundStyle(.tertiary)
                .kerning(0.4)
            Text(value)
                .font(AppFont.statValue)
                .foregroundStyle(valueColor)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.primary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .fixedSize()
        .help(help)
    }
}

/// One line of facts about the file shown, under its name above the waveform:
/// `WAV · 48 kHz · Mono · 24-bit · 0:57 · 1.2 Mbps`. Each value names its own
/// unit, so the line needs none of the FORMAT / SR / CH labels the boxes had.
///
/// After processing it describes the output, as the stats below do, and an
/// OUTPUT badge leads the line.
struct FileFormatLine: View {
    let file: FileItem

    private var output: OutputFile? { file.selectedOutput }
    private var showingOutput: Bool { output?.stats != nil || output?.fileInfo != nil }

    var body: some View {
        if let info = output?.fileInfo ?? file.fileInfo {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if showingOutput {
                    Text("OUTPUT")
                        .font(AppFont.sectionLabel)
                        .foregroundStyle(Color.brandAccent)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.brandAccent.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                Text(FileInfoText.parts(info).joined(separator: " · "))
                    .font(AppFont.value)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    // Commas rather than middle dots for VoiceOver, and the
                    // duration named, since "0:57" alone does not say what it is.
                    .accessibilityLabel(FileInfoText.spokenParts(info).joined(separator: ", "))
            }
        }
    }
}

/// The wording of a file's facts, shared by the line above the waveform and
/// anything else that names them.
enum FileInfoText {
    static func parts(_ info: FileInfo) -> [String] {
        var parts = [info.format, sampleRate(info.sampleRate), channels(info.channelCount)]
        if let bitDepth = info.bitDepth {
            parts.append("\(bitDepth)-bit")
        }
        parts.append(ClockTime.string(info.duration))
        if let bitRate = info.bitRate {
            parts.append(Self.bitRate(bitRate))
        }
        return parts
    }

    static func spokenParts(_ info: FileInfo) -> [String] {
        var parts = [info.format, sampleRate(info.sampleRate), channels(info.channelCount)]
        if let bitDepth = info.bitDepth {
            parts.append("\(bitDepth)-bit")
        }
        parts.append("duration " + ClockTime.string(info.duration))
        if let bitRate = info.bitRate {
            parts.append(Self.bitRate(bitRate))
        }
        return parts
    }

    static func channels(_ count: Int) -> String {
        switch count {
        case 1: return "Mono"
        case 2: return "Stereo"
        default: return "\(count) ch"
        }
    }

    static func sampleRate(_ hz: Double) -> String {
        if hz >= 1000 {
            let khz = hz / 1000
            return khz.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f kHz", khz)
                : String(format: "%.1f kHz", khz)
        }
        return String(format: "%.0f Hz", hz)
    }

    static func bitRate(_ bps: Double) -> String {
        bps >= 1_000_000
            ? String(format: "%.1f Mbps", bps / 1_000_000)
            : String(format: "%.0f kbps", bps / 1000)
    }
}
