import AppKit
import SwiftUI

/// The stretch of time a waveform draws, from the viewport: the whole file
/// when it is not zoomed. Everything drawn over the waveform maps time to x
/// through one of these, so the marks, the playhead and the clicks agree.
nonisolated struct TimeWindow: Equatable {
    var start: TimeInterval
    var span: TimeInterval

    var end: TimeInterval { start + span }

    func x(at time: TimeInterval, width: Double) -> Double {
        span > 0 ? (time - start) / span * width : 0
    }

    func time(atX x: Double, width: Double) -> TimeInterval {
        width > 0 ? start + x / width * span : start
    }
}

/// Where the ruler puts its ticks and what it writes at them.
nonisolated enum TimeRulerScale {
    /// Tick spacings to choose from, in seconds.
    static let steps: [TimeInterval] = [
        0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5,
        1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600,
    ]

    /// The smallest step whose labels are at least `minimumSpacing` points
    /// apart across `width`.
    static func step(span: TimeInterval, width: Double, minimumSpacing: Double = 70) -> TimeInterval {
        guard span > 0, width > 0 else { return steps.last! }
        let pointsPerSecond = width / span
        return steps.first { $0 * pointsPerSecond >= minimumSpacing } ?? steps.last!
    }

    /// How many decimals a time needs at this step: none at a second or
    /// more, down to milliseconds.
    static func decimals(forStep step: TimeInterval) -> Int {
        switch step {
        case 1...: return 0
        case 0.1...: return 1
        case 0.01...: return 2
        default: return 3
        }
    }

    /// A time as m:ss or h:mm:ss, with as many decimals as given.
    static func label(_ time: TimeInterval, decimals: Int) -> String {
        guard decimals > 0 else { return ClockTime.string(time.rounded()) }
        let scale = Int(pow(10, Double(decimals)))
        let units = Int((max(0, time) * Double(scale)).rounded())
        let whole = ClockTime.string(Double(units / scale))
        return whole + "." + String(format: "%0\(decimals)d", units % scale)
    }

    /// The hover readout's time: precise to about a point of the view.
    static func label(_ time: TimeInterval, secondsPerPoint: Double) -> String {
        label(time, decimals: decimals(forStep: max(secondsPerPoint * 10, 0.001)))
    }
}

/// Ticks and times along the bottom of a zoomed waveform.
struct TimeRuler: View {
    let window: TimeWindow

