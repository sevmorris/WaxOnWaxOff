import AppKit
import SwiftUI

struct RootContentView: View {
    @Environment(AppState.self) var appState
    @State private var waxOnVM  = ContentViewModel()
    @State private var waxOffVM = DeliveryViewModel()
    /// One player for the window, so switching modes stops what was playing:
    /// the mode that appears loads its own file.
    @State private var playback = PlaybackController()

    var body: some View {
        Group {
            if appState.mode == .waxOn {
                ContentView(viewModel: waxOnVM, playback: playback)
            } else {
                WaxOffMainView(viewModel: waxOffVM, playback: playback)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            waxOnVM.cancelProcessing()
            waxOffVM.cancelProcessing()
        }
    }
}
