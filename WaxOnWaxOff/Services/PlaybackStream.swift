import Accelerate
import AVFoundation
import Foundation

/// Plays one file through one `AVAudioPlayerNode`, read from disk half a
/// second at a time a few chunks ahead, so an hour-long recording never sits
/// in memory.
///
/// It always plays stereo at the file's own sample rate, and shapes the
/// channels itself rather than leaving that to the mixer, so what is heard is
/// known exactly and loudness matching can rely on it:
/// - a stereo file plays as it is;
/// - a mono file, or the one channel of a source asked for (`PlaybackItem
///   .channel`), plays in both speakers at full level — dual mono;
/// - a file with more than two channels plays as the average of them all in
///   both speakers, which is enough to listen to and is never matched.
///
/// Every file access and every scheduling decision happens on a private serial
/// queue. A generation number, bumped on each `prepare` and `stop`, makes the
/// completion handlers of buffers scheduled before it do nothing.
nonisolated final class PlaybackStream: @unchecked Sendable {
    let node = AVAudioPlayerNode()
    /// What `node` plays: Float32, deinterleaved, two channels.
    let format: AVAudioFormat
    let duration: TimeInterval

    /// Called on the stream's queue when the last of the file has been
    /// rendered, unless a `prepare` or `stop` came after it.
    var onFinished: (@Sendable () -> Void)? {
        get { queue.sync { finishedHandler } }
        set { queue.sync { finishedHandler = newValue } }
    }

    private enum Shape {
        case stereo
        case dualMono(channel: Int)
        case average
    }

    private let file: AVAudioFile
    private let shape: Shape
    private let sampleRate: Double
    private let chunkFrames: AVAudioFrameCount
    private let readBuffer: AVAudioPCMBuffer
    private let queue = DispatchQueue(label: "io.github.sevmorris.WaxOnWaxOff.playback", qos: .userInitiated)
    /// Chunks scheduled ahead of the one playing. Three half-second chunks
    /// leave a second or more for each refill to land.
    private static let chunksAhead = 3

    // Queue-confined state.
    private var generation = 0
    private var scheduledLast = false
    private var finishedHandler: (@Sendable () -> Void)?

    init(item: PlaybackItem) throws {
        file = try AVAudioFile(forReading: item.url)
        let processing = file.processingFormat
        sampleRate = processing.sampleRate
        let channels = Int(processing.channelCount)
        guard sampleRate > 0, channels > 0, file.length > 0 else {
            throw ProcessingError.analysisError("Nothing to play in \(item.url.lastPathComponent)")
        }
        duration = Double(file.length) / sampleRate

        if channels == 1 {
            shape = .dualMono(channel: 0)
        } else if let channel = item.channel, channel < channels {
            shape = .dualMono(channel: channel)
        } else if channels == 2 {
            shape = .stereo
        } else {
            shape = .average
        }

        guard let stereo = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw ProcessingError.analysisError("Could not make a playback format at \(sampleRate) Hz")
        }
        format = stereo
        chunkFrames = AVAudioFrameCount(max(4096, (sampleRate / 2).rounded()))
        guard let buffer = AVAudioPCMBuffer(pcmFormat: processing, frameCapacity: chunkFrames) else {
            throw ProcessingError.analysisError("Could not make a playback buffer")
        }
        readBuffer = buffer
    }

    /// Stops the node and queues the file from `seconds`. Returns false when
    /// there is nothing left to play from there.
    ///
    /// Synchronous, so that once it returns `node.play(at:)` starts on audio
    /// already queued — which is what keeps two streams started at the same
    /// time in step.
    @discardableResult
    func prepare(at seconds: TimeInterval) -> Bool {
        queue.sync {
            generation += 1
            node.stop()
            scheduledLast = false
            let frame = AVAudioFramePosition((max(0, seconds) * sampleRate).rounded())
            guard frame < file.length else { return false }
            file.framePosition = frame
            for _ in 0..<Self.chunksAhead {
                scheduleNext(generation: generation)
            }
            return true
        }
    }

    /// Stops the node and drops whatever is queued.
    func stop() {
        queue.sync {
            generation += 1
            node.stop()
        }
    }

    /// Seconds played since the node last started, or nil while it is not
    /// playing. Negative values (a start scheduled a moment ahead) read as 0.
    func playedSeconds() -> TimeInterval? {
        guard node.isPlaying,
              let nodeTime = node.lastRenderTime,
              let playerTime = node.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0
        else { return nil }
        return max(0, Double(playerTime.sampleTime) / playerTime.sampleRate)
    }

    // MARK: - Queue

    private func scheduleNext(generation scheduled: Int) {
        guard scheduled == generation, !scheduledLast, let buffer = readChunk() else { return }
        if file.framePosition >= file.length {
            scheduledLast = true
            // .dataRendered rather than .dataPlayedBack: the latter never
            // fires in an offline render, and the output's few milliseconds of
            // latency make no difference to stopping at the end of a file.
            node.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
                guard let self else { return }
                self.queue.async {
                    guard scheduled == self.generation else { return }
                    self.finishedHandler?()
                }
            }
        } else {
            node.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.scheduleNext(generation: scheduled) }
            }
        }
    }

    /// The next chunk of the file, shaped to stereo, or nil at its end or on a
    /// read error (which ends playback there rather than stopping the app).
    private func readChunk() -> AVAudioPCMBuffer? {
        guard file.framePosition < file.length else { return nil }
        do {
            try file.read(into: readBuffer, frameCount: chunkFrames)
        } catch {
            file.framePosition = file.length
            return nil
        }
        let frames = readBuffer.frameLength
        guard frames > 0,
              let source = readBuffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let target = out.floatChannelData
        else {
            file.framePosition = file.length
            return nil
        }
        out.frameLength = frames
        let n = Int(frames)

        switch shape {
        case .stereo:
            target[0].update(from: source[0], count: n)
            target[1].update(from: source[1], count: n)
        case .dualMono(let channel):
            target[0].update(from: source[channel], count: n)
            target[1].update(from: source[channel], count: n)
        case .average:
            let channels = Int(readBuffer.format.channelCount)
            let count = vDSP_Length(n)
            target[0].update(from: source[0], count: n)
            for ch in 1..<channels {
                vDSP_vadd(target[0], 1, source[ch], 1, target[0], 1, count)
            }
            var divisor = Float(channels)
            vDSP_vsdiv(target[0], 1, &divisor, target[0], 1, count)
            target[1].update(from: target[0], count: n)
        }
        return out
    }
}