    var body: some View {
        Canvas { context, size in
            let w = size.width
            guard w > 0, window.span > 0 else { return }
            let step = TimeRulerScale.step(span: window.span, width: w)
            let decimals = TimeRulerScale.decimals(forStep: step)
            let minor = step / 5
            let showMinor = minor / window.span * w >= 6
            var ticks = Path()
            var minorTicks = Path()
            let first = (window.start / (showMinor ? minor : step)).rounded(.down)
            var i = first
            while true {
                let t = i * (showMinor ? minor : step)
                if t > window.end { break }
                // CGFloat throughout: Swift 6.2 (Xcode 26.3) finds `+`
                // ambiguous when Double and CGFloat meet in one CGPoint.
                let x = CGFloat(window.x(at: t, width: w))
                let major = !showMinor || i.truncatingRemainder(dividingBy: 5) == 0
                if major {
                    ticks.move(to: CGPoint(x: x, y: 0))
                    ticks.addLine(to: CGPoint(x: x, y: size.height))
                    if x >= 0, x < w - 24 {
                        let text = Text(TimeRulerScale.label(t, decimals: decimals))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                        let labelY: CGFloat = size.height / 2 + 1
                        context.draw(text, at: CGPoint(x: x + 3, y: labelY), anchor: .leading)
                    }
                } else {
                    minorTicks.move(to: CGPoint(x: x, y: 0))
                    minorTicks.addLine(to: CGPoint(x: x, y: 3))
                }
                i += 1
            }
            context.stroke(ticks, with: .color(.primary.opacity(0.35)), lineWidth: 0.5)
            context.stroke(minorTicks, with: .color(.primary.opacity(0.25)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// The whole file, small, under a zoomed waveform, with a box round the part
/// the waveform shows. Drag the box to move along the file, or click
/// elsewhere to move it there.
struct WaveformOverview: View {
    let peaks: [Float]
    let viewport: WaveformViewport
    let playback: PlaybackController?
    /// Where in the box the drag took hold, in seconds from its start.
    @State private var grip: TimeInterval?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let duration = viewport.duration
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    guard !peaks.isEmpty, size.width > 0 else { return }
                    let mid = size.height / 2
                    let step = size.width / CGFloat(peaks.count)
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: mid))
                    for (i, p) in peaks.enumerated() {
                        path.addLine(to: CGPoint(x: (CGFloat(i) + 0.5) * step, y: mid - CGFloat(p) * mid))
                    }
                    for (i, p) in peaks.enumerated().reversed() {
                        path.addLine(to: CGPoint(x: (CGFloat(i) + 0.5) * step, y: mid + CGFloat(p) * mid))
                    }
                    path.closeSubpath()
                    context.fill(path, with: .color(.primary.opacity(0.3)))
                }
                if duration > 0 {
                    let x0 = viewport.visibleStart / duration * w
                    let x1 = viewport.visibleEnd / duration * w
                    let boxWidth = max(4, x1 - x0)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.brandAccent.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.brandAccent, lineWidth: 1))
                        .frame(width: boxWidth, height: h)
                        .offset(x: min(max(0, (x0 + x1 - boxWidth) / 2), max(0, w - boxWidth)))
                        .allowsHitTesting(false)
                    if let playback {
                        OverviewPlayhead(playback: playback, duration: duration, width: w, height: h)
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        guard w > 0, duration > 0 else { return }
                        let t = Double(value.location.x / w) * duration
                        if grip == nil {
                            let inBox = t >= viewport.visibleStart && t <= viewport.visibleEnd
                            grip = inBox ? t - viewport.visibleStart : viewport.visibleSpan / 2
                        }
                        viewport.pan(by: t - (grip ?? 0) - viewport.visibleStart)
                        viewport.holdFollow = playback?.isPlaying == true
                    }
                    .onEnded { _ in grip = nil }
            )
        }
        .background(Color.primary.opacity(0.04))
        .help("The whole file. The box is the part the waveform shows: drag it, or click to move it there.")
        .accessibilityElement()
        .accessibilityLabel("Zoomed part of the file")
        .accessibilityValue(ClockTime.string(viewport.visibleStart) + " to " + ClockTime.string(viewport.visibleEnd))
    }
}

