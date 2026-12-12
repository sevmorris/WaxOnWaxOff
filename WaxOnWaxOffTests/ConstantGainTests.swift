import AVFoundation
import XCTest
@testable import WaxOnWaxOff

/// WaxOff's promise is one gain for the whole file. Until 2.23 it asked
/// loudnorm for that, and loudnorm changed the level from moment to moment
/// instead when the loudness range was over 9 LU or a peak would have gone past
/// the ceiling. These are the two cases, and the ceiling that still has to hold.
final class ConstantGainTests: XCTestCase {
    private var workDir: URL!
    private var tools: FFmpegManager.Paths!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tools = try IntegrationFFmpeg.locate()
        workDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("waxoff-gain-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workDir { try? FileManager.default.removeItem(at: workDir) }
        try super.tearDownWithError()
    }

    private func source(_ name: String, _ expression: String, seconds: Int) throws -> URL {
        let url = workDir.appendingPathComponent("\(name).wav")
        try IntegrationFFmpeg.run(ffmpeg: tools.ffmpeg, args: [
            "-nostdin", "-loglevel", "error", "-y", "-f", "lavfi",
            "-i", "aevalsrc='\(expression)|\(expression)':s=48000:d=\(seconds)",
            "-c:a", "pcm_s24le", url.path,
        ])
        return url
    }

    private func deliver(_ url: URL, target: Double, sampleRate: Int = 48000) async throws -> URL {
        var settings = WaxOffSettings()
        settings.outputMode = .wav
        settings.sampleRate = sampleRate
        settings.targetLUFS = target
        let batch = try await DeliveryProcessor().run(
            inputs: [DeliveryJobInput(id: UUID(), url: url)], settings: settings)
        return try XCTUnwrap(batch.successes.first?.outputURLs.first, batch.failures.map(\.message).joined())
    }

    private func measure(_ url: URL) async throws -> LoudnormMeasurements {
        let log = try await FFmpegRunner.capture(exe: tools.ffmpeg, args: [
            "-nostdin", "-hide_banner", "-i", url.path, "-af", "loudnorm=print_format=json", "-f", "null", "-",
        ])
        let json = try XCTUnwrap(FFmpegRunner.parseLoudnormJSON(from: log), log)
        return try XCTUnwrap(LoudnormMeasurements(json: json))
    }

    /// The RMS level of the second that starts at `start`, in dBFS.
    private func level(of url: URL, at start: Double) async throws -> Double {
        let log = try await FFmpegRunner.capture(exe: tools.ffmpeg, args: [
            "-nostdin", "-hide_banner", "-nostats", "-i", url.path, "-af",
            "atrim=start=\(start):duration=1,astats=measure_perchannel=none", "-f", "null", "-",
        ])
        let line = try XCTUnwrap(log.split(separator: "\n").last { $0.contains("RMS level dB") }, log)
        return try XCTUnwrap(line.split(separator: " ").last.flatMap { Double($0) }, String(line))
    }

    /// How far apart the gains at different places in the file are, in dB.
    private func gainSpread(from source: URL, to output: URL, at starts: [Double]) async throws -> Double {
        var gains: [Double] = []
        for start in starts {
            gains.append(try await level(of: output, at: start) - level(of: source, at: start))
        }
        return try XCTUnwrap(gains.max()) - XCTUnwrap(gains.min())
    }

    /// Two voices 16 dB apart, ten seconds each in turn.
    func testAWideLoudnessRangeGetsOneGain() async throws {
        let mix = try source("wide", "0.3*sin(2*PI*440*t)*if(lt(mod(t,20),10),1,0.16)", seconds: 60)
        let range = try await measure(mix).inputLRA
        XCTAssertGreaterThan(range, 9, "the fixture has to be past the old limit")

        let output = try await deliver(mix, target: -18)
        let spread = try await gainSpread(from: mix, to: output, at: [4, 14, 24, 34, 44, 54])
        XCTAssertLessThan(spread, 0.05)
        let loudness = try await measure(output).inputI
        XCTAssertEqual(loudness, -18, accuracy: 0.1)
    }

    /// A quiet voice with a short laugh every five seconds. Only the laugh is
    /// limited; the voice around it keeps the one gain.
    func testPeaksPastTheCeilingLeaveTheRestAlone() async throws {
        let mix = try source("laughs", "0.05*sin(2*PI*440*t)*if(lt(mod(t,5),0.2),8,1)", seconds: 30)
        let before = try await measure(mix)
        let target = -1 + 4 - before.inputTP + before.inputI
        XCTAssertEqual(before.peakExcess(targetLUFS: target, ceiling: -1), 4, accuracy: 0.001)

        let output = try await deliver(mix, target: target)
        let spread = try await gainSpread(from: mix, to: output, at: [1, 3.5, 6, 12, 18, 23, 28])
        XCTAssertLessThan(spread, 0.05)
        let peak = try await measure(output).inputTP
        XCTAssertLessThanOrEqual(peak, -0.95)
    }

    /// Bursts of noise are the hardest case for the limiter: what it clips
    /// comes back as new peaks when the rate goes back down. With one limiter
    /// they land up to 1.4 dB over the ceiling.
    func testSharpTransientsStayNearTheCeiling() async throws {
        let mix = try source("hits", "0.1*sin(2*PI*300*t)+0.5*(random(0)*2-1)*exp(-60*mod(t,0.5))", seconds: 12)
        let before = try await measure(mix)
        let target = -1 + 6 - before.inputTP + before.inputI
        for rate in [44100, 48000] {
            let output = try await deliver(mix, target: target, sampleRate: rate)
            let peak = try await measure(output).inputTP
            XCTAssertLessThan(peak, -0.5, "at \(rate) Hz")
        }
    }

    /// A limiter delays the audio by its attack, 5 ms. The second one must not
    /// add to that: a file with limiting lines up with one without.
    func testTheSecondLimiterAddsNoDelay() async throws {
        let mix = try source("clicks", "0.05*sin(2*PI*440*t)+if(between(t,2,2.002),0.5,0)", seconds: 4)
        let before = try await measure(mix)
        let ceilingTarget = -1 - before.inputTP + before.inputI
        let quiet = try await deliver(mix, target: ceilingTarget - 3)
        let limited = try await deliver(mix, target: ceilingTarget + 3)
        let a = try await startOfTheClick(in: quiet), b = try await startOfTheClick(in: limited)
        XCTAssertEqual(a, b, accuracy: 0.001)
    }

    /// When the level first passes half its peak, in seconds.
    private func startOfTheClick(in url: URL) async throws -> Double {
        let file = try AVAudioFile(forReading: url)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: try XCTUnwrap(buffer.floatChannelData)[0], count: Int(buffer.frameLength))
        let peak = samples.reduce(0) { max($0, abs($1)) }
        let first = try XCTUnwrap(samples.firstIndex { abs($0) > peak / 2 })
        return Double(first) / file.processingFormat.sampleRate
    }

    /// With every peak under the ceiling, the limiter changes nothing either.
    /// The tone fades in and out, since the filters ring where one starts cold.
    func testAnOrdinaryMixIsOnlyMadeLouder() async throws {
        let mix = try source("plain", "0.1*sin(2*PI*440*t)*min(1,t)*min(1,8-t)", seconds: 8)
        let output = try await deliver(mix, target: -18)
        let after = try await measure(output), before = try await measure(mix)
        XCTAssertEqual(after.inputI, -18, accuracy: 0.1)
        XCTAssertEqual(after.inputTP - before.inputTP, after.inputI - before.inputI, accuracy: 0.05)
    }
}
