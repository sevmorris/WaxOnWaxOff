import SwiftUI

/// What the waveform panel draws: the file's waveform or its spectrogram.
/// Chosen in the View menu and kept in defaults, for both modes.
nonisolated enum WaveformDisplay: String, CaseIterable, Sendable {
    case waveform
    case spectrogram

    static let storageKey = "waveformDisplay"
}

/// The spectrogram of each channel over the window shown, a lane each as the
/// waveform has: L above R for a stereo file. Time runs across as on the
/// waveform; frequency runs up, on a log scale from 20 Hz to Nyquist; colour
/// is the level, from black at −120 dBFS to pale yellow at 0.
///
/// It draws the columns the analysis pass kept until they are wider than two
/// points, and then the stretch the waveform view reads from the file, once
/// it is in (`SpectrogramStretch`). While a new stretch is read after a zoom
/// or pan, the last one stays on screen if it covers the window and is finer
/// than the stored columns.
struct SpectrogramLanes: View {
    let spectrogram: Spectrogram
    let window: TimeWindow
    /// Read from the file for this window, or nil to draw the stored columns.
    let stretch: SpectrogramStretch?
    @State private var images = SpectrogramImageCache()

    var body: some View {
        if spectrogram.channelCount >= 2 {
            // As the waveform's stereo lanes: a 1 pt divider with 1 pt either
            // side, which the marks and the hover readout count on.
            VStack(spacing: 1) {
                lane(0, label: "L")
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 1)
                lane(1, label: "R")
            }
        } else {
            lane(0, label: nil)
        }
    }

    private func lane(_ channel: Int, label: String?) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                draw(channel: channel, in: &context, size: size)
            }
            .accessibilityHidden(true)
            if let label {
                Text(label)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.75))
                    .shadow(color: .black.opacity(0.6), radius: 1)
                    .padding(.leading, 4)
                    .padding(.top, 3)
            }
        }
    }

    private func draw(channel: Int, in context: inout GraphicsContext, size: CGSize) {
        let w = Double(size.width)
        let h = Double(size.height)
        let rate = spectrogram.sampleRate
        guard w > 0, h > 0, window.span > 0, rate > 0 else { return }
        let f0 = window.start * rate
        let f1 = window.end * rate
        func x(_ frame: Double) -> Double { (frame - f0) / (f1 - f0) * w }

        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(SpectrogramColors.color(level: 0)))
        if let stretch, let image = images.image(for: stretch, channel: channel) {
            draw(image, in: &context, rect: CGRect(x: x(stretch.start), y: 0, width: x(stretch.end) - x(stretch.start), height: h))
        } else if let image = images.image(for: spectrogram, channel: channel) {
            // The stored columns in view, and one either side for the
            // smoothing to blend with.
            let perColumn = Double(spectrogram.framesPerColumn)
            let c0 = max(0, Int((f0 / perColumn).rounded(.down)) - 1)
            let c1 = min(spectrogram.columnCount, Int((f1 / perColumn).rounded(.up)) + 1)
            guard c0 < c1, let part = image.cropping(to: CGRect(x: c0, y: 0, width: c1 - c0, height: image.height)) else { return }
            draw(part, in: &context, rect: CGRect(x: x(Double(c0) * perColumn), y: 0, width: x(Double(c1) * perColumn) - x(Double(c0) * perColumn), height: h))
        }

        // Faint lines at the frequencies the scale labels.
        var grid = Path()
        for tick in FrequencyScale.ticks(bands: spectrogram.bands, height: CGFloat(h)) {
            grid.move(to: CGPoint(x: 0, y: tick.y))
            grid.addLine(to: CGPoint(x: CGFloat(w), y: tick.y))
        }
        context.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 0.5)
    }

    private func draw(_ image: CGImage, in context: inout GraphicsContext, rect: CGRect) {
        guard rect.width > 0 else { return }
        context.draw(Image(decorative: image, scale: 1).interpolation(.medium), in: rect)
    }
}

