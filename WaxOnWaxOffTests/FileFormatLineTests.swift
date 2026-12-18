import AppKit
import SwiftUI
import XCTest
@testable import WaxOnWaxOff

/// The line of facts above the waveform must keep its size when the pane
/// switches between a file's source and its output, or the waveform under it
/// jumps at every press of S.
@MainActor
final class FileFormatLineTests: XCTestCase {
    private let info = FileInfo(format: "WAV", sampleRate: 48_000, channelCount: 1, bitDepth: 24, duration: 4017, bitRate: 1_152_000)

    private func size(_ file: FileItem) -> CGSize {
        let host = NSHostingView(rootView: FileFormatLine(file: file).fixedSize())
        return host.fittingSize
    }

    private func processed() -> FileItem {
        var file = FileItem(url: URL(fileURLWithPath: "/tmp/talk.wav"))
        file.fileInfo = info
        var output = OutputFile(url: URL(fileURLWithPath: "/tmp/talk-48kwaxon.wav"), label: "")
        output.fileInfo = info
        file.outputs = [output]
        return file
    }

    func testSwitchingSidesKeepsTheLinesSize() {
        var file = processed()
        let output = size(file)
        file.showingSource = true
        let source = size(file)
        XCTAssertEqual(source, output)
    }

    func testABadgeDoesNotMakeTheLineTaller() {
        var plain = FileItem(url: URL(fileURLWithPath: "/tmp/talk.wav"))
        plain.fileInfo = info
        XCTAssertEqual(size(processed()).height, size(plain).height)
    }
}
