import Foundation
import Observation

/// The stretch of the file the waveform shows: the whole file, or, once
/// zoomed, a window of it. One for each mode's waveform, kept in seconds, so
/// switching between a file's source and its output keeps the same moment in
/// view. Selecting another file shows the whole of it again.
@Observable
final class WaveformViewport {
    /// The closest zoom: 10 ms across the waveform, a few samples to a point.
    static let minimumSpan: TimeInterval = 0.01

    /// The length of the file shown, which the window is held inside. Set by
    /// the waveform; 0 until it knows, which leaves nothing to zoom.
    var duration: TimeInterval = 0 {
        didSet { if duration != oldValue { clamp() } }
    }

    /// Where the window starts, in seconds. 0 when showing the whole file.
    private(set) var start: TimeInterval = 0
    /// How long the window is, or nil for the whole file.
    private(set) var span: TimeInterval?

    /// Set when the window was placed away from the playhead on purpose (a
    /// finding shown, or a pan or zoom while playing), so following does not
    /// pull the view back. Cleared once the playhead is in view again.
    var holdFollow = false

    var isZoomed: Bool { span != nil }
    var visibleStart: TimeInterval { span == nil ? 0 : start }
    var visibleSpan: TimeInterval { span ?? duration }
    var visibleEnd: TimeInterval { visibleStart + visibleSpan }

    var canZoomIn: Bool { duration > Self.minimumSpan && visibleSpan > Self.minimumSpan * 1.001 }
    var canZoomOut: Bool { isZoomed }

    // See ContentViewModel: the implicit MainActor deinit aborts on macOS 15
    // when the last release happens outside a task, as it does when a mode's
    // root view discards its @State viewport, or a test lets one go.
    nonisolated deinit {}

    /// Shows the whole file.
    func reset() {
        start = 0
        span = nil
        holdFollow = false
    }

    /// Zooms by `factor` (below 1 zooms in) and keeps `anchor` where it is
    /// on screen: the time under the pointer for a pinch or scroll, the
    /// playhead or the middle for a key.
    func zoom(by factor: Double, around anchor: TimeInterval) {
        guard duration > 0, factor.isFinite, factor > 0 else { return }
        let oldSpan = visibleSpan
        let newSpan = min(max(oldSpan * factor, Self.minimumSpan), duration)
        guard newSpan < duration * 0.999 else { reset(); return }
        let fraction = oldSpan > 0 ? min(max((anchor - visibleStart) / oldSpan, 0), 1) : 0.5
        span = newSpan
        start = anchor - fraction * newSpan
        clamp()
    }

    /// Moves the window by `seconds`, later for positive.
    func pan(by seconds: TimeInterval) {
        guard isZoomed, seconds.isFinite else { return }
        start += seconds
        clamp()
    }

    /// Keeps the zoom and moves the window so `time` is in its middle.
    func center(on time: TimeInterval) {
        guard isZoomed else { return }
        start = time - visibleSpan / 2
        clamp()
    }

    /// Shows a finding: `stretch` in the middle of a window twice its length,
    /// and at least `minimumWindow` long, so a dropout of a few milliseconds
    /// shows the gap itself. Holds following, since playback starts before it.
    func reveal(_ stretch: ClosedRange<TimeInterval>, minimumWindow: TimeInterval = 0.1) {
        guard duration > 0 else { return }
        let length = stretch.upperBound - stretch.lowerBound
        let newSpan = min(max(length * 2, minimumWindow, Self.minimumSpan), duration)
        guard newSpan < duration * 0.999 else { reset(); return }
        span = newSpan
        start = (stretch.lowerBound + stretch.upperBound) / 2 - newSpan / 2
        clamp()
        holdFollow = true
    }

    /// Keeps the playhead in view while playing: when it leaves the window,
    /// the window turns to it, a page at a time, with the playhead near the
    /// left edge. While `holdFollow` is set, it waits for the playhead to come
    /// into view instead.
    func follow(_ time: TimeInterval) {
        guard isZoomed else { return }
        let inView = time >= visibleStart && time <= visibleEnd
        if holdFollow {
            if inView { holdFollow = false }
            return
        }
        guard !inView else { return }
        start = time - visibleSpan * 0.05
        clamp()
    }

    /// The time at a point `x` across a waveform `width` wide.
    func time(atX x: Double, width: Double) -> TimeInterval {
        guard width > 0 else { return visibleStart }
        return visibleStart + x / width * visibleSpan
    }

    /// The point across a waveform `width` wide where `time` falls; outside
    /// 0 ... width when it is out of view.
    func x(at time: TimeInterval, width: Double) -> Double {
        guard visibleSpan > 0 else { return 0 }
        return (time - visibleStart) / visibleSpan * width
    }

    private func clamp() {
        guard let current = span else { return }
        guard duration > 0, current < duration * 0.999 else { reset(); return }
        start = min(max(0, start), duration - current)
    }
}
