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
        // Closing the window used to leave the batch running with nothing on
        // screen to cancel it, or to say that a file had failed. SwiftUI asks
        // this on a quit too, so the words have to suit both.
        .dismissalConfirmationDialog(
            StopProcessing.title,
            shouldPresent: waxOnVM.isWritingFiles || waxOffVM.isWritingFiles
        ) {
            Button(StopProcessing.stop, role: .destructive) {
                waxOnVM.cancelProcessing()
                waxOffVM.cancelProcessing()
            }
            Button(StopProcessing.keep, role: .cancel) {}
        } message: {
            Text(StopProcessing.message)
        }
    }
}
