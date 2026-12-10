import AppKit
import SwiftUI

/// The row above the waveform: play and pause, the time, and once the file has
/// been processed, the switch between its source and its outputs, with Match
/// Loudness beside it. Its keys are `playbackKeys`, on the window's content.
struct PlaybackBar: View {
    let file: FileItem
    let playback: PlaybackController
    let selectOutput: (Int) -> Void
    let showSource: () -> Void
    let toggleSource: () -> Void

    private var hasOutputs: Bool { !file.outputs.isEmpty }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                playback.togglePlay()
            } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 16, height: 16)
            }
            .buttonStyle(.bordered)
            .help(playback.isPlaying ? "Pause (Space)" : "Play (Space). Click the waveform to move the playhead.")
            .accessibilityLabel(playback.isPlaying ? "Pause" : "Play")

            TimelineView(.animation(minimumInterval: 0.1, paused: !playback.isPlaying)) { _ in
                Text(ClockTime.string(playback.currentTime()) + " / " + ClockTime.string(playback.duration))
                    .font(AppFont.value)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Playback position")

            if hasOutputs {
                OutputSwitcher(
                    outputs: file.outputs,
                    selectedIndex: file.selectedOutputIndex,
                    showingSource: file.showingSource,
                    onSelectSource: showSource,
                    onSelect: selectOutput
                )
            }

            if let channel = file.comparisonOutput?.sourceChannel, file.showingSource {
                Text(channel == 0 ? "Left channel" : channel == 1 ? "Right channel" : "Channel \(channel + 1)")
                    .font(AppFont.help)
                    .foregroundStyle(.secondary)
                    .help("This output was made from one channel of the source, so the source plays that channel alone, in both speakers.")
            }

            Spacer(minLength: 8)

            if let failure = playback.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(AppFont.help)
                    .foregroundStyle(Color.meterWarning)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(failure)
            } else if hasOutputs {
                matchLoudness
            }
        }
    }

    private var matchLoudness: some View {
        @Bindable var playback = playback
        return HStack(spacing: 6) {
            Toggle("Match Loudness", isOn: $playback.matchLoudness)
                .toggleStyle(.checkbox)
                .font(AppFont.value)
                .disabled(!playback.canMatchLoudness)
            Text(matchCaption)
                .font(AppFont.help)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .help(matchHelp)
    }

    private var matchCaption: String {
        guard playback.canMatchLoudness else { return "not measured" }
        guard playback.matchLoudness else { return "off" }
        let gains = playback.gains
        if gains.output < -0.05 { return String(format: "output %.1f dB", gains.output) }
        if gains.source < -0.05 { return String(format: "source %.1f dB", gains.source) }
        return "already matched"
    }

    private var matchHelp: String {
        guard playback.canMatchLoudness else {
            return "The loudness of the source and the output is not known yet, or cannot be compared: a silent file, or a source with more than two channels."
        }
        return "Turns the louder of the source and the output down to the quieter one's integrated loudness, so switching between them compares the processing rather than the level. Nothing is ever turned up."
    }
}

extension View {
    /// Space plays and pauses, ← and → move five seconds, and S switches
    /// between the source and the output.
    ///
    /// Key presses on the window's content rather than keyboard shortcuts, so
    /// a focused control sees its keys first: a rotary knob nudges with the
    /// arrows, and with Full Keyboard Access, Space presses the focused
    /// button. A shortcut would take those keys from them. They are also only
    /// in this window, so a sheet's text field still types spaces and S's.
    ///
    /// - Parameter toggleSource: nil when there is no output to switch to.
    func playbackKeys(_ playback: PlaybackController, toggleSource: (() -> Void)?) -> some View {
        self
            .onKeyPress(.space, phases: .down) { press in
                guard press.hasNoCommandModifiers, !press.modifiers.contains(.shift),
                      playback.pair != nil else { return .ignored }
                playback.togglePlay()
                return .handled
            }
            .onKeyPress(.leftArrow, phases: [.down, .repeat]) { press in
                skip(playback, by: -5, if: press.hasNoCommandModifiers && !press.modifiers.contains(.shift))
            }
            .onKeyPress(.rightArrow, phases: [.down, .repeat]) { press in
                skip(playback, by: 5, if: press.hasNoCommandModifiers && !press.modifiers.contains(.shift))
            }
            .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { press in
                guard press.hasNoCommandModifiers, let toggleSource else { return .ignored }
                toggleSource()
                return .handled
            }
            .background(TableArrowKeys { seconds in
                skip(playback, by: seconds, if: true) == .handled
            })
    }
}

private extension KeyPress {
    /// No ⌘, ⌥ or ⌃. Not `modifiers.isEmpty`: macOS marks every arrow key
    /// press as a function and numeric-pad key, and Caps Lock shows up too.
    var hasNoCommandModifiers: Bool {
        modifiers.isDisjoint(with: [.command, .option, .control])
    }
}

private func skip(_ playback: PlaybackController, by seconds: TimeInterval, if allowed: Bool) -> KeyPress.Result {
    guard allowed, playback.pair != nil else { return .ignored }
    playback.skip(by: seconds)
    return .handled
}

/// ← and → while the file list has focus. Its outline view takes the arrow
/// keys in its own keyDown, to fold rows (which a flat list never has),
/// before SwiftUI's key-press handlers see them. A local monitor gets them
/// first, but only while a table in this view's own window is the first
/// responder, so a knob, a text field and every other window keep theirs.
private struct TableArrowKeys: NSViewRepresentable {
    /// Returns whether it moved playback; the list gets the key otherwise.
    let onSkip: (TimeInterval) -> Bool

    func makeNSView(context: Context) -> Monitor { Monitor(onSkip: onSkip) }
    func updateNSView(_ view: Monitor, context: Context) { view.onSkip = onSkip }

    final class Monitor: NSView {
        var onSkip: (TimeInterval) -> Bool
        // Removed when the view leaves its window; deinit is the backstop.
        nonisolated(unsafe) private var monitor: Any?

        init(onSkip: @escaping (TimeInterval) -> Bool) {
            self.onSkip = onSkip
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }

        // nonisolated for the same reason as RotaryKnobView's Tracker: an
        // isolated deinit aborts on macOS 15 when AppKit releases the view.
        nonisolated deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window,
                  window.firstResponder is NSTableView,
                  event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
            else { return false }
            switch event.specialKey {
            case .leftArrow?: return onSkip(-5)
            case .rightArrow?: return onSkip(5)
            default: return false
            }
        }
    }
}
