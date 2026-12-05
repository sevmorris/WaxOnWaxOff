import SwiftUI
import AppKit

struct SettingsView: View {
    @Bindable var viewModel: ContentViewModel

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("OUTPUT FORMAT")
                    .font(AppFont.sectionLabel)
                    .foregroundStyle(Color.brandAccent.opacity(0.8))
                    .kerning(0.4)
                    .padding(.top, 6)
                    .padding(.horizontal, 2)

                // Every either/or setting in the panel is a segmented control,
                // two options or three. Two-way settings used to be an on/off
                // switch between two labels, which did not say which side was
                // "on" — only bold text marked the choice — and gave the panel
                // two control styles for the same kind of setting. Each picker
                // sits on the panel's leading edge, with the headings: a
                // segmented control keeps its own width on macOS, and a wider
                // frame only centres it.
                row("Sample Rate") {
                    Picker("Sample Rate", selection: $viewModel.settings.sampleRate) {
                        Text("44.1 kHz").tag(WaxOnSettings.SampleRate.s44100)
                        Text("48 kHz").tag(WaxOnSettings.SampleRate.s48000)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                row("Channels") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Channels", selection: $viewModel.settings.outputChannels) {
                            Text("Mono").tag(WaxOnSettings.OutputChannels.mono)
                            Text("Stereo").tag(WaxOnSettings.OutputChannels.stereo)
                            Text("Split L/R").tag(WaxOnSettings.OutputChannels.splitLR)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The manual makes this case in Tips & Workflow, which
                        // is three screens from the control that needs it.
                        Text(channelsCaption)
                            .font(AppFont.help)
                            .foregroundStyle(.secondary)
                    }
                }

                channelRow

                Divider().padding(.vertical, 6)

                VStack(alignment: .leading, spacing: 5) {
                    Text("OUTPUT DIR")
                        .font(AppFont.sectionLabel)
                        .foregroundStyle(Color.brandAccent.opacity(0.8))
                        .kerning(0.4)
                    if let path = viewModel.settings.outputDirectoryPath {
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(AppFont.value)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                            .help(path)
                    } else {
                        Text("Same as source")
                            .font(AppFont.value)
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Button("Choose…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.allowsMultipleSelection = false
                            if panel.runModal() == .OK, let url = panel.url {
                                viewModel.settings.outputDirectoryPath = url.path
                            }
                        }
                        .controlSize(.small)
                        if viewModel.settings.outputDirectoryPath != nil {
                            Button("Reset") {
                                viewModel.settings.outputDirectoryPath = nil
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 2)

                Divider().padding(.vertical, 6)

                VStack(alignment: .leading, spacing: 8) {
                    Text("ORIGINAL FILES")
                        .font(AppFont.sectionLabel)
                        .foregroundStyle(Color.brandAccent.opacity(0.8))
                        .kerning(0.4)
                    // A checkbox rather than a Keep/Trash choice: moving the
                    // sources away is the one destructive setting here, so it
                    // reads as something to opt into, with its effect named.
                    Toggle("Move originals to Trash when done", isOn: $viewModel.trashOriginals)
                        .toggleStyle(.checkbox)
                        .font(AppFont.value)
                    Text(originalsCaption)
                        .font(AppFont.help)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 2)
            }
            .padding(12)
        }
        .background(.thinMaterial)
    }

    private var originalsCaption: String {
        viewModel.trashOriginals
            ? "When the batch finishes, each source whose files were written goes to the Trash. A file that fails keeps its original."
            : "Source files stay where they are."
    }

    /// One sentence for the mode in effect rather than all three at once. The
    /// three-way control already names the options; the caption only has to say
    /// what the selected one does, which keeps a dense corner of the panel calm.
    private var channelsCaption: String {
        switch viewModel.settings.outputChannels {
        case .mono:
            return "Extracts a single channel — use it for one microphone."
        case .stereo:
            return "Passes both channels through unchanged — use it to keep a stereo recording intact."
        case .splitLR:
            return "For one file holding two microphones: each channel is prepped on its own and written as a separate mono file."
        }
    }

    private var channelRow: some View {
        let channelEnabled = viewModel.settings.outputChannels == .mono
        return VStack(alignment: .leading, spacing: 5) {
            // The heading keeps its tertiary colour when the control is off: a
            // further 0.4 on top of tertiary left it close to invisible. The
            // picker greys itself under `.disabled`.
            Text("SOURCE CHANNEL")
                .font(AppFont.sectionLabel)
                .foregroundStyle(.tertiary)
                .kerning(0.4)
            Picker("Source Channel", selection: $viewModel.settings.channel) {
                Text("Left").tag(WaxOnSettings.MonoChannel.left)
                Text("Right").tag(WaxOnSettings.MonoChannel.right)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .disabled(!channelEnabled)
        .help(channelEnabled ? "" : "Only applies in Mono output mode")
    }

    @ViewBuilder
    private func row<Content: View>(
        _ label: String?,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let label {
                Text(label.uppercased())
                    .font(AppFont.sectionLabel)
                    .foregroundStyle(.tertiary)
                    .kerning(0.4)
            }
            content()
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
    }
}
