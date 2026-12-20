import XCTest
@testable import WaxOnWaxOff

/// A file's own channel choice in WaxOn's list: what it means against the
/// Channels setting, who can change it when, and what the row says.
@MainActor
final class PerFileChannelTests: XCTestCase {
    private var scratch: ScratchDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        scratch = try ScratchDefaults()
    }

    override func tearDownWithError() throws {
        scratch?.remove()
        scratch = nil
        try super.tearDownWithError()
    }

    private static let stats = AudioStats(rms: -20, peak: -3, crest: 17, lufs: -20)

    private func makeViewModel(count: Int) -> ContentViewModel {
        let vm = ContentViewModel(defaults: scratch.defaults)
        vm.files = (0..<count).map {
            var item = FileItem(url: URL(fileURLWithPath: "/r/\($0).wav"))
            item.status = .ready(Self.stats)
            return item
        }
        return vm
    }

    private func settings(_ output: WaxOnSettings.OutputChannels, _ channel: WaxOnSettings.MonoChannel) -> WaxOnSettings {
        var settings = WaxOnSettings()
        settings.outputChannels = output
        settings.channel = channel
        return settings
    }

    private func file(channels: Int, mode: WaxOnChannelMode?) -> FileItem {
        var item = FileItem(url: URL(fileURLWithPath: "/r/a.wav"))
        item.fileInfo = FileInfo(format: "WAV", sampleRate: 48_000, channelCount: channels,
                                 bitDepth: 24, duration: 1, bitRate: nil)
        item.channelMode = mode
        return item
    }

    // MARK: - Against the Channels setting

    func testAFileWithoutAChoiceFollowsTheSettings() {
        for output in WaxOnSettings.OutputChannels.allCases {
            let batch = settings(output, .right)
            XCTAssertEqual(batch.applying(nil), batch)
        }
    }

    func testAChoiceReplacesWhateverTheBatchIsSetTo() {
        for output in WaxOnSettings.OutputChannels.allCases {
            let batch = settings(output, .right)
            XCTAssertEqual(batch.applying(.stereo).outputChannels, .stereo)
            XCTAssertEqual(batch.applying(.monoLeft).outputChannels, .mono)
            XCTAssertEqual(batch.applying(.monoLeft).channel, .left, "Mono brings its own channel")
            XCTAssertEqual(batch.applying(.monoRight).outputChannels, .mono)
            XCTAssertEqual(batch.applying(.monoRight).channel, .right)
        }
    }

    func testAChoiceChangesNothingButTheChannels() {
        var batch = settings(.splitLR, .right)
        batch.loudnormEnabled = true
        batch.sampleRate = .s48000
        var applied = batch.applying(.monoLeft)
        applied.outputChannels = batch.outputChannels
        applied.channel = batch.channel
        XCTAssertEqual(applied, batch)
    }

    // MARK: - Setting it

    func testANewFileFollowsTheSettings() {
        XCTAssertNil(FileItem(url: URL(fileURLWithPath: "/r/a.wav")).channelMode)
    }

    func testSetsEverySelectedRowAndLeavesTheOthersAlone() {
        let vm = makeViewModel(count: 3)
        vm.setChannelMode(.monoRight, for: [vm.files[0].id, vm.files[2].id, UUID()])
        XCTAssertEqual(vm.files.map(\.channelMode), [.monoRight, nil, .monoRight])

        vm.setChannelMode(nil, for: [vm.files[0].id])
        XCTAssertEqual(vm.files.map(\.channelMode), [nil, nil, .monoRight])
    }

    func testTheMenuChecksOnlyWhatEveryTargetHas() {
        let vm = makeViewModel(count: 2)
        let ids = Set(vm.files.map(\.id))
        XCTAssertTrue(vm.allFiles(in: ids, have: nil))

        vm.setChannelMode(.stereo, for: [vm.files[0].id])
        XCTAssertFalse(vm.allFiles(in: ids, have: .stereo))
        XCTAssertFalse(vm.allFiles(in: ids, have: nil), "a mixed selection does not follow the settings")

        vm.setChannelMode(.stereo, for: ids)
        XCTAssertTrue(vm.allFiles(in: ids, have: .stereo))
    }

    func testProcessedRowsAndARunningBatchKeepTheirChoice() {
        let vm = makeViewModel(count: 2)
        vm.files[0].status = .processed(outputURLs: [URL(fileURLWithPath: "/r/0-44kwaxon.wav")])
        let ids = Set(vm.files.map(\.id))
        vm.setChannelMode(.stereo, for: ids)
        XCTAssertEqual(vm.files.map(\.channelMode), [nil, .stereo])

        vm.isProcessing = true
        vm.setChannelMode(.monoLeft, for: ids)
        XCTAssertEqual(vm.files.map(\.channelMode), [nil, .stereo])
        vm.isProcessing = false
    }

    func testAPresetLeavesEachFilesChoiceAlone() throws {
        let vm = makeViewModel(count: 1)
        vm.setChannelMode(.stereo, for: [vm.files[0].id])
        vm.applyPreset(try XCTUnwrap(WaxOnPreset.builtIn.first))
        XCTAssertEqual(vm.files[0].channelMode, .stereo)
        XCTAssertFalse(vm.presetIsModified, "a file's choice is not a setting")
    }

    // MARK: - What the row says

    func testTheConversionBadgeGivesWayToTheFilesOwnBadge() {
        let mono = settings(.mono, .left)
        XCTAssertEqual(FileListView.channelBadge(for: file(channels: 2, mode: nil), settings: mono)?.label, "STEREO→MONO L")
        for mode in WaxOnChannelMode.allCases {
            XCTAssertNil(FileListView.channelBadge(for: file(channels: 2, mode: mode), settings: mono))
            XCTAssertNil(FileListView.channelBadge(for: file(channels: 1, mode: mode), settings: settings(.splitLR, .left)))
        }
    }

    func testAMultichannelFileStillSaysItIsDownmixed() {
        let mono = settings(.mono, .left)
        XCTAssertEqual(FileListView.channelBadge(for: file(channels: 6, mode: .stereo), settings: mono)?.label, "MULTI→STEREO")
        XCTAssertEqual(FileListView.channelBadge(for: file(channels: 6, mode: .monoRight), settings: settings(.stereo, .left))?.label, "MULTI→MONO")
    }

    // MARK: - Saved settings and presets

    /// The blob 2.24.1 saved: the choice lives on the file, so nothing about
    /// what is stored has changed.
    private static let savedSettings = #"""
    {"sampleRate":48000,"outputChannels":"splitLR","channel":"right","loudnormEnabled":true,
     "loudnormTarget":-24,"highPassEnabled":false,"phaseRotationEnabled":false,
     "dynamicLevelingEnabled":false,"dynamicLevelingAmount":0.25,"loudSpotsEnabled":true,
     "loudSpotsThreshold":6,"outputDirectoryPath":"/r/out"}
    """#

    private var expectedSettings: WaxOnSettings {
        WaxOnSettings(
            sampleRate: .s48000, outputChannels: .splitLR, channel: .right, loudnormEnabled: true,
            loudnormTarget: -24, highPassEnabled: false, phaseRotationEnabled: false,
            dynamicLevelingEnabled: false, dynamicLevelingAmount: 0.25, loudSpotsEnabled: true,
            loudSpotsThreshold: 6, outputDirectoryPath: "/r/out"
        )
    }

    func testSettingsSavedBeforeThisLoadAsTheyWere() {
        scratch.defaults.set(Data(Self.savedSettings.utf8), forKey: "WaxOnSettings")
        XCTAssertEqual(ContentViewModel(defaults: scratch.defaults).settings, expectedSettings)
    }

    func testAPresetSavedBeforeThisLoadsAsItWas() throws {
        let id = "B0000000-0000-0000-0000-000000000001"
        let json = #"{"id":"\#(id)","name":"Two mics","settings":\#(Self.savedSettings)}"#
        let preset = try JSONDecoder().decode(WaxOnPreset.self, from: Data(json.utf8))
        XCTAssertEqual(preset.settings, expectedSettings)
    }

    func testAFilesChoiceIsNotSaved() throws {
        let vm = makeViewModel(count: 1)
        vm.settings.loudnormEnabled = true
        let before = scratch.defaults.data(forKey: "WaxOnSettings")
            .flatMap { try? JSONDecoder().decode(WaxOnSettings.self, from: $0) }
        vm.setChannelMode(.stereo, for: [vm.files[0].id])
        XCTAssertEqual(WaxOnSettings.load(from: scratch.defaults), before)
    }
}

/// The per-file choice through to the files on disk, with the bundled FFmpeg.
@MainActor
final class PerFileChannelOutputTests: XCTestCase {
    private var tools: FFmpegManager.Paths!
    private var workDir: URL!
    private var scratch: ScratchDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tools = try IntegrationFFmpeg.locate()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-channels-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        scratch = try ScratchDefaults()
    }

    override func tearDownWithError() throws {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        scratch?.remove()
        scratch = nil
        try super.tearDownWithError()
    }

    /// Two channels 20 dB apart, the left the louder, so a mono output shows
    /// which one it was made from.
    private func stereoSource(_ name: String) throws -> URL {
        let url = workDir.appendingPathComponent("\(name).wav")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
            "-af", "pan=stereo|c0=c0|c1=0.1*c0", "-ar", "44100", "-c:a", "pcm_s16le", url.path
        ])
        return url
    }

    private func channelCount(_ url: URL) async throws -> Int {
        let out = try await FFmpegRunner.captureStdout(exe: tools.ffprobe, args: [
            "-v", "error", "-select_streams", "a:0",
            "-show_entries", "stream=channels", "-of", "default=nw=1:nk=1", url.path
        ])
        return try XCTUnwrap(Int(out.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// RMS in dBFS of channel 0, past the high-pass filter's start.
    private func level(_ url: URL) async throws -> Double {
        let out = try await FFmpegRunner.captureStdout(exe: tools.ffmpeg, args: [
            "-nostdin", "-hide_banner", "-loglevel", "error", "-i", url.path,
            "-af", "atrim=start=0.5,pan=mono|c0=c0,astats=metadata=1,ametadata=mode=print:key=lavfi.astats.Overall.RMS_level:file=-",
            "-f", "null", "/dev/null"
        ])
        let last = try XCTUnwrap(out.split(separator: "\n").last { $0.contains("RMS_level=") })
        return try XCTUnwrap(Double(last.split(separator: "=")[1]))
    }

    /// The list the view model builds, so this covers the row's choice reaching
    /// the job and the finished row as well as the render.
    func testAMixedBatchWritesEachFileWithItsOwnChannels() async throws {
        let mono = try IntegrationFFmpeg.makeSineWAV(
            ffmpeg: tools.ffmpeg, directory: workDir, name: "mono.wav", durationSeconds: 2, sampleRate: 44100
        )
        let rows: [(url: URL, mode: WaxOnChannelMode?)] = [
            (try stereoSource("follows"), nil),
            (try stereoSource("stereo"), .stereo),
            (try stereoSource("left"), .monoLeft),
            (try stereoSource("right"), .monoRight),
            (mono, .stereo),
        ]
        let vm = ContentViewModel(defaults: scratch.defaults)
        vm.settings.outputDirectoryPath = workDir.path
        vm.settings.outputChannels = .mono
        vm.settings.channel = .right
        vm.files = rows.map { row in
            var item = FileItem(url: row.url)
            item.status = .ready(AudioStats(rms: -20, peak: -3, crest: 17, lufs: -20))
            item.fileInfo = FileInfo(format: "WAV", sampleRate: 44_100, channelCount: row.url == mono ? 1 : 2,
                                     bitDepth: 16, duration: 2, bitRate: nil)
            return item
        }
        for (file, row) in zip(vm.files, rows) { vm.setChannelMode(row.mode, for: [file.id]) }

        vm.process()
        await vm.processingTask?.value
        // Each row is updated from a task of its own, queued as its job ends.
        let deadline = Date().addingTimeInterval(30)
        while !vm.files.allSatisfy({ !$0.outputs.isEmpty }) {
            guard Date() < deadline else { return XCTFail("rows never finished: \(vm.files.map(\.status))") }
            try await Task.sleep(nanoseconds: 5_000_000)
        }

        var counts: [Int] = []
        for file in vm.files {
            XCTAssertEqual(file.outputs.count, 1)
            counts.append(try await channelCount(file.outputs[0].url))
        }
        XCTAssertEqual(counts, [1, 2, 1, 1, 2])
        XCTAssertEqual(vm.files.map { $0.outputs[0].sourceChannel }, [1, nil, 0, 1, nil],
                       "playback compares each output with the channel it was made from")

        let follows = try await level(vm.files[0].outputs[0].url)
        let left = try await level(vm.files[2].outputs[0].url)
        let right = try await level(vm.files[3].outputs[0].url)
        XCTAssertEqual(left - right, 20, accuracy: 0.5, "Left and Right must take their own channels")
        XCTAssertEqual(follows, right, accuracy: 0.1, "no choice follows the panel's Right")
    }

    /// In a Split L/R batch a file with a choice is written once, and only the
    /// files that follow the setting are split.
    func testAChoiceTakesAFileOutOfSplitLR() async throws {
        var settings = WaxOnSettings()
        settings.outputChannels = .splitLR
        settings.outputDirectoryPath = workDir.path
        let split = JobInput(id: UUID(), url: try stereoSource("split"))
        let stereo = JobInput(id: UUID(), url: try stereoSource("room"), channelMode: .stereo)
        let mono = JobInput(id: UUID(), url: try stereoSource("solo"), channelMode: .monoLeft)

        let batch = try await AudioProcessor(settings: settings).run(inputs: [split, stereo, mono])
        XCTAssertEqual(batch.failures.map(\.message), [])
        func outputs(_ job: JobInput) throws -> [URL] {
            try XCTUnwrap(batch.successes.first { $0.id == job.id }).outputs
        }
        XCTAssertEqual(try outputs(split).map(\.lastPathComponent), ["split-L-44kwaxon.wav", "split-R-44kwaxon.wav"])
        XCTAssertEqual(try outputs(stereo).map(\.lastPathComponent), ["room-44kwaxon.wav"])
        XCTAssertEqual(try outputs(mono).map(\.lastPathComponent), ["solo-44kwaxon.wav"])

        let stereoCount = try await channelCount(try outputs(stereo)[0])
        let monoCount = try await channelCount(try outputs(mono)[0])
        XCTAssertEqual(stereoCount, 2)
        XCTAssertEqual(monoCount, 1)
    }
}
