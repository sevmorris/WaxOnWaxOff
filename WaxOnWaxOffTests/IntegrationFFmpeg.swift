import Foundation
import XCTest
@testable import WaxOnWaxOff

/// Shared FFmpeg-binary helpers for integration tests. The bundled binaries
/// live next to the project source and are fetched by
/// `scripts/fetch-ffmpeg.sh`; tests `XCTSkip` cleanly when they're absent so
/// suites still run on machines that haven't fetched them.
enum IntegrationFFmpeg {
    static func locate() throws -> FFmpegManager.Paths {
        let root = projectRoot()
        let ffmpeg = root.appendingPathComponent("WaxOnWaxOff/ffmpeg")
        let ffprobe = root.appendingPathComponent("WaxOnWaxOff/ffprobe")
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: ffmpeg.path),
              fm.isExecutableFile(atPath: ffprobe.path) else {
            throw XCTSkip("FFmpeg binaries missing — run ./scripts/fetch-ffmpeg.sh")
        }
        return FFmpegManager.Paths(ffmpeg: ffmpeg.path, ffprobe: ffprobe.path)
    }

    static func makeSineWAV(
        ffmpeg: String,
        directory: URL,
        name: String,
        durationSeconds: Double,
        sampleRate: Int,
        channels: Int = 1,
        amplitude: Double = 1.0
    ) throws -> URL {
        let out = directory.appendingPathComponent(name)
        // Full-scale sine measures about -21.8 LUFS; scale it to model an
        // under-recorded source. Omitted entirely at 1.0 so the filter graph
        // existing callers get is byte-for-byte what it always was.
        let gain = amplitude == 1.0 ? [] : ["-af", "volume=\(amplitude)"]
        try run(ffmpeg: ffmpeg, args: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=\(durationSeconds)"
        ] + gain + [
            "-ar", "\(sampleRate)", "-ac", "\(channels)",
            "-c:a", "pcm_s16le",
            out.path
        ])
        return out
    }

    /// A sine WAV titled "Café" in Latin-1, as older recorders and taggers write
    /// it: its é is the single byte 0xE9, which is not valid UTF-8. FFmpeg
    /// takes its arguments as UTF-8, so the byte is patched in afterwards.
    static func makeLatin1TitledWAV(ffmpeg: String, directory: URL, name: String) throws -> URL {
        let out = directory.appendingPathComponent(name)
        try run(ffmpeg: ffmpeg, args: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=3",
            "-ar", "44100", "-ac", "1", "-c:a", "pcm_s16le",
            "-metadata", "title=Caf#",
            out.path
        ])
        var data = try Data(contentsOf: out)
        let title = try XCTUnwrap(data.range(of: Data("Caf#".utf8)), "the WAV must carry its title")
        data[title.upperBound - 1] = 0xE9
        try data.write(to: out)
        return out
    }

    static func run(ffmpeg: String, args: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let err = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw NSError(domain: "IntegrationFFmpeg", code: Int(process.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: msg.isEmpty ? "ffmpeg exit \(process.terminationStatus)" : msg
            ])
        }
    }

    /// How many running processes carry `path` in their command line. A batch's
    /// ffmpeg and ffprobe runs all name their input, so this counts what a
    /// batch working on files under `path` still has running.
    static func processCount(mentioning path: String) throws -> Int {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "command="]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n")
            .filter { $0.contains(path) }
            .count
    }

    private static func projectRoot() -> URL {
        let testsDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        return testsDir.deletingLastPathComponent()
    }
}
