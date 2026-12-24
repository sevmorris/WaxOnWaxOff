import Foundation

/// Whether any window has work running. Each window has its own view model, so
/// nothing else can answer for the whole app, and an update must not relaunch
/// the app in the middle of that work. Owners are held weakly: one that goes
/// away with its flag still set has no work left, and must not hold up an update
/// for the rest of the session.
@MainActor
enum BatchActivity {
    private static let running = NSHashTable<AnyObject>(options: [.weakMemory, .objectPointerPersonality])

    static var isRunning: Bool { !running.allObjects.isEmpty }

    static func set(_ owner: AnyObject, running isRunning: Bool) {
        if isRunning {
            running.add(owner)
        } else {
            running.remove(owner)
        }
    }
}

/// A batch that quitting the app would interrupt: each mode's view model.
@MainActor
protocol BatchWork: AnyObject {
    /// Whether stopping now leaves files unwritten. False in WaxOff's
    /// verification tail, when every file is already on disk.
    var isWritingFiles: Bool { get }
    func cancelProcessing()
}

extension BatchActivity {
    /// Whether any batch still has files to write. This is what quitting asks
    /// about; `isRunning`, which an update waits for, also covers verification.
    static var isWritingFiles: Bool { work.contains(where: \.isWritingFiles) }

    static func cancelAll() {
        for batch in work { batch.cancelProcessing() }
    }

    private static var work: [any BatchWork] { running.allObjects.compactMap { $0 as? any BatchWork } }
}
