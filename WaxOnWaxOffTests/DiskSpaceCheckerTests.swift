import XCTest
@testable import WaxOnWaxOff

/// Which of macOS's two free-space figures the check before a batch goes by.
final class DiskSpaceCheckerTests: XCTestCase {

    /// The startup disk: the important-usage figure also counts purgeable space.
    func testPrefersTheImportantUsageFigure() {
        XCTAssertEqual(DiskSpaceChecker.freeBytes(importantUsage: 500, plain: 300), 500)
    }

    /// Other volumes can report 0 there with plenty free, which blocked every
    /// batch that wrote to one with "0 MB free".
    func testAZeroFallsBackToThePlainFigure() {
        XCTAssertEqual(DiskSpaceChecker.freeBytes(importantUsage: 0, plain: 300), 300)
        XCTAssertEqual(DiskSpaceChecker.freeBytes(importantUsage: nil, plain: 300), 300)
    }

    func testAFullVolumeStillReadsAsFull() {
        XCTAssertEqual(DiskSpaceChecker.freeBytes(importantUsage: 0, plain: 0), 0)
        XCTAssertEqual(DiskSpaceChecker.freeBytes(importantUsage: 0, plain: nil), 0)
    }

    /// Unknown is not full: the check then lets the batch run.
    func testNoFigureIsUnknown() {
        XCTAssertNil(DiskSpaceChecker.freeBytes(importantUsage: nil, plain: nil))
    }
}
