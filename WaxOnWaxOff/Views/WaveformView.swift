import SwiftUI

struct WaveformView: View {
    let waveformData: WaveformData?
    /// The file failed analysis, so no waveform is coming: show that instead
    /// of a spinner that never stops.
    var failed: Bool = false
    /// Draws the playhead and moves it on a click. nil draws neither.
    var playback: PlaybackController? = nil
    /// Where the loudest 3 s of the file shown starts, so a click on its ▼
    /// plays it.
    var loudestStart: TimeInterval? = nil
    /// Where the file shown clips, drops out and is silent, drawn over it.
    var findings = WaveformFindings()

    @Environment(\.colorScheme) private var colorScheme

    private let dbLevels: [Double] = [0, -6, -12, -24, -48]

    var body: some View {
        Group {
            if let data = waveformData {
                let stereo = data.channelCount >= 2
                HStack(spacing: 4) {
                    dbScale(sectionCount: stereo ? 2 : 1).frame(width: 32)
                    Group {
                        if stereo {
                            stereoView(data: data)
                        } else {
                            monoView(data: data)
                        }
                    }
                    .overlay {
                        if !findings.isEmpty {
                            FindingMarks(findings: findings, lanes: stereo ? 2 : 1)
                        }
                    }
                    .overlay {
                        if data.loudness != nil || playback != nil {
                            WaveformOverlay(map: data.loudness, playback: playback, loudestStart: loudestStart, findings: findings)
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if data.loudness != nil { LoudnessLegend().padding(4) }
                    }
                }
            } else if failed {
                Text("No waveform")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The heat map when short-term loudness is known: one gradient stop per
    /// bucket, at the same x the shape puts that bucket's peak. Otherwise
    /// (a file under 3 s) the plain accent-to-gold gradient.
    private func waveformFill(_ data: WaveformData) -> AnyShapeStyle {
        if let map = data.loudness, map.shortTerm.count > 1 {
            let n = CGFloat(map.shortTerm.count)
            let stops = map.shortTerm.indices.map { i in
                Gradient.Stop(
                    color: LoudnessColorScale.color(relativeLU: map.relative(i), scheme: colorScheme),
                    location: (CGFloat(i) + 0.5) / n
                )
            }
            return AnyShapeStyle(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
        }
        return AnyShapeStyle(LinearGradient(colors: [.brandAccent, Color(red: 0.918, green: 0.722, blue: 0.278)], startPoint: .leading, endPoint: .trailing))
    }

    private func monoView(data: WaveformData) -> some View {
        ZStack {
            dbGridLines
            WaveformShape(peaks: data.peaks)
                .fill(waveformFill(data))
        }
    }

    private func stereoView(data: WaveformData) -> some View {
        let fill = waveformFill(data)
        return VStack(spacing: 1) {
            channelView(peaks: data.channelPeaks[0], label: "L", fill: fill)
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(height: 1)
            channelView(peaks: data.channelPeaks[1], label: "R", fill: fill)
        }
    }

    private func channelView(peaks: [Float], label: String, fill: AnyShapeStyle) -> some View {
        ZStack(alignment: .topLeading) {
            dbGridLines
            WaveformShape(peaks: peaks)
                .fill(fill)
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .padding(.top, 3)
        }
    }

    // The dB scale column, drawn left of the waveform(s). In mono a single label set spans
    // the full canvas. In stereo the canvas is split into two stacked channel sections (see
    // stereoView), so the label set is drawn once per section — each with Y positions
    // computed relative to that section's height — so L (top) and R (bottom) each get their
    // own 0 / −6 / −12 / −24 / −48 anchored to their own waveform. A single full-height set
    // would leave R with no label at its 0 dBFS (the canvas midpoint).
    private func dbScale(sectionCount: Int) -> some View {
        GeometryReader { geometry in
            let h = geometry.size.height
            ZStack {
                if sectionCount == 2 {
                    // Match stereoView's VStack: two equal sections separated by a 1 px
                    // divider rect plus 1 px spacing on each side (3 px total).
                    let gap: CGFloat = 3
                    let sectionH = (h - gap) / 2
                    labelColumn(sectionHeight: sectionH, top: 0)
                    labelColumn(sectionHeight: sectionH, top: sectionH + gap)
                } else {
                    labelColumn(sectionHeight: h, top: 0)
                }
            }
        }
    }

    /// One dB label set (0, −6, −12, −24, −48, plus the mirrored 0 at the section bottom)
    /// positioned within a section of `sectionHeight` starting at vertical offset `top`.
    /// `visibleLabels` runs per call, so its minimum-pixel-gap guard applies within each
    /// channel's set independently.
    private func labelColumn(sectionHeight: CGFloat, top: CGFloat) -> some View {
        ForEach(visibleLabels(midY: sectionHeight / 2), id: \.db) { item in
            Text(formatDb(item.db))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .position(x: 16, y: top + item.y)

            if item.db == 0 {
                Text(formatDb(item.db))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .position(x: 16, y: top + (sectionHeight - item.y))
            }
        }
    }

    private func visibleLabels(midY: CGFloat) -> [(db: Double, y: CGFloat)] {
        let edge: CGFloat = 6    // keep label center this far from the view edge
        let minGap: CGFloat = 12 // minimum pixel gap between consecutive labels
        var result: [(db: Double, y: CGFloat)] = []
        for db in dbLevels {
            let amplitude = pow(10.0, db / 20.0)
            let y = max(edge, min((1 - amplitude) * midY, midY - edge))
            if let prev = result.last, y - prev.y < minGap { continue }
            result.append((db, y))
        }
        return result
    }

    private var dbGridLines: some View {
        GeometryReader { geometry in
            let midY = geometry.size.height / 2

            Path { path in
                path.move(to: CGPoint(x: 0, y: midY))
                path.addLine(to: CGPoint(x: geometry.size.width, y: midY))

                for db in dbLevels {
                    let amplitude = pow(10, db / 20)
                    let yOffset = (1 - amplitude) * midY

                    path.move(to: CGPoint(x: 0, y: yOffset))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: yOffset))

                    path.move(to: CGPoint(x: 0, y: geometry.size.height - yOffset))
                    path.addLine(to: CGPoint(x: geometry.size.width, y: geometry.size.height - yOffset))
                }
            }
            .stroke(Color.primary.opacity(0.15), lineWidth: 0.5)
        }
    }

    private func formatDb(_ db: Double) -> String {
        if db == 0 {
            return "0"
        }
        return String(format: "%.0f", db)
    }
}

/// What the analysis found in the file shown, for the waveform to draw.
struct WaveformFindings: Equatable {
    var clipping: StretchReport?
    var dropouts: StretchReport?
    var silence: StretchReport?

    init(clipping: StretchReport? = nil, dropouts: StretchReport? = nil, silence: StretchReport? = nil) {
        self.clipping = clipping
        self.dropouts = dropouts
        self.silence = silence
    }

    init(_ stats: AudioStats?) {
        self.init(clipping: stats?.clipping, dropouts: stats?.dropouts, silence: stats?.silence)
    }

    var isEmpty: Bool {
        clipping?.isEmpty != false && dropouts?.isEmpty != false && silence?.isEmpty != false
    }

    /// The file's length, to turn a place on the waveform into a time.
    var duration: TimeInterval? {
        [clipping, dropouts, silence].lazy.compactMap { $0?.duration }.first { $0 > 0 }
    }

    /// What the hover readout says about a time, such as "clipped" or
    /// "silent for 7.2 s". `tolerance` widens the short marks, which are
    /// drawn wider than they are.
    func notes(at time: TimeInterval, tolerance: TimeInterval) -> [String] {
        var notes: [String] = []
        if dropouts?.stretch(at: time, tolerance: tolerance) != nil { notes.append("dropout") }
        if clipping?.stretch(at: time, tolerance: tolerance) != nil { notes.append("clipped") }
        if let quiet = silence?.stretch(at: time) {
            let length = quiet.duration < 60
                ? String(format: "%.1f s", quiet.duration)
                : ClockTime.string(quiet.duration)
            notes.append("silent for " + length)
        }
        return notes
    }
}

/// Draws the findings over the waveform, each in a shape of its own:
///
/// - Silence: a faint wash, the whole height, since it is measured on the
///   channels together. Neutral, not a warning: on a track with one voice it
///   is mostly where the other person talks.
/// - Clipping: a red bar along both rails, where the clipped samples sit, over
///   a faint red wash, in the lane of the channel that clipped. A wash alone
///   reads as one more warm colour of the loudness heat map, whose loudest
///   stretches are orange already.
/// - Dropouts: a red line the height of the lane, through the gap.
///
/// L and R lanes in a stereo view; the whole height for a mono file and for
/// channels past the second, which the view draws no lane for. A mark is at
/// least 2 pt wide, since a stretch can be a few samples of an hour. Under
/// the overlay that takes clicks, so a click on a mark seeks there.
private struct FindingMarks: View {
    let findings: WaveformFindings
    let lanes: Int

    private static let railHeight: CGFloat = 3
    /// stereoView: two equal lanes around a 1 pt divider with 1 pt of spacing
    /// either side.
    private static let laneGap: CGFloat = 3

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let clipped = laneRects(findings.clipping, width: w, height: h)
            ZStack {
                Path { path in
                    for r in wholeHeightRects(findings.silence, width: w, height: h) { path.addRect(r) }
                }
                .fill(Color.primary.opacity(0.08))
                Path { path in for r in clipped { path.addRect(r) } }
                    .fill(Color.meterCritical.opacity(0.18))
                Path { path in
                    for r in clipped {
                        path.addRect(CGRect(x: r.minX, y: r.minY, width: r.width, height: Self.railHeight))
                        path.addRect(CGRect(x: r.minX, y: r.maxY - Self.railHeight, width: r.width, height: Self.railHeight))
                    }
                }
                .fill(Color.meterCritical)
                Path { path in
                    for r in laneRects(findings.dropouts, width: w, height: h) { path.addRect(r) }
                }
                .fill(Color.meterCritical.opacity(0.9))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One rectangle per channel's stretch, the height of that channel's lane.
    private func laneRects(_ report: StretchReport?, width w: CGFloat, height h: CGFloat) -> [CGRect] {
        guard let report, report.duration > 0, w > 0 else { return [] }
        let laneHeight = lanes == 2 ? (h - Self.laneGap) / 2 : h
        var rects: [CGRect] = []
        for (channel, stretches) in report.channels.enumerated() {
            let lane: CGFloat? = lanes == 2 && channel < 2 ? CGFloat(channel) : nil
            let top = lane.map { $0 * (laneHeight + Self.laneGap) } ?? 0
            let height = lane == nil ? h : laneHeight
            for stretch in stretches {
                rects.append(span(stretch, duration: report.duration, width: w, top: top, height: height))
            }
        }
        return rects
    }

    /// One rectangle per stretch of a report made on the channels together.
    private func wholeHeightRects(_ report: StretchReport?, width w: CGFloat, height h: CGFloat) -> [CGRect] {
        guard let report, report.duration > 0, w > 0 else { return [] }
        return report.stretches.map { span($0, duration: report.duration, width: w, top: 0, height: h) }
    }

    private func span(_ stretch: AudioStretch, duration: TimeInterval, width w: CGFloat, top: CGFloat, height: CGFloat) -> CGRect {
        let x0 = CGFloat(stretch.start / duration) * w
        let x1 = CGFloat(stretch.end / duration) * w
        let width = max(2, x1 - x0)
        return CGRect(x: (x0 + x1 - width) / 2, y: top, width: width, height: height)
    }
}

struct WaveformShape: Shape {
    let peaks: [Float]

    func path(in rect: CGRect) -> Path {
        var path = Path()

        guard !peaks.isEmpty else { return path }

        let sampleWidth = rect.width / CGFloat(peaks.count)
        let midY = rect.midY
        path.move(to: CGPoint(x: 0, y: midY))

        for (index, peak) in peaks.enumerated() {
            let x = CGFloat(index) * sampleWidth + sampleWidth / 2
            let height = CGFloat(peak) * rect.height / 2
            path.addLine(to: CGPoint(x: x, y: midY - height))
        }

        for (index, peak) in peaks.enumerated().reversed() {
            let x = CGFloat(index) * sampleWidth + sampleWidth / 2
            let height = CGFloat(peak) * rect.height / 2
            path.addLine(to: CGPoint(x: x, y: midY + height))
        }

        path.closeSubpath()

        return path
    }
}

/// Over the waveform: a marker on the loudest stretch and, while the pointer
/// hovers, a cursor line with a time and short-term loudness readout (both
/// from the heat map, so files of 3 s and more); the playhead; and a click to
/// move it. Its own view, so hover and playhead updates don't rebuild the
/// waveform's gradient.
private struct WaveformOverlay: View {
    let map: LoudnessMap?
    let playback: PlaybackController?
    let loudestStart: TimeInterval?
    var findings = WaveformFindings()
    @State private var hoverX: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack(alignment: .topLeading) {
                // Clicks and hover on a layer of their own, under the marker.
                // On the stack itself, the tap gesture would take in the ▼
                // button: one element the size of the waveform, with the
                // button's label and action, so a click anywhere played the
                // loudest stretch.
                Color.clear
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let point): hoverX = point.x
                        case .ended: hoverX = nil
                        }
                    }
                    .onTapGesture(coordinateSpace: .local) { point in
                        guard let playback, w > 0 else { return }
                        playback.seek(toFraction: Double(point.x / w))
                    }
                    .accessibilityHidden(true)
                if let playback {
                    Playhead(playback: playback, width: w, height: h)
                }
                if let map, let hottest = map.hottestBucket {
                    loudestMarker
                        .offset(x: (CGFloat(hottest) + 0.5) / CGFloat(map.shortTerm.count) * w - 9)
                }
                if let map, let x = hoverX, w > 0 {
                    let n = map.shortTerm.count
                    let bucket = min(n - 1, max(0, Int(x / w * CGFloat(n))))
                    let flip = x > w / 2
                    Rectangle()
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: 1, height: h)
                        .position(x: x, y: h / 2)
                        .allowsHitTesting(false)
                    readout(map: map, bucket: bucket, notes: notes(atX: x, width: w))
                        .frame(width: w, height: h, alignment: flip ? .topTrailing : .topLeading)
                        .offset(x: flip ? -(w - x) - 6 : x + 6, y: 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: w, height: h)
        }
    }

