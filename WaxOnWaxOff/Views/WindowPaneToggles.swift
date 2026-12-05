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
/// buttons do. The button style's own "on" drawing is not enough on its own:
/// in this bar it looked the same on and off, at least in an inactive window.
struct WindowPaneToggles: View {
    @Binding var showConsole: Bool
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 4) {
            Toggle(isOn: $showConsole) {
                Label("Console", systemImage: "terminal")
                    .foregroundStyle(showConsole ? Color.brandAccent : Color.primary)
            }
            .help(showConsole ? "Hide Console" : "Show Console")

            Toggle(isOn: animatedSettings) {
                Label("Settings", systemImage: "sidebar.trailing")
                    .foregroundStyle(showSettings ? Color.brandAccent : Color.primary)
            }
            .help(showSettings ? "Hide Settings" : "Show Settings")
        }
        .toggleStyle(.button)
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
