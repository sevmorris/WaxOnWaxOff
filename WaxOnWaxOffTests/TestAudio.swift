import XCTest
import AVFoundation

/// Audio for the analysis tests: buffers to feed a detector directly, and
/// 16-bit files for the analyzer to read.
enum TestAudio {
    /// One buffer per element of `chunks`, each a list of channels of equal
    /// length.
    static func buffers(_ chunks: [[[Float]]], sampleRate: Double) throws -> [AVAudioPCMBuffer] {
        let channels = chunks.first?.count ?? 1
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: AVAudioChannelCount(channels)))
        return try chunks.map { chunk in
            let frames = chunk[0].count
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            let data = try XCTUnwrap(buffer.floatChannelData)
            for (ch, samples) in chunk.enumerated() {
                for (i, sample) in samples.enumerated() { data[ch][i] = sample }
            }
            return buffer
        }
    }

    /// Splits whole channels into chunks of `size` frames, the last shorter.
    static func chunked(_ channels: [[Float]], size: Int) -> [[[Float]]] {
        let frames = channels[0].count
        return stride(from: 0, to: frames, by: size).map { start in
            channels.map { Array($0[start..<min(frames, start + size)]) }
        }
    }

    /// A mono 16-bit WAV of `signal`, a function of time in seconds.
    static func write16BitWAV(at url: URL, seconds: Double, sampleRate: Double = 48_000, signal: (Double) -> Float) throws {
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        let data = try XCTUnwrap(buffer.floatChannelData)
        for i in 0..<Int(frames) {
            // Clamped here, as a converter does: what is past full scale is
            // held at it.
            data[0][i] = min(1, max(-1, signal(Double(i) / sampleRate)))
        }
        try file.write(from: buffer)
    }
}
