import AVFoundation
import Foundation
import Observation

/// Plays the file the detail pane shows, and, once it has been processed,
/// switches between its source and its output without a gap.
///
/// Both files play at once from the same moment, one of them silent, so
/// switching sides is a change of volume rather than a seek: the two stay in
/// step to the sample (WaxOn and WaxOff never trim, so source and output share
/// a timeline). With Match Loudness on, the louder of the two is turned down
/// to the quieter by their measured loudness, so the comparison is of the
/// processing and not of the level.
///
/// One controller serves the window, shared by both modes; `RootContentView`
/// owns it. Nothing here is saved except the Match Loudness choice.
@Observable
@MainActor
final class PlaybackController {
    private(set) var isPlaying = false
    private(set) var pair: PlaybackPair?
    /// Why a side could not be opened, by side.
    private(set) var failures: [PlaybackSide: String] = [:]
    /// Where playback stands while stopped, and where it last started while
    /// playing. `currentTime()` is the live position.
    private(set) var anchor: TimeInterval = 0
    /// Turns the louder side down to the quieter one's loudness.
    var matchLoudness: Bool {
        didSet {
            defaults.set(matchLoudness, forKey: Self.matchLoudnessKey)
            applyVolumes(ramp: true)
        }
    }

    /// The side heard, as the detail pane shows it.
    var audible: PlaybackSide { pair?.audible ?? .source }

    /// Why the side heard cannot play, if it cannot.
    var failure: String? { failures[audible] }

    /// Length of the side heard, from the stream once open, else the header.
    var duration: TimeInterval {
        if let stream = stream(audible) { return stream.duration }
        return pair?.item(audible)?.duration ?? 0
    }

    /// The gain each side plays at (dB), from `LoudnessMatch`.
    var gains: (source: Double, output: Double) {
        LoudnessMatch.gains(source: pair?.source.loudness, output: pair?.output?.loudness, enabled: matchLoudness)
    }

    /// Whether the loudness of both sides is known, so they can be matched.
    var canMatchLoudness: Bool {
        pair?.source.loudness != nil && pair?.output?.loudness != nil
    }

    static let matchLoudnessKey = "PlaybackMatchLoudness"

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var sourceStream: PlaybackStream?
    @ObservationIgnored private var outputStream: PlaybackStream?
    /// Sides whose stream played to its end in the current run.
    @ObservationIgnored private var finished: Set<PlaybackSide> = []
    /// Bumped on every start and stop, so a stream's end that arrives after
    /// either is ignored.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var rampTask: Task<Void, Never>?
    @ObservationIgnored private var lastPosition: TimeInterval = 0
    @ObservationIgnored private nonisolated(unsafe) var configurationObserver: (any NSObjectProtocol)?

    init(defaults: UserDefaults = .app) {
        self.defaults = defaults
        matchLoudness = defaults.object(forKey: Self.matchLoudnessKey) as? Bool ?? true
    }

    // See ContentViewModel: the implicit MainActor deinit aborts on macOS 15
    // when the last release happens outside a task.
    nonisolated deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    // MARK: - What plays

    /// Follows the detail pane. A new file stops playback and starts it again
    /// from the top; the same file with a different output, or a different
    /// source channel, carries on from where it was; the same audio with
    /// another side selected switches sides in place.
    func load(_ newPair: PlaybackPair?) {
        let old = pair
        let resumeAt = newPair?.fileID == old?.fileID ? currentTime() : 0
        pair = newPair
        if Self.playSameAudio(newPair, old) {
            guard isPlaying else { return }
            if finished.contains(audible) {
                stop(at: 0)
            } else if stream(audible) == nil {
                // Switched to a side that would not open: stop where we are,
                // and the bar says why.
                stop(at: resumeAt)
            } else {
                applyVolumes(ramp: true)
            }
            return
        }

        let wasPlaying = isPlaying
        stop(at: resumeAt)
        closeStreams()
        failures = [:]
        if wasPlaying, newPair != nil { play() }
    }

    /// Whether two pairs play the same files the same way, so that moving
    /// from one to the other needs no file reopened.
    nonisolated static func playSameAudio(_ a: PlaybackPair?, _ b: PlaybackPair?) -> Bool {
        guard let a, let b, a.source.playsSameAudio(as: b.source) else { return false }
        switch (a.output, b.output) {
        case (nil, nil): return true
        case let (x?, y?): return x.playsSameAudio(as: y)
        default: return false
        }
    }

    // MARK: - Transport

    /// The live position of the side heard, in seconds.
    func currentTime() -> TimeInterval {
        // Both streams started together, so either one tells the time.
        let reference = stream(audible) ?? sourceStream ?? outputStream
        guard isPlaying, let played = reference?.playedSeconds() else { return anchor }
        lastPosition = min(anchor + played, duration)
        return lastPosition
    }

