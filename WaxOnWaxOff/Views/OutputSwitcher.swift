import SwiftUI

/// Picks which file of a completed row the detail pane shows and playback
/// plays: the source, or one of the outputs the job wrote — one, or two for
/// WaxOn's Split L/R and WaxOff's Both format.
struct OutputSwitcher: View {
    let outputs: [OutputFile]
    let selectedIndex: Int
    /// The pane shows the source rather than an output.
    var showingSource: Bool = false
    /// Shows the source. When nil, there is no Source button.
    var onSelectSource: (() -> Void)? = nil
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            if let onSelectSource {
                chip("SOURCE", selected: showingSource, help: "Show and play the source file (S)", action: onSelectSource)
            }
            ForEach(Array(outputs.enumerated()), id: \.element.id) { index, output in
                chip(
                    output.label.isEmpty ? "OUTPUT" : output.label,
                    selected: !showingSource && index == selectedIndex,
                    help: output.url.lastPathComponent + (onSelectSource == nil ? "" : " (S switches with the source)")
                ) {
                    onSelect(index)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File shown")
    }

    private func chip(_ title: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.sectionLabel)
                .foregroundStyle(selected ? Color.brandAccent : .secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(selected ? Color.brandAccent.opacity(0.15) : Color.secondary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