/// Images of the spectrogram on screen and of the stretch read for it, made
/// once and drawn at every zoom and pan: one a channel, a pixel a column and a
/// row a band. Holds one spectrogram and one stretch at a time.
final class SpectrogramImageCache {
    private var storedID: UUID?
    private var stored: [Int: CGImage] = [:]
    private var stretchID: UUID?
    private var stretched: [Int: CGImage] = [:]

    // The implicit MainActor deinit of a class in a MainActor-default target
    // aborts on macOS 15 when the last release happens outside a task.
    nonisolated deinit {}

    func image(for spectrogram: Spectrogram, channel: Int) -> CGImage? {
        if storedID != spectrogram.id {
            storedID = spectrogram.id
            stored = [:]
        }
        if let image = stored[channel] { return image }
        guard spectrogram.levels.indices.contains(channel),
              let image = SpectrogramColors.image(levels: spectrogram.levels[channel], columns: spectrogram.columnCount)
        else { return nil }
        stored[channel] = image
        return image
    }

    func image(for stretch: SpectrogramStretch, channel: Int) -> CGImage? {
        if stretchID != stretch.id {
            stretchID = stretch.id
            stretched = [:]
        }
        if let image = stretched[channel] { return image }
        guard stretch.levels.indices.contains(channel),
              let image = SpectrogramColors.image(levels: stretch.levels[channel], columns: stretch.columnCount)
        else { return nil }
        stretched[channel] = image
        return image
    }
}

