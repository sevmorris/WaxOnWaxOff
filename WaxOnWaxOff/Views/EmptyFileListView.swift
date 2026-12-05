import SwiftUI

/// The file list while it is empty: a short note, and nothing to act on.
///
/// The instructions and the mode's icon used to live here, at the width of the
/// list, beside a much larger middle pane that said only "Select a file to
/// view waveform" — with no file to select. They moved to that pane, which is
/// now the place to drop files (`DropZoneView`), so the list only has to say
/// what will appear in it.
struct EmptyFileListView: View {
    var body: some View {
        VStack(spacing: 4) {
            // Simplified Technical English, as the Help text and the manual
            // are: one statement to a sentence, active voice.
            Text("No files")
                .font(.headline)
                .foregroundStyle(.secondary)
            Text("The files that you add show here.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

#Preview {
    EmptyFileListView()
        .frame(width: 250, height: 400)
}
