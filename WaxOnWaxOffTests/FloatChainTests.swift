import XCTest
@testable import WaxOnWaxOff

/// The filters at the start of each chain lift the peaks of a loud, limited
/// mix past full scale. In a 16-bit or 24-bit file FFmpeg ran them in integer,
/// and cut those peaks flat. The same audio as a float file never had the
/// fault, so it is the reference here.
final class FloatChainTests: XCTestCase {
    private var workDir: URL!
    private var tools: FFmpegManager.Paths!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tools = try IntegrationFFmpeg.locate()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxon-float-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        try super.tearDownWithError()
    }

    private func ffmpeg(_ args: [String]) throws {
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: ["-nostdin", "-loglevel", "error", "-y"] + args)
    }

    /// A mix driven hard into a limiter: long flat tops, at −0.4 dBFS. Returned
    /// in `codec`, and as float made from that file, so both hold the same audio.
    private func loudMix(_ codec: String) throws -> (integer: URL, float: URL) {
        let integer = workDir.appendingPathComponent("mix-\(codec).wav")
        try ffmpeg([
            "-f", "lavfi", "-i",
            "aevalsrc='clip(2*sin(2*PI*150*t)+sin(2*PI*330*t),-0.95,0.95)|clip(2*sin(2*PI*140*t)+sin(2*PI*310*t),-0.95,0.95)':s=48000:d=5",
            "-c:a", codec, integer.path,
        ])
        let float = workDir.appendingPathComponent("mix-\(codec)-float.wav")
        try ffmpeg(["-i", integer.path, "-c:a", "pcm_f32le", float.path])
        return (integer, float)
    }

    /// `astats`' overall `label` for a filtergraph over `inputs`, in dBFS.
    private func level(_ label: String, of inputs: [URL], filter: String) async throws -> Double {
        let log = try await FFmpegRunner.capture(exe: tools.ffmpeg, args:
            ["-nostdin", "-hide_banner", "-nostats"] + inputs.flatMap { ["-i", $0.path] }
            + ["-filter_complex", filter + "astats=measure_perchannel=none", "-f", "null", "-"])
        let line = try XCTUnwrap(log.split(separator: "\n").last { $0.contains(label) }, log)
        let value = line.split(separator: " ").last.map(String.init) ?? ""
        return value == "-inf" ? -.infinity : try XCTUnwrap(Double(value), String(line))
    }

    /// The loudest sample of the difference between two files.
    private func difference(_ a: URL, _ b: URL) async throws -> Double {
        try await level("Peak level dB", of: [a, b],
                        filter: "[0:a]aformat=sample_fmts=dblp[a];[1:a]aformat=sample_fmts=dblp,volume=-1:precision=double[b];[a][b]amix=inputs=2:normalize=0,")
    }

    private func waxOn(_ url: URL, _ change: (inout WaxOnSettings) -> Void) async throws -> URL {
        var settings = WaxOnSettings()
        settings.outputChannels = .stereo
        change(&settings)
        let batch = try await AudioProcessor(settings: settings).run(inputs: [JobInput(id: UUID(), url: url)])
        return try XCTUnwrap(batch.successes.first?.outputs.first, batch.failures.map(\.message).joined())
    }

    /// Without this the tests below would pass on a file nothing ever clipped.
    func testTheFixtureGoesPastFullScaleInTheFilters() async throws {
        let mix = try loudMix("pcm_s24le").float
        let peak = try await level("Peak level dB", of: [mix], filter: "[0:a]\(FFmpegFilters.phaseRotation),")
        XCTAssertGreaterThan(peak, 1)
    }

    func testWaxOnTreatsIntegerAndFloatSourcesAlike() async throws {
        for codec in ["pcm_s16le", "pcm_s24le"] {
            let mix = try loudMix(codec)
            let cases: [(String, (inout WaxOnSettings) -> Void)] = [
                ("norm off", { _ in }),
                ("norm on", { $0.loudnormEnabled = true }),
                ("leveling", { $0.dynamicLevelingEnabled = true }),
                ("loud spots", { $0.loudSpotsEnabled = true }),
                ("phase rotation off", { $0.phaseRotationEnabled = false }),
            ]
            for (name, change) in cases {
                let a = try await waxOn(mix.integer, change)
                let b = try await waxOn(mix.float, change)
                let gap = try await difference(a, b)
                XCTAssertLessThan(gap, -100, "\(codec), \(name)")
            }
        }
    }

    /// The fault sat in the intermediate file as well as in the filters, where
    /// a float source lost its peaks too. One constant gain has to leave the
    /// filtered audio's shape alone, so its crest factor must survive.
    func testWaxOnKeepsThePeaksThroughItsIntermediateFile() async throws {
        let mix = try loudMix("pcm_s24le").float
        let output = try await waxOn(mix) { $0.sampleRate = .s48000 }
        let chain = "[0:a]aformat=sample_fmts=dblp,highpass=f=80,\(FFmpegFilters.phaseRotation),"
        let expected = try await level("Peak level dB", of: [mix], filter: chain)
            - level("RMS level dB", of: [mix], filter: chain)
        let actual = try await level("Peak level dB", of: [output], filter: "[0:a]")
            - level("RMS level dB", of: [output], filter: "[0:a]")
        XCTAssertEqual(actual, expected, accuracy: 0.1)
    }

    func testWaxOffTreatsIntegerAndFloatSourcesAlike() async throws {
        var settings = WaxOffSettings()
        settings.outputMode = .wav
        for codec in ["pcm_s16le", "pcm_s24le"] {
            let mix = try loudMix(codec)
            let batch = try await DeliveryProcessor().run(
                inputs: [mix.integer, mix.float].map { DeliveryJobInput(id: UUID(), url: $0, metadata: EpisodeMetadata()) },
                settings: settings
            )
            let outputs = batch.successes.flatMap(\.outputURLs)
            XCTAssertEqual(outputs.count, 2, batch.failures.map(\.message).joined())
            let gap = try await difference(outputs[0], outputs[1])
            XCTAssertLessThan(gap, -100, codec)
        }
    }

    /// FFmpeg scales its downmix for integer audio and not for float, so moving
    /// the chain to float would have made a 5.1 source about 10 dB louder. Six
    /// equal channels, folded with that scaling, come out at their own level.
    func testASurroundSourceIsNotMadeLouderByItsDownmix() async throws {
        for codec in ["pcm_s16le", "pcm_f32le"] {
            let input = workDir.appendingPathComponent("surround-\(codec).wav")
            try ffmpeg([
                "-f", "lavfi", "-i", "sine=frequency=440:duration=3:sample_rate=48000",
                "-af", "pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0", "-c:a", codec, input.path,
            ])
            let source = try await level("RMS level dB", of: [input], filter: "[0:a]")
            for channels in [WaxOnSettings.OutputChannels.mono, .stereo] {
                let output = try await waxOn(input) { $0.outputChannels = channels; $0.phaseRotationEnabled = false }
                let level = try await level("RMS level dB", of: [output], filter: "[0:a]")
                XCTAssertEqual(level, source, accuracy: 0.3, "\(codec) to \(channels)")
            }
        }
    }
}
