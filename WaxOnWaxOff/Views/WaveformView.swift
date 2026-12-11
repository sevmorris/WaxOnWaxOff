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
    /// The stretch shown, and what zooms it. nil shows the whole file and
    /// cannot zoom.
    var viewport: WaveformViewport? = nil
    /// The file shown, read for its samples at the closest zoom.
    var url: URL? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    /// The waveform or the spectrogram, from the View menu.
    @AppStorage(WaveformDisplay.storageKey, store: .app) private var display: WaveformDisplay = .waveform
    /// Samples read from the file for the closest zoom.
    @State private var samples: WaveformSamples?
    /// The spectrogram read from the file for the window shown, once the
    /// stored columns are too coarse for it.
    @State private var stretch: SpectrogramStretch?
    @State private var laneWidth: CGFloat = 0

    private let dbLevels: [Double] = [0, -6, -12, -24, -48]

    var body: some View {
        Group {
            if let data = waveformData {
                let stereo = data.channelCount >= 2
                let window = timeWindow(data)
                let spectrogram = shownSpectrogram(data)
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Group {
                            if let spectrogram {
                                FrequencyScale(bands: spectrogram.bands, sectionCount: stereo ? 2 : 1)
                            } else {
                                dbScale(sectionCount: stereo ? 2 : 1)
                            }
                        }
                        .frame(width: 32)
                        lanes(data: data, stereo: stereo, window: window, spectrogram: spectrogram)
                    }
                    if let viewport, viewport.isZoomed {
                        HStack(spacing: 4) {
                            Color.clear.frame(width: 32, height: 1)
                            VStack(spacing: 2) {
                                TimeRuler(window: window).frame(height: 14)
                                WaveformOverview(peaks: data.peaks, viewport: viewport, playback: playback)
                                    .frame(height: 18)
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                            }
                        }
                        .padding(.bottom, 4)
                        .padding(.trailing, 4)
                    }
                }
                .onChange(of: data.detail?.duration, initial: true) { _, duration in
                    if let duration, duration > 0 { viewport?.duration = duration }
                }
                .onChange(of: viewport?.isZoomed) { _, zoomed in
                    if zoomed != true { samples = nil }
                }
                .onChange(of: playback?.anchor) { _, anchor in
                    // A seek while paused, such as ← and →, brings the view
                    // along; while playing, the loop below does.
                    if let anchor, playback?.isPlaying == false { viewport?.follow(anchor) }
                }
                .task(id: followKey) {
                    guard let playback, let viewport, playback.isPlaying, viewport.isZoomed else { return }
                    while !Task.isCancelled {
                        viewport.follow(playback.currentTime())
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
                .task(id: sampleRequest(data)) {
                    guard let request = sampleRequest(data) else { return }
                    let loaded = try? await Task.detached(priority: .userInitiated) {
                        try WaveformSamples.read(url: request.url, start: request.start, count: request.count)
                    }.value
                    guard !Task.isCancelled, let loaded else { return }
                    samples = loaded
                }
                .task(id: stretchRequest(spectrogram, window: window)) {
                    guard let request = stretchRequest(spectrogram, window: window) else { return }
                    // Detached, so the read is off the main actor; cancelled
                    // with this task, so a zoom that moves on stops it.
                    let job = Task.detached(priority: .userInitiated) {
                        try SpectrogramStretch.compute(url: request.url, start: request.start, end: request.end, columns: request.columns)
                    }
                    let loaded = try? await withTaskCancellationHandler {
                        try await job.value
                    } onCancel: {
                        job.cancel()
                    }
                    guard !Task.isCancelled, let loaded else { return }
                    stretch = loaded
                }
                .onChange(of: url) { _, _ in stretch = nil }
                .onChange(of: display) { _, shown in
                    if shown != .spectrogram { stretch = nil }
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

    /// The lanes with everything drawn over them, and the pinch and scroll
    /// that zoom them. With `spectrogram`, its lanes instead of the
    /// waveform's, and its frequency and level in the hover readout.
    private func lanes(data: WaveformData, stereo: Bool, window: TimeWindow, spectrogram: Spectrogram?) -> some View {
        let shownStretch = spectrogram.flatMap { fittingStretch($0, window: window) }
        return Group {
            if let spectrogram {
                SpectrogramLanes(spectrogram: spectrogram, window: window, stretch: shownStretch)
            } else {
                waveformLanes(data: data, stereo: stereo, window: window)
            }
        }
        .overlay {
            if !findings.isEmpty {
                FindingMarks(findings: findings, lanes: stereo ? 2 : 1, window: window)
            }
        }
        .overlay {
            if data.loudness != nil || playback != nil || spectrogram != nil {
                WaveformOverlay(
                    map: data.loudness,
                    playback: playback,
                    loudestStart: loudestStart,
                    findings: findings,
                    window: window,
                    spectrogram: spectrogram.map { SpectrogramProbe(spectrogram: $0, stretch: shownStretch) }
                )
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if spectrogram != nil {
                SpectrogramLegend().padding(4)
            } else if data.loudness != nil {
                LoudnessLegend().padding(4)
            }
        }
        .background {
            if let viewport, data.detail != nil {
                WaveformScrollCatcher(
                    onZoom: { factor, fraction in
                        viewport.zoom(by: factor, around: viewport.visibleStart + fraction * viewport.visibleSpan)
                        viewport.holdFollow = playback?.isPlaying == true
                    },
                    onPan: { points in
                        guard laneWidth > 0 else { return }
                        viewport.pan(by: points / laneWidth * viewport.visibleSpan)
                        viewport.holdFollow = playback?.isPlaying == true
                    },
                    onSmartZoom: { fraction in
                        if viewport.isZoomed {
                            viewport.reset()
                        } else {
                            viewport.zoom(by: 0.125, around: fraction * viewport.duration)
                            viewport.holdFollow = playback?.isPlaying == true
                        }
                    },
                    isZoomed: { viewport.isZoomed }
                )
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { laneWidth = $0 }
    }

    private func waveformLanes(data: WaveformData, stereo: Bool, window: TimeWindow) -> some View {
        let fill = waveformFill(data, window: window)
        return Group {
            if stereo {
                VStack(spacing: 1) {
                    channelView(data: data, channel: 0, label: "L", fill: fill, window: window)
                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(height: 1)
                    channelView(data: data, channel: 1, label: "R", fill: fill, window: window)
                }
            } else {
                ZStack {
                    dbGridLines
                    WaveformLane(data: data, channel: 0, window: window, samples: samples, fill: fill)
                }
            }
        }
    }

    /// The spectrogram, when the View menu shows it and the analysis made
    /// one; otherwise nil, and the waveform shows.
    private func shownSpectrogram(_ data: WaveformData) -> Spectrogram? {
        display == .spectrogram ? data.spectrogram : nil
    }

    /// The stretch read from the file, when it is the one to draw: the one
    /// for this window, or until that is read, one that still covers it more
    /// finely than the stored columns.
    private func fittingStretch(_ spectrogram: Spectrogram, window: TimeWindow) -> SpectrogramStretch? {
        guard let stretch, let url,
              stretch.isFiner(url: url, spectrogram: spectrogram, window: window) else { return nil }
        return stretch
    }

    /// The stretch of spectrogram to read from the file, when the stored
    /// columns are too coarse for the window and none on hand fits it.
    private func stretchRequest(_ spectrogram: Spectrogram?, window: TimeWindow) -> SpectrogramStretch.Request? {
        guard let spectrogram, let url, laneWidth > 0 else { return nil }
        return SpectrogramStretch.request(url: url, spectrogram: spectrogram, window: window, width: Double(laneWidth), current: stretch)
    }

    /// The stretch drawn: the viewport's window once zoomed, the whole file
    /// otherwise.
    private func timeWindow(_ data: WaveformData) -> TimeWindow {
        let duration = data.detail?.duration ?? findings.duration ?? playback?.duration ?? 0
        if let viewport, viewport.isZoomed, data.detail != nil {
            return TimeWindow(start: viewport.visibleStart, span: viewport.visibleSpan)
        }
        return TimeWindow(start: 0, span: duration)
    }

    private struct FollowKey: Equatable {
        let playing: Bool
        let zoomed: Bool
    }

    private var followKey: FollowKey {
        FollowKey(playing: playback?.isPlaying == true, zoomed: viewport?.isZoomed == true)
    }

    struct SampleRequest: Equatable {
        let url: URL
        let start: Int
        let count: Int
    }

    /// The samples to read when the view is closer than one bin of the
    /// detail to a point and the window it shows is not read yet: the window
    /// and a half-window either side, on a half-window grid, so a small pan
    /// reads nothing and a long one reads once per half-window.
    private func sampleRequest(_ data: WaveformData) -> SampleRequest? {
        guard shownSpectrogram(data) == nil,
              let url, let detail = data.detail, let viewport, viewport.isZoomed, laneWidth > 0 else { return nil }
        let rate = detail.sampleRate
        let first = Int((viewport.visibleStart * rate).rounded(.down))
        let last = Int((viewport.visibleEnd * rate).rounded(.up))
        let frames = max(1, last - first)
        guard Double(frames) / Double(laneWidth) < Double(detail.framesPerBin) else { return nil }
        if let samples, samples.covers(url: url, start: first, end: min(last, detail.frameCount)) { return nil }
        let grid = max(1, frames / 2)
        let start = max(0, ((first - frames / 2) / grid) * grid)
        return SampleRequest(url: url, start: start, count: 2 * frames + 2 * grid)
    }

    /// The heat map when short-term loudness is known: one gradient stop per
    /// bucket in view, at that bucket's middle, and the colour at each edge.
    /// Otherwise (a file under 3 s) the plain accent-to-gold gradient.
    private func waveformFill(_ data: WaveformData, window: TimeWindow) -> Gradient {
        guard let map = data.loudness, map.shortTerm.count > 1, map.bucketSeconds > 0, window.span > 0 else {
            return Gradient(colors: [.brandAccent, Color(red: 0.918, green: 0.722, blue: 0.278)])
        }
        let n = map.shortTerm.count
        func color(_ i: Int) -> Color {
            LoudnessColorScale.color(relativeLU: map.relative(min(n - 1, max(0, i))), scheme: colorScheme)
        }
        let first = Int((window.start / map.bucketSeconds - 0.5).rounded(.up))
        let last = Int((window.end / map.bucketSeconds - 0.5).rounded(.down))
        var stops = [Gradient.Stop(color: color(Int(window.start / map.bucketSeconds)), location: 0)]
        if first <= last {
            for i in max(0, first)...min(n - 1, last) {
                let location = ((Double(i) + 0.5) * map.bucketSeconds - window.start) / window.span
                stops.append(Gradient.Stop(color: color(i), location: CGFloat(min(max(location, 0), 1))))
            }
        }
        stops.append(Gradient.Stop(color: color(Int(window.end / map.bucketSeconds)), location: 1))
        return Gradient(stops: stops)
    }

    private func channelView(data: WaveformData, channel: Int, label: String, fill: Gradient, window: TimeWindow) -> some View {
        ZStack(alignment: .topLeading) {
            dbGridLines
            WaveformLane(data: data, channel: channel, window: window, samples: samples, fill: fill)
            Text(label)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
                .padding(.top, 3)
        }
    }

    // The dB scale column, drawn left of the waveform(s). In mono a single label set spans
    // the full canvas. In stereo the canvas is split into two stacked channel sections (see
    // lanes), so the label set is drawn once per section — each with Y positions
    // computed relative to that section's height — so L (top) and R (bottom) each get their
    // own 0 / −6 / −12 / −24 / −48 anchored to their own waveform. A single full-height set
    // would leave R with no label at its 0 dBFS (the canvas midpoint).
    private func dbScale(sectionCount: Int) -> some View {
        GeometryReader { geometry in
            let h = geometry.size.height
            ZStack {
                if sectionCount == 2 {
                    // Match the stereo lanes' VStack: two equal sections separated by a 1 px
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

/// One channel's waveform over a stretch of time. From the detail: each
/// pixel column's lowest and highest sample, signed, so clipping shows on the
/// rail it hit. Closer than one bin of the detail to a point, from samples
/// read from the file, and closer than two samples to a column, a line
/// through the samples themselves. Without detail (previews), the overview's
/// peaks across the whole width.
private struct WaveformLane: View {
    let data: WaveformData
    let channel: Int
    let window: TimeWindow
    let samples: WaveformSamples?
    let fill: Gradient

    var body: some View {
        if let detail = data.detail {
            Canvas { context, size in
                draw(detail: detail, in: &context, size: size)
            }
            .accessibilityHidden(true)
        } else {
            WaveformShape(peaks: channel < data.channelPeaks.count && data.channelCount >= 2 ? data.channelPeaks[channel] : data.peaks)
                .fill(LinearGradient(gradient: fill, startPoint: .leading, endPoint: .trailing))
        }
    }

    private func draw(detail: WaveformDetail, in context: inout GraphicsContext, size: CGSize) {
        let w = Double(size.width)
        let h = Double(size.height)
        guard w > 0, h > 0, window.span > 0, detail.sampleRate > 0 else { return }
        let scale = Double(context.environment.displayScale)
        let columns = max(1, Int((w * scale).rounded()))
        let f0 = window.start * detail.sampleRate
        let f1 = window.end * detail.sampleRate
        let framesPerPoint = (f1 - f0) / w
        let mid = h / 2
        let shading = GraphicsContext.Shading.linearGradient(fill, startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
        func y(_ v: Float) -> Double { mid - Double(min(max(v, -1), 1)) * mid }

        let fromSamples: WaveformSamples? = {
            guard framesPerPoint < Double(detail.framesPerBin), let samples,
                  samples.covers(url: samples.url, start: Int(f0.rounded(.down)), end: min(Int(f1.rounded(.up)), detail.frameCount)),
                  samples.channels.indices.contains(channel) else { return nil }
            return samples
        }()

        if let s = fromSamples, (f1 - f0) / Double(columns) < 2 {
            // Fewer than two samples a column: a line through the samples.
            let values = s.channels[channel]
            let i0 = max(s.startFrame, Int(f0.rounded(.down)))
            let i1 = min(s.endFrame - 1, Int(f1.rounded(.up)))
            guard i0 <= i1 else { return }
            var line = Path()
            for i in i0...i1 {
                let point = CGPoint(x: (Double(i) - f0) / (f1 - f0) * w, y: y(values[i - s.startFrame]))
                i == i0 ? line.move(to: point) : line.addLine(to: point)
            }
            context.stroke(line, with: shading, lineWidth: 1.25)
            if w / (f1 - f0) >= 6 {
                var dots = Path()
                for i in i0...i1 {
                    let x = (Double(i) - f0) / (f1 - f0) * w
                    dots.addEllipse(in: CGRect(x: x - 1.5, y: y(values[i - s.startFrame]) - 1.5, width: 3, height: 3))
                }
                context.fill(dots, with: shading)
            }
            return
        }

        let (low, high) = fromSamples?.columns(channel: channel, start: f0, end: f1, count: columns)
            ?? detail.columns(channel: channel, start: f0, end: f1, count: columns)
        // At least a hairline in each column, so silence still reads as a line.
        let minimum = 1 / scale
        var tops = [Double](repeating: 0, count: columns)
        var bottoms = [Double](repeating: 0, count: columns)
        for c in 0..<columns {
            var top = y(high[c])
            var bottom = y(low[c])
            if bottom - top < minimum {
                let centre = (top + bottom) / 2
                top = centre - minimum / 2
                bottom = centre + minimum / 2
            }
            tops[c] = top
            bottoms[c] = bottom
        }
        func x(_ c: Int) -> Double { (Double(c) + 0.5) / Double(columns) * w }
        var path = Path()
        path.move(to: CGPoint(x: 0, y: tops[0]))
        for c in 0..<columns { path.addLine(to: CGPoint(x: x(c), y: tops[c])) }
        path.addLine(to: CGPoint(x: w, y: tops[columns - 1]))
        path.addLine(to: CGPoint(x: w, y: bottoms[columns - 1]))
        for c in stride(from: columns - 1, through: 0, by: -1) { path.addLine(to: CGPoint(x: x(c), y: bottoms[c])) }
        path.addLine(to: CGPoint(x: 0, y: bottoms[0]))
        path.closeSubpath()
        context.fill(path, with: shading)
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
/// - Dropouts: a red line the height of the lane, through the gap. Zoomed in
///   far enough that the gap is wider than a few points, a faint red wash
///   between a red line at each edge, so the gap itself shows.
///
/// L and R lanes in a stereo view; the whole height for a mono file and for
/// channels past the second, which the view draws no lane for. A mark is at
/// least 2 pt wide, since a stretch can be a few samples of an hour. Only the
/// stretches in the window shown are drawn. Under the overlay that takes
/// clicks, so a click on a mark seeks there.
private struct FindingMarks: View {
    let findings: WaveformFindings
    let lanes: Int
    let window: TimeWindow

    private static let railHeight: CGFloat = 3
    /// Dropouts up to this wide are drawn solid; wider ones as their edges.
    private static let solidWidth: CGFloat = 4
    private static let edgeWidth: CGFloat = 1.5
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
                // A dropout is a line while it is narrow. Zoomed in until it
                // is wider than a few points, a solid mark would hide the gap
                // it marks, so it becomes a faint wash between two lines.
                let gaps = laneRects(findings.dropouts, width: w, height: h)
                Path { path in
                    for r in gaps where r.width > Self.solidWidth { path.addRect(r) }
                }
                .fill(Color.meterCritical.opacity(0.15))
                Path { path in
                    for r in gaps {
                        if r.width > Self.solidWidth {
                            path.addRect(CGRect(x: r.minX, y: r.minY, width: Self.edgeWidth, height: r.height))
                            path.addRect(CGRect(x: r.maxX - Self.edgeWidth, y: r.minY, width: Self.edgeWidth, height: r.height))
                        } else {
                            path.addRect(r)
                        }
                    }
                }
                .fill(Color.meterCritical.opacity(0.9))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One rectangle per channel's stretch, the height of that channel's lane.
    private func laneRects(_ report: StretchReport?, width w: CGFloat, height h: CGFloat) -> [CGRect] {
        guard let report, window.span > 0, w > 0 else { return [] }
        let laneHeight = lanes == 2 ? (h - Self.laneGap) / 2 : h
        var rects: [CGRect] = []
        for (channel, stretches) in report.channels.enumerated() {
            let lane: CGFloat? = lanes == 2 && channel < 2 ? CGFloat(channel) : nil
            let top = lane.map { $0 * (laneHeight + Self.laneGap) } ?? 0
            let height = lane == nil ? h : laneHeight
            for stretch in stretches where inView(stretch) {
                rects.append(span(stretch, width: w, top: top, height: height))
            }
        }
        return rects
    }

    /// One rectangle per stretch of a report made on the channels together.
    private func wholeHeightRects(_ report: StretchReport?, width w: CGFloat, height h: CGFloat) -> [CGRect] {
        guard let report, window.span > 0, w > 0 else { return [] }
        return report.stretches.filter(inView).map { span($0, width: w, top: 0, height: h) }
    }

    private func inView(_ stretch: AudioStretch) -> Bool {
        stretch.end >= window.start && stretch.start <= window.end
    }

    private func span(_ stretch: AudioStretch, width w: CGFloat, top: CGFloat, height: CGFloat) -> CGRect {
        let x0 = CGFloat(window.x(at: stretch.start, width: Double(w)))
        let x1 = CGFloat(window.x(at: stretch.end, width: Double(w)))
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
/// from the heat map, so files of 3 s and more), or over the spectrogram, a
/// time, frequency and level readout; the playhead; and a click to move it.
/// Its own view, so hover and playhead updates don't rebuild the waveform's
/// gradient or the spectrogram's image.
private struct WaveformOverlay: View {
    let map: LoudnessMap?
    let playback: PlaybackController?
    let loudestStart: TimeInterval?
    var findings = WaveformFindings()
    let window: TimeWindow
    /// Reads the spectrogram under the pointer, when it shows in place of the
    /// waveform: the readout gives frequency and level, not loudness.
    var spectrogram: SpectrogramProbe? = nil
    @State private var hover: CGPoint?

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
                        case .active(let point): hover = point
                        case .ended: hover = nil
                        }
                    }
                    .onTapGesture(coordinateSpace: .local) { point in
                        guard let playback, w > 0 else { return }
                        playback.seek(to: window.time(atX: Double(point.x), width: Double(w)))
                    }
                    .accessibilityHidden(true)
                if let playback {
                    Playhead(playback: playback, window: window, width: w, height: h, onSpectrogram: spectrogram != nil)
                }
                if let map, let hottest = map.hottestBucket {
                    let x = CGFloat(window.x(at: (Double(hottest) + 0.5) * map.bucketSeconds, width: Double(w)))
                    if x >= 0, x <= w {
                        loudestMarker.offset(x: x - 9)
                    }
                }
                if let point = hover, w > 0, map != nil || spectrogram != nil {
                    let x = point.x
                    let time = window.time(atX: Double(x), width: Double(w))
                    let notes = notes(atX: x, width: w)
                    let level = spectrogram.map { $0.reading(time: time, y: Double(point.y), height: Double(h)) }
                        ?? map.flatMap { loudness($0, at: time, notes: notes) }
                    let flip = x > w / 2
                    Rectangle()
                        .fill(spectrogram == nil ? Color.primary.opacity(0.45) : Color.white.opacity(0.6))
                        .frame(width: 1, height: h)
                        .position(x: x, y: h / 2)
                        .allowsHitTesting(false)
                    readout(time: time, secondsPerPoint: window.span / Double(w), level: level, notes: notes)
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
            // White with a dark edge over the spectrogram, as the playhead is.
            .foregroundStyle(spectrogram == nil ? AnyShapeStyle(.primary.opacity(0.75)) : AnyShapeStyle(Color.white))
            .shadow(color: spectrogram == nil ? .clear : .black.opacity(0.7), radius: 1)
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
        guard findings.duration != nil, w > 0 else { return [] }
        let secondsPerPoint = window.span / Double(w)
        return findings.notes(at: window.time(atX: Double(x), width: Double(w)), tolerance: secondsPerPoint)
    }

    /// The short-term loudness at `time`, from the heat map.
    private func loudness(_ map: LoudnessMap, at time: TimeInterval, notes: [String]) -> String? {
        let n = map.shortTerm.count
        guard n > 0 else { return nil }
        let bucket = min(n - 1, max(0, Int(time / map.bucketSeconds)))
        let lufs = map.shortTerm[bucket]
        // Pauses read −120 LUFS or so; below −70 there is nothing to measure.
        // "silent for …" says it already when the pointer is in a silence.
        let silentNote = notes.contains { $0.hasPrefix("silent") }
        return lufs > -70 ? String(format: "%.1f LUFS  %+.1f LU", lufs, map.relative(bucket)) : (silentNote ? nil : "silence")
    }

    /// The time under the pointer, to about a point of the view: whole
    /// seconds for the whole file, down to milliseconds zoomed in. Then the
    /// loudness there, or the spectrogram's frequency and level, and what the
    /// findings say.
    private func readout(time seconds: TimeInterval, secondsPerPoint: Double, level: String?, notes: [String]) -> some View {
        let time = TimeRulerScale.label(seconds, secondsPerPoint: secondsPerPoint)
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
/// from the start. It reads the live position every frame while playing, and
/// draws nothing while the playhead is outside a zoomed window.
private struct Playhead: View {
    let playback: PlaybackController
    let window: TimeWindow
    let width: CGFloat
    let height: CGFloat
    /// White with a dark edge over the spectrogram, whose quiet parts are
    /// black, where the primary colour of light mode would vanish.
    var onSpectrogram = false

    var body: some View {
        if playback.isPlaying || playback.anchor > 0 {
            TimelineView(.animation(paused: !playback.isPlaying)) { _ in
                let x = CGFloat(window.x(at: playback.currentTime(), width: Double(width)))
                // Out of the window when zoomed: drawn nowhere, rather than
                // pinned to an edge where it would mark the wrong time.
                Rectangle()
                    .fill(onSpectrogram ? Color.white : Color.primary.opacity(0.9))
                    .frame(width: 1.5, height: height)
                    .shadow(color: onSpectrogram ? .black.opacity(0.7) : .clear, radius: 1)
                    .position(x: min(max(0.75, x), width - 0.75), y: height / 2)
                    .opacity(x >= -1 && x <= width + 1 ? 1 : 0)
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
