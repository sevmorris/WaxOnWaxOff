import SwiftUI

/// The two view toggles at the right end of the top bar: the Console, which
/// takes the waveform's place, and the Settings panel.
///
/// The Console button used to float in the waveform's top-right corner, over
/// the file name and the console's own text, and the Settings button used the
/// sliders icon the Preset menu beside it also carries. Both are toggles now,
/// side by side, and the Settings button has the standard trailing sidebar
/// icon.
///
/// Each icon turns the accent colour while its pane shows, as Xcode's pane
/// buttons do, on the same grey button whether it is on or off. The system's
/// button-style toggle could not do that: in an inactive window its "on" state
/// looked the same as "off", and in the active window it filled the button
/// with the accent colour, which hid an accent-coloured icon.
struct WindowPaneToggles: View {
    @Binding var showConsole: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 4) {
            Toggle(isOn: $showConsole) {
                Label("Console", systemImage: "terminal")
            }
            .help(showConsole ? "Hide Console" : "Show Console")

            Toggle(isOn: animatedSettings) {
                Label("Settings", systemImage: "sidebar.trailing")
            }
            .help(showSettings ? "Hide Settings" : "Show Settings")
        }
        .toggleStyle(PaneToggleStyle())
        // The icon is the whole button. The label's title stays its
        // accessibility name, and the toggle adds whether it is on, so the name
        // no longer has to change with the state as "Show/Hide Settings" did.
        .labelStyle(.iconOnly)
    }

    /// The panel slides in and out, as it did when this was a button.
    private var animatedSettings: Binding<Bool> {
        Binding(
            get: { showSettings },
            set: { newValue in
                withAnimation(.easeInOut(duration: 0.25)) {
                    showSettings = newValue
                }
            }
        )
    }
}

/// A bordered button whose icon is the accent colour while the toggle is on.
private struct PaneToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            configuration.label
                .foregroundStyle(configuration.isOn ? Color.brandAccent : Color.primary)
        }
        .buttonStyle(.bordered)
        // A Button inside the style would read as a plain button: keep what
        // VoiceOver said for the system toggle, its name and on or off.
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}