/// The spectrogram's colours: dark to bright, from black through purple,
/// red and orange to pale yellow. Five colours of matplotlib's inferno map,
/// blended in OKLab, a space in which equal steps look equally far apart, so
/// each half-dB step of level is about as visible as any other.
nonisolated enum SpectrogramColors {
    private static let anchors: [SIMD3<Double>] = [
        SIMD3(0x00, 0x00, 0x04), SIMD3(0x42, 0x0A, 0x68), SIMD3(0x93, 0x26, 0x67),
        SIMD3(0xDD, 0x51, 0x3A), SIMD3(0xFC, 0xFF, 0xA4),
    ].map { $0 / 255 }

    /// One colour for each level from 0 to `Spectrogram.topLevel`, as sRGB
    /// bytes packed for an RGBX pixel.
    static let table: [UInt32] = (0...Int(Spectrogram.topLevel)).map { level in
        let c = rgb(at: Double(level) / Double(Spectrogram.topLevel))
        func byte(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.x) | byte(c.y) << 8 | byte(c.z) << 16 | 0xFF << 24
    }

    static func color(level: UInt8) -> Color {
        let c = rgb(at: Double(min(level, Spectrogram.topLevel)) / Double(Spectrogram.topLevel))
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    static var gradient: Gradient {
        Gradient(colors: stride(from: 0.0, through: 1.0, by: 1.0 / 8).map { t in
            let c = rgb(at: t)
            return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
        })
    }

    /// The colour a fraction `t` of the way from dark to bright, as sRGB.
    static func rgb(at t: Double) -> SIMD3<Double> {
        let scaled = min(max(t, 0), 1) * Double(anchors.count - 1)
        let i = min(Int(scaled), anchors.count - 2)
        let f = scaled - Double(i)
        let a = oklab(anchors[i])
        let b = oklab(anchors[i + 1])
        let c = srgb(oklab: a + (b - a) * f)
        return SIMD3(min(max(c.x, 0), 1), min(max(c.y, 0), 1), min(max(c.z, 0), 1))
    }

    /// An image of `columns` columns of levels, a pixel each, laid out as a
    /// `Spectrogram` keeps them, with the highest band in the top row.
    static func image(levels: [UInt8], columns: Int) -> CGImage? {
        let bands = Spectrogram.bandCount
        guard columns > 0, levels.count >= columns * bands,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt32](repeating: 0, count: columns * bands)
        let top = Int(Spectrogram.topLevel)
        table.withUnsafeBufferPointer { table in
            levels.withUnsafeBufferPointer { l in
                pixels.withUnsafeMutableBufferPointer { p in
                    for c in 0..<columns {
                        let column = c * bands
                        for b in 0..<bands {
                            p[(bands - 1 - b) * columns + c] = table[min(Int(l[column + b]), top)]
                        }
                    }
                }
            }
        }
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: columns,
            height: bands,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: columns * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // OKLab, after Björn Ottosson's reference conversion.

    private static func oklab(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(c.x), g = linear(c.y), b = linear(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func srgb(oklab c: SIMD3<Double>) -> SIMD3<Double> {
        let l_ = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z
        let m_ = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z
        let s_ = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        func gamma(_ v: Double) -> Double {
            let v = min(max(v, 0), 1)
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return SIMD3(
            gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }
}

/// The frequency scale left of the spectrogram, in place of the waveform's
/// dB scale: a set of labels for each lane, L and R each with their own.
struct FrequencyScale: View {
    let bands: SpectrogramBands
    let sectionCount: Int

    /// Labelled first, then filled in where there is room.
    static let frequencies: [[Double]] = [
        [100, 1_000, 10_000],
        [50, 500, 5_000],
        [200, 2_000, 20_000],
        [20],
    ]

    var body: some View {
        GeometryReader { geometry in
            let h = geometry.size.height
            ZStack {
                if sectionCount == 2 {
                    // The stereo lanes: two equal sections round a 3 pt gap.
                    let gap: CGFloat = 3
                    let section = (h - gap) / 2
                    labels(sectionHeight: section, top: 0)
                    labels(sectionHeight: section, top: section + gap)
                } else {
                    labels(sectionHeight: h, top: 0)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func labels(sectionHeight: CGFloat, top: CGFloat) -> some View {
        ForEach(Self.ticks(bands: bands, height: sectionHeight), id: \.frequency) { tick in
            Text(Self.label(tick.frequency))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
                .position(x: 16, y: top + tick.y)
        }
    }

    /// The frequencies to label in a lane `height` tall and where they fall:
    /// the decades first, then others at least 12 pt from any already placed
    /// and 6 pt from the edges.
    static func ticks(bands: SpectrogramBands, height: CGFloat) -> [(frequency: Double, y: CGFloat)] {
        let edge: CGFloat = 6
        let minimumGap: CGFloat = 12
        var placed: [(frequency: Double, y: CGFloat)] = []
        for tier in frequencies {
            for f in tier where f >= bands.lowest && f <= bands.highest {
                let y = (1 - CGFloat(bands.fraction(of: f))) * height
                guard y >= edge, y <= height - edge,
                      placed.allSatisfy({ abs($0.y - y) >= minimumGap }) else { continue }
                placed.append((f, y))
            }
        }
        return placed.sorted { $0.frequency < $1.frequency }
    }

    /// 100, 1k, 10k: as short as the column is narrow.
    static func label(_ frequency: Double) -> String {
        frequency >= 1_000 ? String(format: "%gk", frequency / 1_000) : String(format: "%g", frequency)
    }
}

/// What the spectrogram's colours mean.
struct SpectrogramLegend: View {
    var body: some View {
        HStack(spacing: 4) {
            Text(String(format: "%.0f", Spectrogram.floorDecibels))
            Capsule()
                .fill(LinearGradient(gradient: SpectrogramColors.gradient, startPoint: .leading, endPoint: .trailing))
                .frame(width: 56, height: 6)
            Text("0 dBFS")
        }
        .font(.system(size: 9, design: .monospaced))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4))
        .help("Colour shows the level of each frequency, from −120 dBFS (black) to 0 dBFS, where a full-scale sine reads 0. Frequency runs up on a log scale. Hover for the frequency and level under the pointer.")
    }
}

/// The frequency and level under the pointer, for the hover readout.
struct SpectrogramProbe {
    let spectrogram: Spectrogram
    let stretch: SpectrogramStretch?

    var lanes: Int { spectrogram.channelCount >= 2 ? 2 : 1 }

    /// What the spectrogram shows at `time`, at a point `y` down an overlay
    /// `height` tall over its lanes: "1.25 kHz  −48 dBFS".
    func reading(time: TimeInterval, y: Double, height: Double) -> String? {
        guard height > 0 else { return nil }
        let gap = 3.0
        let laneHeight = lanes == 2 ? (height - gap) / 2 : height
        guard laneHeight > 0 else { return nil }
        let channel = lanes == 2 && y > laneHeight + gap / 2 ? 1 : 0
        let top = channel == 1 ? laneHeight + gap : 0
        let up = min(max(1 - (y - top) / laneHeight, 0), 1)
        let bands = spectrogram.bands
        let frequency = bands.frequency(atFraction: up)
        let band = bands.band(atFraction: up)
        let frame = time * spectrogram.sampleRate
        let level = stretch?.level(channel: channel, frame: frame, band: band)
            ?? spectrogram.column(atFrame: frame).flatMap { spectrogram.level(channel: channel, column: $0, band: band) }
        var parts = [Self.frequencyText(frequency)]
        if let level {
            parts.append(level == 0
                ? String(format: "below %.0f dBFS", Spectrogram.floorDecibels)
                : String(format: "%.1f dBFS", Spectrogram.decibels(level: level)))
        }
        return parts.joined(separator: "  ")
    }

    static func frequencyText(_ frequency: Double) -> String {
        switch frequency {
        case ..<1_000: return String(format: "%.0f Hz", frequency)
        case ..<10_000: return String(format: "%.2f kHz", frequency / 1_000)
        default: return String(format: "%.1f kHz", frequency / 1_000)
        }
    }
}

extension SpectrogramStretch {
    /// A stretch for the view to read from the file.
    struct Request: Equatable, Sendable {
        let url: URL
        let start: Double
        let end: Double
        let columns: Int
    }

    /// Whether the stored columns are too coarse for `window` across `width`
    /// points: wider than two points each.
    static func isWanted(for spectrogram: Spectrogram, window: TimeWindow, width: Double) -> Bool {
        guard width > 0, window.span > 0, spectrogram.framesPerColumn > 0 else { return false }
        let inView = window.span * spectrogram.sampleRate / Double(spectrogram.framesPerColumn)
        return inView < width / 2
    }

    /// Whether this stretch is the one to draw for `window`: wanted at all,
    /// of `url`, covering the window, with at least a column a point and at
    /// most three.
    func fits(url other: URL, spectrogram: Spectrogram, window: TimeWindow, width: Double) -> Bool {
        let rate = spectrogram.sampleRate
        let perPoint = window.span * rate / width
        return Self.isWanted(for: spectrogram, window: window, width: width)
            && covers(url: other, from: window.start * rate, to: window.end * rate)
            && framesPerColumn <= perPoint * 1.001
            && framesPerColumn >= perPoint / 3
    }

    /// Whether this stretch is worth drawing for `window` while a better one
    /// is read: it covers the window and is finer than the stored columns, as
    /// the last stretch is for a moment after a zoom in. Better than going
    /// back to the stored columns, which look smeared that close.
    func isFiner(url other: URL, spectrogram: Spectrogram, window: TimeWindow) -> Bool {
        let rate = spectrogram.sampleRate
        return covers(url: other, from: window.start * rate, to: window.end * rate)
            && framesPerColumn < Double(spectrogram.framesPerColumn)
    }

    /// The stretch to read when the stored columns are too coarse and the one
    /// on hand does not fit: the window and half a window either side, on a
    /// half-window grid so a short pan needs no new read, held inside the
    /// file, at a column and a half a point.
    static func request(url: URL, spectrogram: Spectrogram, window: TimeWindow, width: Double, current: SpectrogramStretch?) -> Request? {
        guard isWanted(for: spectrogram, window: window, width: width) else { return nil }
        if let current, current.fits(url: url, spectrogram: spectrogram, window: window, width: width) { return nil }
        let rate = spectrogram.sampleRate
        let span = window.span * rate
        let half = span / 2
        let start = max(0, ((window.start * rate - half) / half).rounded(.down) * half)
        let end = min(Double(spectrogram.frameCount), ((window.end * rate + half) / half).rounded(.up) * half)
        guard end > start else { return nil }
        let columns = max(1, Int(((end - start) / (span / width / 1.5)).rounded(.up)))
        return Request(url: url, start: start, end: end, columns: columns)
    }
}
