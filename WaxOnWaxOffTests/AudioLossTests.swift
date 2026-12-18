import XCTest
@testable import WaxOnWaxOff

/// Ways a batch could lose audio and still report a success, each run through
/// the real processors and the bundled FFmpeg.
final class AudioLossTests: XCTestCase {
    private var workDir: URL!
    private var tools: FFmpegManager.Paths!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tools = try IntegrationFFmpeg.locate()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-loss-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        try super.tearDownWithError()
    }

    // MARK: Length

    /// A variable-bitrate MP3 with no Xing header, whose length ffprobe can
    /// only guess: a loud noisy start and a long quiet rest put the guess far
    /// from the 40 s that are there.
    private func makeUnmeasurableMP3(_ name: String) async throws -> URL {
        let url = workDir.appendingPathComponent(name)
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "anoisesrc=d=8:a=0.4:seed=1:r=44100",
            "-f", "lavfi", "-i", "sine=f=300:d=32:r=44100",
            "-filter_complex", "[0:a][1:a]concat=n=2:v=0:a=1",
            "-c:a", "libmp3lame", "-q:a", "4", "-write_xing", "0", url.path,
        ])
        let claimed = await FFmpegRunner.audioStreamDuration(ffprobe: tools.ffprobe, url: url)
        XCTAssertGreaterThan(abs(try XCTUnwrap(claimed) - 40), 5, "the fixture must claim a wrong length to test anything")
        return url
    }

    func testDynamicLevelingKeepsTheWholeFileWhenItsLengthIsAGuess() async throws {
        let input = try await makeUnmeasurableMP3("guess.mp3")
        var settings = WaxOnSettings()
        settings.dynamicLevelingEnabled = true
        let batch = try await AudioProcessor(settings: settings).run(inputs: [JobInput(id: UUID(), url: input)])
        let result = try XCTUnwrap(batch.successes.first, batch.failures.map(\.message).joined())
        let length = await FFmpegRunner.audioStreamDuration(ffprobe: tools.ffprobe, url: result.outputs[0])
        XCTAssertEqual(try XCTUnwrap(length), 40, accuracy: 0.2)
        XCTAssertNil(result.sourceIssue, "nothing is wrong with the file")
    }

    func testChaptersAreBoundedByTheAudioNotTheGuess() async throws {
        // A .aac that starts loud: the guess takes its high bitrate for the
        // whole file, and comes out too short.
        let input = workDir.appendingPathComponent("show.aac")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "anoisesrc=d=8:a=0.4:seed=1:r=44100",
            "-f", "lavfi", "-i", "sine=f=300:d=32:r=44100",
            "-filter_complex", "[0:a][1:a]concat=n=2:v=0:a=1",
            "-c:a", "aac", "-q:a", "1", "-f", "adts", input.path,
        ])
        let claimed = await FFmpegRunner.audioStreamDuration(ffprobe: tools.ffprobe, url: input)
        XCTAssertLessThan(try XCTUnwrap(claimed), 35, "the fixture must claim too short a length")

        var metadata = EpisodeMetadata()
        metadata.chapters = [Chapter(start: 0, title: "Start"), Chapter(start: 36, title: "Near the end")]
        var settings = WaxOffSettings()
        settings.outputMode = .mp3
        settings.outputDirectoryPath = workDir.path
        let batch = try await DeliveryProcessor().run(
            inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: metadata)], settings: settings
        )
        let mp3 = try XCTUnwrap(batch.successes.first?.outputURLs.first)
        let chapters = try await FFmpegRunner.captureStdout(exe: tools.ffprobe, args: [
            "-v", "error", "-show_chapters", "-of", "json", mp3.path,
        ])
        XCTAssertTrue(chapters.contains("Near the end"), chapters)
    }

    // MARK: Names that differ only in case

    private func twoInterviews() throws -> [URL] {
        try [("guestA", "Interview.wav"), ("guestB", "interview.wav")].map { folder, name in
            let dir = workDir.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return try IntegrationFFmpeg.makeSineWAV(
                ffmpeg: tools.ffmpeg, directory: dir, name: name, durationSeconds: 1, sampleRate: 44100
            )
        }
    }

    private func outputFolder() throws -> URL {
        let out = workDir.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        return out
    }

    func testWaxOnWritesBothFilesWhenNamesDifferOnlyInCase() async throws {
        let out = try outputFolder()
        var settings = WaxOnSettings()
        settings.outputDirectoryPath = out.path
        let batch = try await AudioProcessor(settings: settings)
            .run(inputs: try twoInterviews().map { JobInput(id: UUID(), url: $0) })
        XCTAssertEqual(batch.successes.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 2)
    }

    func testWaxOffWritesBothFilesWhenNamesDifferOnlyInCase() async throws {
        let out = try outputFolder()
        var settings = WaxOffSettings()
        settings.outputMode = .both
        settings.outputDirectoryPath = out.path
        let batch = try await DeliveryProcessor().run(
            inputs: try twoInterviews().map { DeliveryJobInput(id: UUID(), url: $0, metadata: EpisodeMetadata()) },
            settings: settings
        )
        XCTAssertEqual(batch.successes.count, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path).count, 4)
    }

    func testASourceThatIsAnOutputUnderAnotherCaseIsNotTrashed() {
        let source = JobInput(id: UUID(), url: URL(fileURLWithPath: "/r/Show-44kwaxon.wav"))
        let other = JobInput(id: UUID(), url: URL(fileURLWithPath: "/r/show.wav"))
        let trashed = AudioProcessor.sourcesToTrash(inputs: [source, other], successes: [
            JobResult(id: source.id, input: source.url, outputs: [URL(fileURLWithPath: "/r/Show-44kwaxon-44kwaxon.wav")]),
            JobResult(id: other.id, input: other.url, outputs: [URL(fileURLWithPath: "/r/show-44kwaxon.wav")]),
        ], failures: [])
        XCTAssertEqual(trashed, [other.url])
    }

    // MARK: Damaged sources

    /// A 20 s recording with the second half of its bytes gone, or cut where
    /// `keeping` says.
    private func makeCutFile(_ ext: String, codec: [String], keeping: (Data) -> Int = { $0.count / 2 }) throws -> URL {
        let whole = workDir.appendingPathComponent("whole.\(ext)")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=f=300:d=20:r=44100",
            "-ac", "2",
        ] + codec + [whole.path])
        let data = try Data(contentsOf: whole)
        let cut = workDir.appendingPathComponent("cut.\(ext)")
        try data.prefix(keeping(data)).write(to: cut)
        try FileManager.default.removeItem(at: whole)
        return cut
    }

    private static let cutFormats: [(String, [String])] = [
        ("wav", ["-c:a", "pcm_s16le"]),
        ("aiff", ["-c:a", "pcm_s16be"]),
        ("flac", ["-c:a", "flac"]),
        ("mp3", ["-c:a", "libmp3lame", "-b:a", "128k"]),
        ("caf", ["-c:a", "pcm_s16le"]),
        ("m4a", ["-c:a", "aac", "-movflags", "frag_keyframe+empty_moov", "-frag_duration", "1000000"]),
    ]

    /// A cut between two packets leaves FFmpeg nothing to remark on. 2.22.1
    /// took such a file for a whole one, and its original could go to the Trash.
    func testACutBetweenTwoPacketsIsReportedInEitherMode() async throws {
        for (ext, sizeField) in [("wav", 4), ("caf", 8)] {
            let input = try makeCutFile(ext, codec: ["-c:a", "pcm_s16le"], keeping: { data in
                let audio = data.range(of: Data("data".utf8))!.upperBound + sizeField + (ext == "caf" ? 4 : 0)
                return audio + 8 * 65_536
            })
            let log = try await FFmpegRunner.captureLog(exe: tools.ffmpeg, args:
                ["-nostdin", "-hide_banner"] + FFmpegRunner.readLogFlags + ["-i", input.path, "-f", "null", "-"])
            XCTAssertFalse(log.contains("[error]") || log.contains("corrupt"), "\(ext) must be cut where FFmpeg can't tell: \(log)")

            let on = try await AudioProcessor(settings: WaxOnSettings()).run(inputs: [JobInput(id: UUID(), url: input)])
            XCTAssertEqual(on.successes.first?.sourceIssue, .audioMissing(seconds: nil), "WaxOn \(ext)")
            var settings = WaxOffSettings()
            settings.outputMode = .wav
            let off = try await DeliveryProcessor().run(
                inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: settings
            )
            XCTAssertEqual(off.successes.first?.sourceIssue, .audioMissing(seconds: nil), "WaxOff \(ext)")
        }
    }

    /// A recorder that loses power leaves the size in an RF64 header at 0. The
    /// audio is all there, FFmpeg reads none of it and exits 0, and 2.22.1
    /// called the empty output a success and sent the original to the Trash.
    func testASourceThatGivesNoAudioFailsAndKeepsItsOriginal() async throws {
        let input = workDir.appendingPathComponent("unclosed.wav")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=f=300:d=3:r=48000",
            "-ac", "2", "-c:a", "pcm_s24le", "-rf64", "always", input.path,
        ])
        var data = try Data(contentsOf: input)
        let sizes = data.range(of: Data("ds64".utf8))!.upperBound + 4
        data.replaceSubrange(sizes..<(sizes + 24), with: Data(count: 24))
        try data.write(to: input)

        let out = workDir.appendingPathComponent("out", isDirectory: true)
        let trash = workDir.appendingPathComponent("Trash", isDirectory: true)
        for folder in [out, trash] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func assertNothingWritten(_ name: String) throws {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], name)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: trash.path), [], name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), name)
        }

        let cases: [(String, (inout WaxOnSettings) -> Void)] = [
            ("plain", { _ in }),
            ("leveling and norm", { $0.dynamicLevelingEnabled = true; $0.loudnormEnabled = true }),
            ("loud spots", { $0.loudSpotsEnabled = true }),
            ("split", { $0.outputChannels = .splitLR }),
        ]
        for (name, change) in cases {
            var settings = WaxOnSettings()
            settings.outputDirectoryPath = out.path
            change(&settings)
            let on = try await AudioProcessor(
                settings: settings, trashOriginals: true,
                moveToTrash: { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) }
            ).run(inputs: [JobInput(id: UUID(), url: input)])
            XCTAssertEqual(on.successes.count, 0, name)
            XCTAssertEqual(on.failures.map(\.message), [ProcessingError.noAudioRead.localizedDescription], name)
            try assertNothingWritten(name)
        }

        for mode in OutputMode.allCases {
            var settings = WaxOffSettings()
            settings.outputMode = mode
            settings.outputDirectoryPath = out.path
            let off = try await DeliveryProcessor().run(
                inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: settings
            )
            XCTAssertEqual(off.successes.count, 0, "\(mode)")
            XCTAssertEqual(off.failures.map(\.message), [ProcessingError.noAudioRead.localizedDescription], "\(mode)")
            try assertNothingWritten("\(mode)")
        }
    }

    /// Silence is audio: it must not be taken for a file that gave none.
    func testASilentRecordingStillSucceeds() async throws {
        let input = workDir.appendingPathComponent("silent.wav")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "2",
            "-c:a", "pcm_s24le", input.path,
        ])
        let on = try await AudioProcessor(settings: WaxOnSettings()).run(inputs: [JobInput(id: UUID(), url: input)])
        XCTAssertEqual(on.successes.count, 1, on.failures.map(\.message).joined())
        var settings = WaxOffSettings()
        settings.outputMode = .wav
        let off = try await DeliveryProcessor().run(
            inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: settings
        )
        XCTAssertEqual(off.successes.count, 1, off.failures.map(\.message).joined())
    }

    /// SoX and arecord leave a placeholder for the size when they write to a
    /// pipe. The audio is all there, and 2.22.1 warned about it.
    func testACompleteWAVWithAPlaceholderSizeHasNoIssue() async throws {
        let input = try IntegrationFFmpeg.makeSineWAV(
            ffmpeg: tools.ffmpeg, directory: workDir, name: "piped.wav", durationSeconds: 3, sampleRate: 44100
        )
        var data = try Data(contentsOf: input)
        let size = data.range(of: Data("data".utf8))!.upperBound
        data.replaceSubrange(size..<(size + 4), with: [0x00, 0xF0, 0xFF, 0x7F])
        try data.write(to: input)
        let batch = try await AudioProcessor(settings: WaxOnSettings()).run(inputs: [JobInput(id: UUID(), url: input)])
        XCTAssertEqual(batch.successes.count, 1)
        XCTAssertNil(batch.successes.first?.sourceIssue)
    }

    func testACutRecordingIsReportedAndItsOriginalKept() async throws {
        let trash = workDir.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        for (ext, codec) in Self.cutFormats {
            let input = try makeCutFile(ext, codec: codec)
            let collector = LossLog()
            let processor = AudioProcessor(
                settings: WaxOnSettings(), trashOriginals: true,
                moveToTrash: { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) },
                onLog: { message, _ in collector.append(message) }
            )
            let batch = try await processor.run(inputs: [JobInput(id: UUID(), url: input)])
            let result = try XCTUnwrap(batch.successes.first, "\(ext): what is there is still worth having")
            XCTAssertEqual(result.sourceIssue?.isAudioMissing, true, "\(ext): \(String(describing: result.sourceIssue))")
            XCTAssertTrue(FileManager.default.fileExists(atPath: input.path), "\(ext): the original must stay")
            XCTAssertTrue(collector.lines.contains { $0.hasPrefix("⚠ cut.\(ext) may be") }, "\(ext): \(collector.lines)")
        }
    }

    func testWaxOffReportsACutRecording() async throws {
        var settings = WaxOffSettings()
        settings.outputMode = .wav
        for (ext, codec) in Self.cutFormats {
            let input = try makeCutFile(ext, codec: codec)
            let batch = try await DeliveryProcessor().run(
                inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: settings
            )
            XCTAssertEqual(batch.successes.first?.sourceIssue?.isAudioMissing, true, ext)
        }
    }

    /// The other half of the rule: a healthy file of every kind passes clean.
    func testHealthyFilesHaveNoIssueInEitherMode() async throws {
        let formats: [(String, [String])] = Self.cutFormats + [
            ("m4a", ["-c:a", "aac"]), ("aac", ["-c:a", "aac", "-f", "adts"]), ("caf", ["-c:a", "pcm_s24le"]),
        ]
        var wav = WaxOffSettings()
        wav.outputMode = .wav
        for (ext, codec) in formats {
            let input = workDir.appendingPathComponent("healthy.\(ext)")
            try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
                "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi", "-i", "sine=f=300:d=5:r=48000", "-ac", "2",
            ] + codec + [input.path])
            let on = try await AudioProcessor(settings: WaxOnSettings()).run(inputs: [JobInput(id: UUID(), url: input)])
            XCTAssertEqual(on.successes.count, 1, ext)
            XCTAssertNil(on.successes.first?.sourceIssue, "WaxOn \(ext)")
            let off = try await DeliveryProcessor().run(
                inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: wav
            )
            XCTAssertEqual(off.successes.count, 1, ext)
            XCTAssertNil(off.successes.first?.sourceIssue, "WaxOff \(ext)")
        }
    }

    // MARK: Past 4 GB

    /// A file that long is too slow to render here. What makes FFmpeg able to
    /// switch to RF64 is the space it reserves in the header, which shows in a
    /// file of any length.
    func testEveryWAVReservesRoomForAnRF64Header() async throws {
        let input = try IntegrationFFmpeg.makeSineWAV(
            ffmpeg: tools.ffmpeg, directory: workDir, name: "short.wav", durationSeconds: 1, sampleRate: 44100
        )
        let on = try await AudioProcessor(settings: WaxOnSettings()).run(inputs: [JobInput(id: UUID(), url: input)])
        var settings = WaxOffSettings()
        settings.outputMode = .wav
        let off = try await DeliveryProcessor().run(
            inputs: [DeliveryJobInput(id: UUID(), url: input, metadata: EpisodeMetadata())], settings: settings
        )
        for url in [try XCTUnwrap(on.successes.first?.outputs.first), try XCTUnwrap(off.successes.first?.outputURLs.first)] {
            let header = try Data(contentsOf: url).prefix(4096)
            XCTAssertEqual(header.prefix(4), Data("RIFF".utf8), "a short file stays a plain WAV")
            XCTAssertNotNil(header.range(of: Data("JUNK".utf8)), url.lastPathComponent)
        }
    }
}

private nonisolated final class LossLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func append(_ line: String) { lock.lock(); stored.append(line); lock.unlock() }
    var lines: [String] { lock.lock(); defer { lock.unlock() }; return stored }
}
