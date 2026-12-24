import AppKit

/// The question that closing the window or quitting asks during a batch, and
/// what the app does as it quits.
enum StopProcessing {
    static let title = "Stop Processing?"
    static let message = "Files that are not finished will not be saved. Finished files and your originals stay where they are."
    static let stop = "Stop Processing"
    static let keep = "Keep Processing"

    /// Stops every batch, in every window, then removes this session's
    /// temporary files. In that order: a file being copied to another drive is
    /// read from there.
    static func cleanUpForQuit() {
        BatchActivity.cancelAll()
        MoveGate.shared.close(waitingUntil: Date(timeIntervalSinceNow: 30))
        try? FileManager.default.removeItem(at: FileManager.waxonTempDirectory)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// A window whose batch is running asks for itself before this is reached
    /// (`dismissalConfirmationDialog`: tried on macOS 27.3, 2026-12-23), and by
    /// then its batch has stopped. Apple documents that dialog only for closing
    /// a window, so this asks when it has not.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard BatchActivity.isWritingFiles else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = StopProcessing.title
        alert.informativeText = StopProcessing.message
        alert.addButton(withTitle: StopProcessing.keep)
        alert.addButton(withTitle: StopProcessing.stop).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}