    /// ▼ over the loudest stretch: a button that plays it when playback is on
    /// hand, a plain mark otherwise.
    @ViewBuilder
    private var loudestMarker: some View {
        let mark = Image(systemName: "arrowtriangle.down.fill")
            .font(.system(size: 8))
            .foregroundStyle(.primary.opacity(0.75))
            .frame(width: 18, height: 12)
            .contentShape(Rectangle())
        if let playback, let loudestStart {
            Button { playback.play(from: loudestStart) } label: { mark }
                .buttonStyle(.plain)
                .help("The loudest stretch. Click to play it.")
                .accessibilityLabel("Play the loudest stretch")
        } else {
            mark.accessibilityLabel("Loudest stretch")
        }
    }

    /// What the findings say about the place under the pointer. A mark is
    /// drawn at least 2 pt wide, so anything within 1 pt either side counts.
    private func notes(atX x: CGFloat, width w: CGFloat) -> [String] {
        guard let duration = findings.duration, w > 0 else { return [] }
        let secondsPerPoint = duration / Double(w)
        return findings.notes(at: Double(x / w) * duration, tolerance: secondsPerPoint)
    }

    private func readout(map: LoudnessMap, bucket: Int, notes: [String]) -> some View {
        let lufs = map.shortTerm[bucket]
        let rel = map.relative(bucket)
        let time = ClockTime.string(Double(bucket) * map.bucketSeconds)
        // Pauses read −120 LUFS or so; below −70 there is nothing to measure.
        // "silent for …" says it already when the pointer is in a silence.
        let silentNote = notes.contains { $0.hasPrefix("silent") }
        let level = lufs > -70 ? String(format: "%.1f LUFS  %+.1f LU", lufs, rel) : (silentNote ? nil : "silence")
        return Text(([time, level].compactMap { $0 } + notes).joined(separator: "  "))
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.primary)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// What the heat map's colours mean.
private struct LoudnessLegend: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            Text(String(format: "%+.0f", LoudnessColorScale.range.lowerBound))
            Capsule()
                .fill(LinearGradient(gradient: LoudnessColorScale.gradient(for: colorScheme), startPoint: .leading, endPoint: .trailing))
                .frame(width: 56, height: 6)
            Text(String(format: "%+.0f LU", LoudnessColorScale.range.upperBound))
        }
        .font(.system(size: 9, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
        .help("Colour shows short-term loudness (3 s windows) against this file's integrated loudness. ▼ marks the loudest stretch.")
    }
}

/// The line where playback stands, drawn while it plays or once it has moved
/// from the start. It reads the live position every frame while playing.
private struct Playhead: View {
    let playback: PlaybackController
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if playback.isPlaying || playback.anchor > 0 {
            TimelineView(.animation(paused: !playback.isPlaying)) { _ in
                let duration = playback.duration
                let x = duration > 0 ? CGFloat(playback.currentTime() / duration) * width : 0
                Rectangle()
                    .fill(Color.primary.opacity(0.9))
                    .frame(width: 1.5, height: height)
                    .position(x: min(max(0.75, x), width - 0.75), y: height / 2)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

#Preview {
    let peaks: [Float] = [0.8, 0.5, 0.9, 0.3, 0.7, 0.6, 0.4]
    WaveformView(waveformData: WaveformData(samples: [], peaks: peaks, channelPeaks: [peaks], channelCount: 1))
        .frame(height: 100)
        .padding()
}