    func togglePlay() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard !isPlaying, pair != nil else { return }
        openStreams()
        guard stream(audible) != nil else { return }
        // At the end, play from the top again.
        if anchor >= duration - 0.05 { anchor = 0 }
        start(at: anchor)
    }

    func pause() {
        guard isPlaying else { return }
        stop(at: currentTime())
    }

    /// Moves to `seconds`, playing on from there if playing.
    func seek(to seconds: TimeInterval) {
        let target = min(max(0, seconds), duration)
        if isPlaying {
            start(at: target)
        } else {
            anchor = target
        }
    }

    /// Moves to a fraction of the way through, as a click on the waveform does.
    func seek(toFraction fraction: Double) {
        seek(to: min(max(0, fraction), 1) * duration)
    }

    func skip(by seconds: TimeInterval) {
        seek(to: currentTime() + seconds)
    }

    /// Moves to `seconds` and plays from there.
    func play(from seconds: TimeInterval) {
        seek(to: seconds)
        if !isPlaying { play() }
    }

    // MARK: - Engine

    private func stream(_ side: PlaybackSide) -> PlaybackStream? {
        side == .source ? sourceStream : outputStream
    }

    /// Opens whichever side's file is not open yet. A side that will not open
    /// (a source moved to the Trash, say) is recorded in `failures`, and the
    /// other side still plays.
    private func openStreams() {
        guard let pair else { return }
        let engine = ensureEngine()
        for side in [PlaybackSide.source, .output] where stream(side) == nil && failures[side] == nil {
            guard let item = pair.item(side) else { continue }
            do {
                let opened = try PlaybackStream(item: item)
                engine.attach(opened.node)
                engine.connect(opened.node, to: engine.mainMixerNode, format: opened.format)
                if side == .source { sourceStream = opened } else { outputStream = opened }
            } catch {
                failures[side] = PlaybackError.cannotOpen(side: side, url: item.url).localizedDescription
            }
        }
    }

    private func ensureEngine() -> AVAudioEngine {
        if let engine { return engine }
        let engine = AVAudioEngine()
        // Touching the main mixer connects it to the output.
        _ = engine.mainMixerNode
        self.engine = engine
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.engineConfigurationChanged() }
        }
        return engine
    }

    /// The output device changed (headphones in or out, a new default), and
    /// the engine stopped itself. Rebuild it on the next play.
    private func engineConfigurationChanged() {
        let position = isPlaying ? lastPosition : anchor
        stop(at: position)
        closeStreams()
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        engine = nil
    }

    /// Queues every open stream from `seconds` and starts them together.
    private func start(at seconds: TimeInterval) {
        guard let engine else { return }
        run += 1
        finished = []
        let thisRun = run
        let streams = [(PlaybackSide.source, sourceStream), (.output, outputStream)]
            .compactMap { side, stream in stream.map { (side, $0) } }
        var queued: [(PlaybackSide, PlaybackStream)] = []
        for (side, stream) in streams {
            stream.onFinished = { [weak self] in
                Task { @MainActor [weak self] in self?.streamFinished(side, run: thisRun) }
            }
            if stream.prepare(at: seconds) {
                queued.append((side, stream))
            } else {
                finished.insert(side)
            }
        }
        guard queued.contains(where: { $0.0 == audible }) else {
            stop(at: 0)
            return
        }
        do {
            if !engine.isRunning { try engine.start() }
        } catch {
            failures[audible] = "Can't start playback: \(error.localizedDescription)"
            stop(at: seconds)
            return
        }
        anchor = seconds
        lastPosition = seconds
        isPlaying = true
        applyVolumes(ramp: false)
        // A moment ahead, so every node starts on the same render cycle.
        let when = AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.05))
        for (_, stream) in queued { stream.node.play(at: when) }
    }

    /// Stops both streams and leaves playback at `seconds`.
    private func stop(at seconds: TimeInterval) {
        run += 1
        rampTask?.cancel()
        sourceStream?.stop()
        outputStream?.stop()
        engine?.stop()
        isPlaying = false
        anchor = seconds
    }

    private func closeStreams() {
        for stream in [sourceStream, outputStream].compactMap({ $0 }) {
            stream.onFinished = nil
            engine?.detach(stream.node)
        }
        sourceStream = nil
        outputStream = nil
        finished = []
    }

    private func streamFinished(_ side: PlaybackSide, run finishedRun: Int) {
        guard finishedRun == run, isPlaying else { return }
        finished.insert(side)
        if side == audible { stop(at: 0) }
    }

    /// The side heard at its gain, the other silent. A switch while playing
    /// ramps over 30 ms, so it does not click.
    private func applyVolumes(ramp: Bool) {
        rampTask?.cancel()
        let gains = gains
        let targets: [(PlaybackStream?, Float)] = [
            (sourceStream, audible == .source ? LoudnessMatch.amplitude(dB: gains.source) : 0),
            (outputStream, audible == .output ? LoudnessMatch.amplitude(dB: gains.output) : 0),
        ]
        guard ramp, isPlaying else {
            for (stream, target) in targets { stream?.node.volume = target }
            return
        }
        let starts = targets.map { $0.0?.node.volume ?? 0 }
        rampTask = Task { @MainActor in
            let steps = 6
            for step in 1...steps {
                let t = Float(step) / Float(steps)
                for (index, (stream, target)) in targets.enumerated() {
                    stream?.node.volume = starts[index] + (target - starts[index]) * t
                }
                if step < steps {
                    try? await Task.sleep(for: .milliseconds(5))
                    if Task.isCancelled { return }
                }
            }
        }
    }
}

enum PlaybackError: LocalizedError {
    case cannotOpen(side: PlaybackSide, url: URL)

    var errorDescription: String? {
        switch self {
        case .cannotOpen(let side, let url):
            let what = side == .source ? "the source" : "the output"
            return FileManager.default.fileExists(atPath: url.path)
                ? "Can't play \(what), \(url.lastPathComponent)."
                : "Can't play \(what): \(url.lastPathComponent) is no longer where it was."
        }
    }
}
