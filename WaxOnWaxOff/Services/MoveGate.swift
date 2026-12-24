import Foundation

/// Lets the app's quit wait for a finished file on its way to the output folder.
///
/// A copy to another drive goes to a hidden temporary file first. Cancelling a
/// batch does not interrupt that copy, but the app's exit does, and left the
/// partial file in the user's folder. Closing the gate waits for moves under way
/// and refuses any that would start after. It holds a lock rather than awaiting
/// anything, because the main actor runs no tasks while the app is quitting.
nonisolated final class MoveGate: @unchecked Sendable {
    static let shared = MoveGate()

    private let condition = NSCondition()
    private var movesUnderWay = 0
    private var isClosed = false

    func run(_ move: () throws -> Void) throws {
        try condition.withLock {
            guard !isClosed else { throw CancellationError() }
            movesUnderWay += 1
        }
        defer {
            condition.withLock {
                movesUnderWay -= 1
                condition.broadcast()
            }
        }
        try move()
    }

    /// Returns false if a move was still under way at `deadline`, as on a drive
    /// that no longer answers, which must not hold the app open for ever.
    @discardableResult
    func close(waitingUntil deadline: Date) -> Bool {
        condition.withLock {
            isClosed = true
            while movesUnderWay > 0 {
                guard condition.wait(until: deadline) else { return movesUnderWay == 0 }
            }
            return true
        }
    }
}