/// The playhead in the overview: a thin line, live while playing.
private struct OverviewPlayhead: View {
    let playback: PlaybackController
    let duration: TimeInterval
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if playback.isPlaying || playback.anchor > 0 {
            TimelineView(.animation(minimumInterval: 1 / 15, paused: !playback.isPlaying)) { _ in
                let x = CGFloat(playback.currentTime() / duration) * width
                Rectangle()
                    .fill(Color.primary.opacity(0.8))
                    .frame(width: 1, height: height)
                    .position(x: min(max(0.5, x), width - 0.5), y: height / 2)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Pinch, scroll and smart zoom over the waveform. SwiftUI has no scroll
/// wheel events of its own on macOS, so a local monitor takes them while the
/// pointer is over this view's frame, in its own window:
///
/// - a pinch zooms around the pointer;
/// - ⌘- or ⌥-scroll zooms around the pointer, scrolling up zooming in;
/// - once zoomed, a horizontal swipe or a mouse wheel moves along the file;
/// - a two-finger double tap zooms in on the pointer, or out to the whole
///   file when zoomed.
///
/// Anything else passes through, so the waveform pane does not swallow a
/// scroll meant for nothing in particular.
struct WaveformScrollCatcher: NSViewRepresentable {
    /// Zooms by a factor (below 1 zooms in) around a fraction of the width.
    let onZoom: (Double, Double) -> Void
    /// Moves by a number of points, later for positive.
    let onPan: (Double) -> Void
    let onSmartZoom: (Double) -> Void
    let isZoomed: () -> Bool

    func makeNSView(context: Context) -> Catcher {
        Catcher(handler: self)
    }

    func updateNSView(_ view: Catcher, context: Context) {
        view.handler = self
    }

    final class Catcher: NSView {
        var handler: WaveformScrollCatcher
        // Removed when the view leaves its window; deinit is the backstop.
        nonisolated(unsafe) private var monitor: Any?

        init(handler: WaveformScrollCatcher) {
            self.handler = handler
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        // nonisolated for the same reason as RotaryKnobView's Tracker: an
        // isolated deinit aborts on macOS 15 when AppKit releases the view.
        nonisolated deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .smartMagnify]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.width > 0, bounds.contains(point) else { return false }
            let fraction = Double(point.x / bounds.width)
            switch event.type {
            case .magnify:
                handler.onZoom(1 / max(0.1, 1 + Double(event.magnification)), fraction)
                return true
            case .smartMagnify:
                handler.onSmartZoom(fraction)
                return true
            case .scrollWheel:
                let dx = Double(event.scrollingDeltaX)
                let dy = Double(event.scrollingDeltaY)
                let precise = event.hasPreciseScrollingDeltas
                let zooming = !event.modifierFlags.isDisjoint(with: [.command, .option])
                if zooming {
                    guard dy != 0, abs(dy) >= abs(dx) else { return true }
                    handler.onZoom(exp(-dy * (precise ? 0.01 : 0.1)), fraction)
                    return true
                }
                guard handler.isZoomed(), dx != 0 || dy != 0 else { return false }
                let delta = abs(dx) >= abs(dy) ? dx : dy
                // A mouse wheel moves in lines; about ten points each.
                handler.onPan(-(precise ? delta : delta * 10))
                return true
            default:
                return false
            }
        }
    }
}

/// The waveform's zoom, published to the View menu by the mode on screen,
/// as `AddFilesAction` publishes adding files.
struct WaveformZoomAction: Equatable {
    let mode: AppMode
    let canZoomIn: Bool
    let canZoomOut: Bool
    let zoomIn: @MainActor () -> Void
    let zoomOut: @MainActor () -> Void
    let fit: @MainActor () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.mode == rhs.mode && lhs.canZoomIn == rhs.canZoomIn && lhs.canZoomOut == rhs.canZoomOut
    }
}

private struct WaveformZoomActionKey: FocusedValueKey {
    typealias Value = WaveformZoomAction
}

extension FocusedValues {
    var waveformZoom: WaveformZoomAction? {
        get { self[WaveformZoomActionKey.self] }
        set { self[WaveformZoomActionKey.self] = newValue }
    }
}

extension WaveformViewport {
    /// The zoom the View menu offers for this viewport. The keys zoom around
    /// the playhead when it is in view, and around the middle otherwise.
    func menuAction(mode: AppMode, playback: PlaybackController) -> WaveformZoomAction {
        let anchor: () -> TimeInterval = { [self] in
            let t = playback.currentTime()
            let shown = playback.isPlaying || playback.anchor > 0
            return shown && t >= visibleStart && t <= visibleEnd ? t : visibleStart + visibleSpan / 2
        }
        return WaveformZoomAction(
            mode: mode,
            canZoomIn: canZoomIn,
            canZoomOut: canZoomOut,
            zoomIn: { [self] in zoom(by: 0.5, around: anchor()) },
            zoomOut: { [self] in zoom(by: 2, around: anchor()) },
            fit: { [self] in reset() }
        )
    }
}
