import SwiftUI
import AppKit

struct WaxOffSettingsView: View {
    @Bindable var viewModel: DeliveryViewModel

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Text("OUTPUT FORMAT")
                    .font(AppFont.sectionLabel)
                    .foregroundStyle(Color.brandAccent.opacity(0.8))
                    .kerning(0.4)
                    .padding(.top, 6)
                    .padding(.horizontal, 2)

                // Each row disables its control, not itself. The rows used to
                // fade as a whole, which dimmed the heading to near invisible
                // (it is already tertiary) and dimmed the caption with it —
                // and the caption is the line that says why the control is off.
                // Every control is a system picker, which greys itself under
                // `.disabled`.
                //
                // Every either/or setting is a segmented control, two options
                // or three, aligned to the panel's leading edge with the
                // headings and captions. (A segmented control keeps its own
                // width on macOS; a wider frame only centres it.) Two-way
                // settings used to be an on/off switch between two labels,
                // which did not say which side was "on" — only bold text
                // marked the choice.
                row("Sample Rate") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Sample Rate", selection: $viewModel.settings.sampleRate) {
                            Text("44.1 kHz").tag(44100)
                            Text("48 kHz").tag(48000)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .disabled(viewModel.settings.outputMode == .mp3)
                        if viewModel.settings.outputMode != .wav {
                            Text("MP3 always outputs at 44.1 kHz")
                                .font(AppFont.help)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .help(viewModel.settings.outputMode == .mp3 ? "MP3 always outputs at 44.1 kHz" : "")

                row("Output") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Output", selection: $viewModel.settings.outputMode) {
                            Text("WAV").tag(OutputMode.wav)
                            Text("MP3").tag(OutputMode.mp3)
                            Text("Both").tag(OutputMode.both)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // Describes this picker. It used to carry the mono
                        // upmix explanation, which belongs to Channels two rows
                        // down — and Channels already states it correctly, so
                        // the caption was both misplaced and duplicated.
                        Text(outputCaption)
                            .font(AppFont.help)
                            .foregroundStyle(.secondary)
                    }
                }

                row("Channels") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("Channels", selection: $viewModel.settings.monoDelivery) {
                            Text("Mono").tag(true)
                            Text("Stereo").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .disabled(!viewModel.allLoadedSourcesMono)
                        Text(channelsCaption)
                            .font(AppFont.help)
                            .foregroundStyle(.secondary)
                    }
                }
                .help(viewModel.allLoadedSourcesMono ? "" : "Available only when the loaded source is mono")

                // The unit is in the heading, not in each segment: three
                // "NNN kbps" segments are wider than the panel, and the last
                // one ran past its edge.
                row("MP3 Bitrate (kbps)") {
                    Picker("MP3 Bitrate", selection: $viewModel.settings.mp3Bitrate) {
                        Text("128").tag(128).accessibilityLabel("128 kbps")
                        Text("160").tag(160).accessibilityLabel("160 kbps")
                        Text("192").tag(192).accessibilityLabel("192 kbps")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(viewModel.settings.outputMode == .wav)
                }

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
                            // Only the folder name is shown, so the full path
                            // has to be reachable. WaxOn already does this.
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
            }
            .padding(12)
        }
        .background(.thinMaterial)
    }

    /// One sentence for the choice in effect, as WaxOn's Channels caption does.
    /// A fixed "Both writes…" read as a description of whatever was selected,
    /// so with MP3 chosen it described the wrong option.
    private var outputCaption: String {
        switch viewModel.settings.outputMode {
        case .wav:
            return "Writes a 24-bit WAV file. Episode metadata goes into MP3 files only."
        case .mp3:
            return "Writes an MP3 file, with the episode metadata."
        case .both:
            return "Writes a WAV file and an MP3 file. The episode metadata goes into the MP3."
        }
    }

    /// Says what the switch is for even while it is disabled, which is most of
    /// the time: the condition used to live only in a tooltip.
    private var channelsCaption: String {
        viewModel.allLoadedSourcesMono
            ? "Deliver a mono source as a single channel instead of dual-mono stereo."
            : "For mono sources only: delivers them as a single channel instead of dual-mono stereo."
    }

    @ViewBuilder
    private func row<Content: View>(_ label: String?, @ViewBuilder content: () -> Content) -> some View {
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
