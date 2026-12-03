import SwiftUI

struct FileInfoStatsView: View {
    let file: FileItem
    /// When false (WaxOff), the FLOOR stat is still shown but never warning/critical-
    /// colored — the high-noise-floor heuristic targets raw speech, not finished mixes.
    var applyFloorWarnings: Bool = true

    private var output: OutputFile? { file.selectedOutput }
    private var showingOutput: Bool { output?.stats != nil || output?.fileInfo != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                    infoRow(info)
                }
            }
            Divider().padding(.vertical, 8)
            statsRow(output?.stats ?? file.stats)
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func infoRow(_ info: FileInfo) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                statBlock("FORMAT", info.format)
                statBlock("SR", formatSR(info.sampleRate))
                statBlock("CH", info.channelCount == 2 ? "Stereo" : info.channelCount == 1 ? "Mono" : "\(info.channelCount)ch")
                if let bd = info.bitDepth {
                    statBlock("BIT", "\(bd)-bit")
                }
                statBlock("DUR", formatDuration(info.duration))
                if let br = info.bitRate {
                    statBlock("BR", formatBR(br))
                }
            }
        }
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
                    statBlock("LOUDEST", String(format: "%.1f @ ", loudest) + ClockTime.string(start),
                              help: "The loudest 3 seconds: short-term loudness (LUFS, EBU R128) and where that stretch starts. ▼ on the waveform marks it — a good spot to check a compressor.")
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

    private func formatSR(_ hz: Double) -> String {
        if hz >= 1000 {
            let khz = hz / 1000
            return khz.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f kHz", khz)
                : String(format: "%.1f kHz", khz)
        }
        return String(format: "%.0f Hz", hz)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        ClockTime.string(seconds)
    }

    private func formatBR(_ bps: Double) -> String {
        bps >= 1_000_000
            ? String(format: "%.1f Mbps", bps / 1_000_000)
            : String(format: "%.0f kbps", bps / 1000)
    }
}
