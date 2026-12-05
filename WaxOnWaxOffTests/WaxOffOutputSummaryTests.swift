import XCTest
@testable import WaxOnWaxOff

/// Covers the lines of WaxOff's Output card, which have to say what
/// `DeliveryProcessor` actually writes: a 24-bit WAV at the sample rate
/// setting, and an MP3 at the bitrate setting and always 44.1 kHz.
final class WaxOffOutputSummaryTests: XCTestCase {
    private func settings(_ mode: OutputMode, sampleRate: Int = 44100, bitrate: Int = 160) -> WaxOffSettings {
        var s = WaxOffSettings()
        s.outputMode = mode
        s.sampleRate = sampleRate
        s.mp3Bitrate = bitrate
        return s
    }

    func testBothListsTheWAVThenTheMP3() {
        XCTAssertEqual(WaxOffOutputSummary.rows(for: settings(.both)), [
            .init(name: "WAV", detail: "24-bit · 44.1 kHz"),
            .init(name: "MP3", detail: "160 kbps · 44.1 kHz"),
        ])
    }

    func testWAVOnlyFollowsTheSampleRate() {
        XCTAssertEqual(WaxOffOutputSummary.rows(for: settings(.wav, sampleRate: 48000)), [
            .init(name: "WAV", detail: "24-bit · 48 kHz"),
        ])
    }

    func testMP3StaysAt44100WhateverTheSampleRate() {
        XCTAssertEqual(WaxOffOutputSummary.rows(for: settings(.mp3, sampleRate: 48000, bitrate: 192)), [
            .init(name: "MP3", detail: "192 kbps · 44.1 kHz"),
        ])
    }

    func testBothAt48kHzDiffersOnlyInTheWAVLine() {
        let rows = WaxOffOutputSummary.rows(for: settings(.both, sampleRate: 48000, bitrate: 128))
        XCTAssertEqual(rows.map(\.detail), ["24-bit · 48 kHz", "128 kbps · 44.1 kHz"])
    }
}
