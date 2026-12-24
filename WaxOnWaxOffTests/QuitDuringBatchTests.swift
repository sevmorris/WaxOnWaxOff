import XCTest
@testable import WaxOnWaxOff

/// Quitting during a batch: what counts as work to ask about, and that stopping
/// leaves nothing running and no part of a file behind.
///
/// The batch test needs the bundled FFmpeg binaries, and skips without them.
@MainActor
final class QuitDuringBatchTests: XCTestCase {

    private var workDir: URL!
    private var outDir: URL!
    private var scratch: ScratchDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wax-quit-\(UUID().uuidString)", isDirectory: true)
        outDir = workDir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        scratch = try ScratchDefaults()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDir)
        scratch?.remove()
        scratch = nil
        try super.tearDownWithError()
    }

    /// In the verification tail every file is on disk, so there is nothing to
    /// ask about, though an update still waits for it.
    func testVerificationIsNotWritingFiles() {
        let waxOff = DeliveryViewModel(defaults: scratch.defaults)
        waxOff.isProcessing = true
        XCTAssertTrue(BatchActivity.isWritingFiles)
        waxOff.isVerifying = true
        XCTAssertFalse(BatchActivity.isWritingFiles)
        XCTAssertTrue(BatchActivity.isRunning)
        waxOff.isProcessing = false
        XCTAssertFalse(BatchActivity.isRunning)
    }

    func testCancelAllStopsEveryBatchAndLeavesNothingBehind() async throws {
        let waxOn = ContentViewModel(defaults: scratch.defaults)
        waxOn.settings.outputDirectoryPath = outDir.path
        waxOn.files = [try readyItem("on", seconds: 600)]
        let waxOff = DeliveryViewModel(defaults: scratch.defaults)
        waxOff.settings.outputDirectoryPath = outDir.path
        waxOff.files = [try readyItem("off", seconds: 600)]

        waxOn.process()
        waxOff.process()
        try await wait("both batches to start FFmpeg") {
            try IntegrationFFmpeg.processCount(mentioning: self.workDir.path) >= 2
        }
        let tasks = [try XCTUnwrap(waxOn.processingTask), try XCTUnwrap(waxOff.processingTask)]

        BatchActivity.cancelAll()

        XCTAssertFalse(BatchActivity.isRunning)
        for task in tasks { await task.value }
        XCTAssertEqual(try IntegrationFFmpeg.processCount(mentioning: workDir.path), 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outDir.path), [])
    }

    // MARK: - The gate that quitting closes

    func testClosingTheGateWaitsForAMoveUnderWay() async throws {
        let gate = MoveGate()
        let started = expectation(description: "move started")
        let finished = Finished()
        Thread.detachNewThread {
            try? gate.run {
                started.fulfill()
                Thread.sleep(forTimeInterval: 0.3)
                finished.set()
            }
        }
        await fulfillment(of: [started], timeout: 10)

        XCTAssertTrue(gate.close(waitingUntil: Date(timeIntervalSinceNow: 20)))
        XCTAssertTrue(finished.isSet, "close must not return in the middle of a move")
    }

    func testAMoveThatNeverEndsDoesNotHoldTheGateForEver() async throws {
        let gate = MoveGate()
        let started = expectation(description: "move started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        Thread.detachNewThread {
            try? gate.run {
                started.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [started], timeout: 10)

        XCTAssertFalse(gate.close(waitingUntil: Date(timeIntervalSinceNow: 0.2)))
    }

    func testAClosedGateMovesNothing() throws {
        let gate = MoveGate()
        let source = workDir.appendingPathComponent("render.wav")
        let destination = outDir.appendingPathComponent("render.wav")
        try Data("audio".utf8).write(to: source)
        gate.close(waitingUntil: Date())

        XCTAssertThrowsError(try FileManager.moveAtomically(at: source, to: destination, gate: gate)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outDir.path), [])
    }

    // MARK: - Helpers

    private func readyItem(_ name: String, seconds: Double) throws -> FileItem {
        let tools = try IntegrationFFmpeg.locate()
        var item = FileItem(url: try IntegrationFFmpeg.makeSineWAV(
            ffmpeg: tools.ffmpeg, directory: workDir, name: "\(name).wav",
            durationSeconds: seconds, sampleRate: 44100
        ))
        item.status = .ready(AudioStats(rms: -20, peak: -3, crest: 17, lufs: -20))
        item.fileInfo = FileInfo(format: "wav", sampleRate: 44100, channelCount: 1,
                                 bitDepth: 16, duration: seconds, bitRate: nil)
        return item
    }

    private func wait(_ what: String, until condition: () throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(60)
        while try !condition() {
            guard Date() < deadline else { return XCTFail("timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// Set on one thread and read on another.
private nonisolated final class Finished: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
