import SwiftUI

/// What the waveform pane shows while the file list is empty: the place to
/// drop files, named for what the mode takes in, and a button for picking
/// them instead.
///
/// The whole window still takes a drop, as it always has; this is where the
/// window says so. `isTargeted` is the window's own drop target, so the zone
/// lights up as soon as files are dragged over any part of the window.
struct DropZoneView: View {
    let mode: AppMode
    let isTargeted: Bool
    let addFiles: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        VStack(spacing: 14) {
            Image(systemName: mode == .waxOn ? "mic.fill" : "antenna.radiowaves.left.and.right")
                .font(.system(size: 44))
                .foregroundStyle(Color.brandAccent.opacity(isTargeted ? 1 : 0.7))

            VStack(spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                // Simplified Technical English, as the Help text and the
                // manual are: one statement to a sentence, active voice.
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Add Files…", action: addFiles)
                .controlSize(.large)
                .help("Add audio files or a folder of audio files")

            Text("See the Help menu for details on settings and processing.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(Color.brandAccent.opacity(isTargeted ? 0.08 : 0)))
        .overlay(
            shape.strokeBorder(
                isTargeted ? Color.brandAccent : Color.primary.opacity(0.18),
                style: StrokeStyle(lineWidth: isTargeted ? 2 : 1.5, dash: [7, 5])
            )
        )
        .padding(24)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
    }

    /// The manual's words for each mode: WaxOn "prepares raw recordings",
    /// WaxOff "finalizes your mixed audio for distribution".
    private var title: String {
        mode == .waxOn ? "Drop raw recordings here" : "Drop finished mixes here"
    }

    private var subtitle: String {
        mode == .waxOn
            ? "WaxOn prepares them for editing in a DAW. You can also drop a folder."
            : "WaxOff finalizes them for distribution. You can also drop a folder."
    }
}

#Preview("WaxOn") {
    DropZoneView(mode: .waxOn, isTargeted: false, addFiles: {})
        .frame(width: 700, height: 500)
}

#Preview("WaxOff, files dragged over") {
    DropZoneView(mode: .waxOff, isTargeted: true, addFiles: {})
        .frame(width: 700, height: 500)
}
