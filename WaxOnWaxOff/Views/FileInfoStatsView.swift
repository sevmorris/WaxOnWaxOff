import SwiftUI

/// The measurements of the file shown — RMS, peak, clipping, crest, loudness,
/// the loudest stretch and the noise floor — as a row of boxes under the
/// waveform.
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
    /// Plays from a time, so a click on LOUDEST plays the loudest stretch and
    /// a click on CLIPPED plays the first clipped one.
    var onPlay: ((TimeInterval) -> Void)? = nil
    /// Zooms the waveform to a stretch, so a click on CLIPPED or DROPOUTS
    /// shows the first one as well as playing it.
    var onReveal: ((ClosedRange<TimeInterval>) -> Void)? = nil

    private var output: OutputFile? { file.selectedOutput }
    private var showingOutput: Bool { output?.stats != nil || output?.fileInfo != nil }

    var body: some View {
        statsRow(output?.stats ?? file.stats)
            .padding(.top, 6)
    }

    /// The boxes wrap onto a second row when the pane is too narrow for
    /// them. They used to scroll sideways, which hid the last box (FLOOR) off
    /// the edge with nothing to say it was there, and DROPOUTS, which comes
    /// and goes with the file, made that happen at the window's usual width.
    private func statsRow(_ stats: AudioStats?) -> some View {
        StatsFlow(spacing: 8) {
            Group {
                statBlock("RMS",   stats.map { String(format: "%.1f dBFS", $0.rms)   } ?? "---")
                statBlock("PEAK", stats.map { String(format: "%.1f dBFS", $0.peak) } ?? "---",
                          valueColor: stats.map { peakColor($0.peak) } ?? .primary,
                          help: "Sample peak (max absolute sample). Orange ≥ −3 dBFS; red ≥ 0 dBFS.")
                clippingBlock(stats?.clipping)
                dropoutsBlock(stats?.dropouts)
                statBlock("CREST", stats.map { String(format: "%.1f dB",   $0.crest) } ?? "---")
                statBlock(showingOutput ? "LUFS" : "LUFS (src)", stats.map { String(format: "%.1f", $0.lufs) } ?? "---",
                          help: showingOutput
                            ? "Integrated loudness (ITU-R BS.1770) of the processed file."
                            : "Integrated loudness of the source file before WaxOn/WaxOff processing.")
                if let loudest = stats?.loudestShortTerm, let start = stats?.loudestShortTermStart {
                    let block = statBlock("LOUDEST", String(format: "%.1f @ ", loudest) + ClockTime.string(start),
                              help: "The loudest 3 seconds: short-term loudness (LUFS, EBU R128) and where that stretch starts. ▼ on the waveform marks it — a good spot to check a compressor."
                                + (onPlay == nil ? "" : " Click to play it."))
                    if let onPlay {
                        Button { onPlay(start) } label: { block }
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

    /// CLIPPED: how many stretches clip and where the first starts. An output
    /// shows its source's, marked (src), when it has none of its own. The
    /// limiter keeps an output's peaks off full scale, so its own count is
    /// nearly always none, but the distortion the source clipped into is still
    /// in the audio, and "none" would say the processing removed it.
    @ViewBuilder
    private func clippingBlock(_ shown: StretchReport?) -> some View {
        if let choice = Self.clipping(
            shown: shown,
            source: file.stats?.clipping,
            showingOutput: showingOutput,
            sourceChannel: output?.sourceChannel
        ) {
            let report = choice.report
            let fromSource = choice.fromSource
            let label = fromSource ? "CLIPPED (src)" : "CLIPPED"
            if let first = report.first {
                let block = statBlock(label, "\(report.stretches.count) @ " + ClockTime.string(first),
                                      valueColor: .meterCritical,
                                      help: Self.clippingHelp(fromSource: fromSource)
                                        + (onPlay == nil ? "" : " Click to play the first" + (onReveal == nil ? "." : " and zoom in on it.")))
                if let onPlay {
                    Button {
                        onPlay(first)
                        onReveal?(report.stretches[0].start...report.stretches[0].end)
                    } label: { block }
                        .buttonStyle(.plain)
                        .accessibilityHint("Plays the first clipped stretch")
                } else {
                    block
                }
            } else {
                statBlock(label, "none", help: "No clipping: no run of 3 or more samples at full scale.")
            }
        }
    }

    /// The report CLIPPED shows, and whether it is the source's. For an output
    /// made from one channel of the source, the source's report is that
    /// channel's alone.
    nonisolated static func clipping(
        shown: StretchReport?,
        source: StretchReport?,
        showingOutput: Bool,
        sourceChannel: Int? = nil
    ) -> (report: StretchReport, fromSource: Bool)? {
        let source = sourceChannel.flatMap { channel in source?.channel(channel) } ?? source
        if showingOutput, shown?.isEmpty != false, let source, !source.isEmpty {
            return (source, true)
        }
        return shown.map { ($0, false) }
    }

    private static func clippingHelp(fromSource: Bool) -> String {
        fromSource
            ? "The source clips here: stretches with 3 or more samples in a row at full scale, and where the first starts. Processing turns the peaks down, but the distortion stays in the audio."
            : "Stretches with 3 or more samples in a row at full scale (clipping), and where the first starts. Red bars along the edges of the waveform mark each one."
    }

    /// DROPOUTS: how many places drop to digital silence and where the first
    /// is. Shown only when there are some, in the file shown or, for an
    /// output, in its source: most files have none, and unlike CLIPPED, a box
    /// saying so would push FLOOR off the strip. An output shows its source's,
    /// marked (src), whenever the source has any. Processing smears the edges
    /// of a gap (the high-pass filter rings into it), so the output's own
    /// count can miss short ones that are still audible.
    @ViewBuilder
    private func dropoutsBlock(_ shown: StretchReport?) -> some View {
        if let choice = Self.dropouts(
            shown: shown,
            source: file.stats?.dropouts,
            showingOutput: showingOutput,
            sourceChannel: output?.sourceChannel
        ), let first = choice.report.first {
            let label = choice.fromSource ? "DROPOUTS (src)" : "DROPOUTS"
            let block = statBlock(label, "\(choice.report.stretches.count) @ " + ClockTime.string(first),
                                  valueColor: .meterCritical,
                                  help: Self.dropoutsHelp(fromSource: choice.fromSource)
                                    + (onPlay == nil ? "" : " Click to play from a second before the first" + (onReveal == nil ? "." : " and zoom in on it.")))
            if let onPlay {
                // A second early: a gap at the very start of playback is lost
                // in playback starting. The zoom stays on the gap, and the
                // view waits for the playhead to reach it.
                let gap = choice.report.stretches[0]
                Button {
                    onPlay(max(0, first - 1))
                    onReveal?(gap.start...gap.end)
                } label: { block }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plays from just before the first dropout")
            } else {
                block
            }
        }
    }

    /// The report DROPOUTS shows, and whether it is the source's; nil when
    /// there are none to show. For an output made from one channel of the
    /// source, the source's report is that channel's alone.
    nonisolated static func dropouts(
        shown: StretchReport?,
        source: StretchReport?,
        showingOutput: Bool,
        sourceChannel: Int? = nil
    ) -> (report: StretchReport, fromSource: Bool)? {
        let source = sourceChannel.flatMap { channel in source?.channel(channel) } ?? source
        if showingOutput, let source, !source.isEmpty {
            return (source, true)
        }
        guard let shown, !shown.isEmpty else { return nil }
        return (shown, false)
    }

    private static func dropoutsHelp(fromSource: Bool) -> String {
        fromSource
            ? "The source drops out here: places where it falls to digital silence for 1 ms or more in the middle of sound, as a recorder or interface that missed buffers leaves, and where the first is. Processing does not fill the gaps."
            : "Places where the audio falls to digital silence for 1 ms or more in the middle of sound, as a recorder or interface that missed buffers leaves, and where the first is. Red lines on the waveform mark each one."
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

/// Lays the stat boxes out left to right, wrapping onto another row when
/// the next box would pass the right edge. Each box keeps its own size.
struct StatsFlow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// One line of facts about the file shown, under its name above the waveform:
/// `WAV · 48 kHz · Mono · 24-bit · 0:57 · 1.2 Mbps`. Each value names its own
/// unit, so the line needs none of the FORMAT / SR / CH labels the boxes had.
///
/// After processing it describes the output, as the stats below do, and an
/// OUTPUT badge leads the line; switched to the source, a SOURCE badge does.
/// Either badge is as wide as the wider word, and its padding is drawn rather
/// than laid out, so switching sides moves neither this line nor
/// the waveform under it. The badge's padded box used to make the line taller
/// only while it showed, and the whole pane jumped by that much at each switch.
struct FileFormatLine: View {
    let file: FileItem

    private var output: OutputFile? { file.selectedOutput }
    private var showingOutput: Bool { output?.stats != nil || output?.fileInfo != nil }
    /// A processed file shown as its source: what the S key switches to.
    private var showingSource: Bool { file.showingSource && file.comparisonOutput != nil }

    var body: some View {
        if let info = output?.fileInfo ?? file.fileInfo {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if showingOutput {
                    badge("OUTPUT")
                } else if showingSource {
                    badge("SOURCE")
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

    private func badge(_ title: String) -> some View {
        ZStack {
            Text("SOURCE").hidden()
            Text("OUTPUT").hidden()
            Text(title)
        }
            .font(AppFont.sectionLabel)
            .foregroundStyle(Color.brandAccent)
            .padding(.horizontal, 5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title.capitalized)
            // Drawn 2 pt above and below the label, but laid out at the
            // label's own height, which is less than the line's.
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.brandAccent.opacity(0.15))
                    .padding(.vertical, -2)
            )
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
