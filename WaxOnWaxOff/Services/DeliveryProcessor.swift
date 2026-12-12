import Foundation
import OSLog

nonisolated private let deliveryProcessorLogger = Logger(subsystem: "io.github.sevmorris.WaxOnWaxOff", category: "DeliveryProcessor")

// MARK: - Batch types

struct DeliveryJobInput: Sendable {
    let id: UUID
    let url: URL
    /// Per-episode ID3 metadata. Empty for a file the user never tagged, which
    /// reproduces the delivery WaxOff produced before this feature existed.
    let metadata: EpisodeMetadata

    init(id: UUID, url: URL, metadata: EpisodeMetadata = EpisodeMetadata()) {
        self.id = id
        self.url = url
        self.metadata = metadata
    }
}

nonisolated struct DeliveryJobResult: Sendable {
    let id: UUID
    let outputURLs: [URL]
    /// Non-nil when the WAV rendered but MP3 encoding failed in `.both` mode.
    /// Callers should show the WAV as delivered and surface this message in the log.
    let mp3FailureMessage: String?
    /// Set when the source may be damaged. The outputs are delivered all the same.
    let sourceIssue: SourceIssue?

    init(id: UUID, outputURLs: [URL], mp3FailureMessage: String? = nil, sourceIssue: SourceIssue? = nil) {
        self.id = id
        self.outputURLs = outputURLs
        self.mp3FailureMessage = mp3FailureMessage
        self.sourceIssue = sourceIssue
    }
}

struct DeliveryJobFailure: Sendable, Error {
    let id: UUID
    let message: String
}

struct DeliveryBatchRunResult: Sendable {
    let successes: [DeliveryJobResult]
    let failures: [DeliveryJobFailure]
}


// MARK: - DeliveryProcessor

/// A deferred, advisory verification of one delivered output. Yielded to the
/// verification pool when its file completes and drained concurrently with
/// the rest of the batch — in the pool's own slots, never a delivery slot.
/// Never throws — verification is logging only.
typealias DeferredVerification = @Sendable () async -> Void

actor DeliveryProcessor {

    /// The stem WaxOff will give the delivered file, and therefore the ID3
    /// title it falls back to when the user sets no episode title. Shared with
    /// the metadata sheet so its placeholder cannot drift from what delivery
    /// actually writes — the two disagreed until this was factored out: the
    /// sheet showed the source stem, delivery wrote the stem plus the loudness
    /// suffix.
    ///
    /// This is the expected name, not a guarantee: `OutputAllocator` appends a
    /// short tag if two inputs in one batch compute the same name.
    nonisolated static func deliveredStem(forSource input: URL, targetLUFS: Double) -> String {
        "\(input.deletingPathExtension().lastPathComponent)-lev\(formatNumber(targetLUFS))LUFS"
    }

    /// The allocator a batch delivers through. A factory rather than an inline
    /// closure in `run` so the naming the placeholder relies on is reachable
    /// from a test: `DeliveredStemTests` drives this exact allocator and
    /// compares what it hands back with `deliveredStem`, so a change to one and
    /// not the other fails rather than shipping a placeholder that lies.
    nonisolated static func outputAllocator(targetLUFS: Double) -> OutputAllocator {
        OutputAllocator { input in
            "\(deliveredStem(forSource: input, targetLUFS: targetLUFS)).wav"
        }
    }

    func run(
        inputs: [DeliveryJobInput],
        settings: WaxOffSettings,
        onFileStarted: (@Sendable (UUID) -> Void)? = nil,
        onFileCompleted: (@Sendable (DeliveryJobResult) -> Void)? = nil,
        onFileFailed: (@Sendable (DeliveryJobFailure) -> Void)? = nil,
        onPhase: (@Sendable (UUID, String) -> Void)? = nil,
        /// Fires once, when every input has reached a terminal outcome and the
        /// delivery child is finished — while the verification pool is still
        /// draining. This is the delivering-to-verifying boundary, and it is
        /// not derivable from `onVerificationProgress`: verifications drain
        /// concurrently with delivery, so that callback fires during delivery
        /// on any multi-file batch.
        onDeliveryComplete: (@Sendable () -> Void)? = nil,
        onVerificationProgress: (@Sendable (Int) -> Void)? = nil,
        onLog: (@Sendable (String, LogLevel) -> Void)? = nil
    ) async throws -> DeliveryBatchRunResult {
        guard !inputs.isEmpty else {
            return DeliveryBatchRunResult(successes: [], failures: [])
        }

        let tools = try await FFmpegManager.shared.ensureTools()
        let allocator = Self.outputAllocator(targetLUFS: settings.targetLUFS)

        // Verifications flow from delivery jobs into an independent bounded
        // pool that drains them concurrently with delivery. The pool is sized
        // by verificationConcurrency and never shares a slot with delivery in
        // either direction: delivery fills its own runBoundedConcurrent limit,
        // and the drain runs in a sibling child task with its own bound. A
        // file's row completes at file-written; its verification lines trail,
        // possibly interleaved with other files' delivery; run() does not
        // return until both children finish, so the batch is only reported
        // complete once every verification line is in.
        let (verificationStream, verificationSink) = AsyncStream<DeferredVerification>.makeStream()

        enum Child: Sendable {
            case outcomes([Result<DeliveryJobResult, DeliveryJobFailure>])
            case drained
        }

        var outcomes: [Result<DeliveryJobResult, DeliveryJobFailure>] = []
        try await withThrowingTaskGroup(of: Child.self) { group in
            group.addTask {
                // Ensure the drain's stream always terminates, including when
                // delivery throws (cancellation) — otherwise the sibling child
                // would wait on the stream forever.
                defer { verificationSink.finish() }
                let outcomes = try await runBoundedConcurrent(
                    inputs: inputs,
                    limit: ProcessingConfig.deliveryConcurrency
                ) { input -> Result<DeliveryJobResult, DeliveryJobFailure> in
                    do {
                        try Task.checkCancellation()
                        onFileStarted?(input.id)
                        let (outputs, mp3Fail, sourceIssue, verifications) = try await self.process(
                            url: input.url,
                            metadata: input.metadata,
                            settings: settings,
                            tools: tools,
                            allocator: allocator,
                            onPhase: { phase in onPhase?(input.id, phase) },
                            onLog: onLog
                        )
                        let result = DeliveryJobResult(id: input.id, outputURLs: outputs, mp3FailureMessage: mp3Fail, sourceIssue: sourceIssue)
                        // Completion fires at file-written; this file's
                        // verifications enter the pool strictly afterwards.
                        onFileCompleted?(result)
                        for verification in verifications {
                            verificationSink.yield(verification)
                        }
                        return .success(result)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                        onLog?("✗ \(input.url.lastPathComponent): \(message)", .info)
                        let failure = DeliveryJobFailure(id: input.id, message: message)
                        onFileFailed?(failure)
                        return .failure(failure)
                    }
                }
                // Every input has a terminal outcome; only the verification
                // pool is still working. Fired before the sink is finished so
                // the boundary is reported while the tail genuinely remains.
                onDeliveryComplete?()
                return .outcomes(outcomes)
            }
            group.addTask {
                try await Self.drainVerifications(
                    verificationStream,
                    poolSize: ProcessingConfig.verificationConcurrency,
                    onProgress: onVerificationProgress
                )
                return .drained
            }

            for try await child in group {
                if case .outcomes(let o) = child { outcomes = o }
            }
        }

        // Preserve cancel semantics: a cancellation that lands after the last
        // delivery and drain complete must still surface as CancellationError,
        // not as a normal batch result.
        try Task.checkCancellation()

        var successes: [DeliveryJobResult] = []
        var failures: [DeliveryJobFailure] = []
        for outcome in outcomes {
            switch outcome {
            case .success(let r): successes.append(r)
            case .failure(let f): failures.append(f)
            }
        }
        return DeliveryBatchRunResult(successes: successes, failures: failures)
    }

    /// Runs verifications from `stream` with at most `poolSize` in flight.
    /// Verifications never throw; the only throw path is cancellation, which
    /// stops un-started work at the checkCancellation gate while FFmpegRunner
    /// SIGTERMs any pass already in flight.
    ///
    /// `onProgress` reports the running count of completed passes — a count with
    /// no denominator, deliberately. The batch's intended pass count is knowable
    /// up front (`inputs.count` × 1 for .wav/.mp3, × 2 for .both), but the actual
    /// count is not: an MP3 encode failure in .both mode queues the WAV pass and
    /// not the MP3 one (see the partial-success return above), a file that throws
    /// before either append queues none, and cancellation leaves un-started passes
    /// unqueued. A denominator computed at entry would strand short of its total
    /// on exactly those paths — reading as hung at the moment something has gone
    /// wrong — so the readout counts up and stops.
    ///
    /// The counter is incremented only where completions are harvested, in the
    /// group closure's sequential body, so it needs no lock. `waitForAll()` is
    /// replaced by an explicit `next()` loop for the same reason: it is the only
    /// way to observe each completion individually.
    private static func drainVerifications(
        _ stream: AsyncStream<DeferredVerification>,
        poolSize: Int,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var active = 0
            var completed = 0
            for await verification in stream {
                if active >= poolSize {
                    try await group.next()
                    active -= 1
                    completed += 1
                    onProgress?(completed)
                }
                group.addTask {
                    try Task.checkCancellation()
                    await verification()
                }
                active += 1
            }
            while try await group.next() != nil {
                completed += 1
                onProgress?(completed)
            }
        }
    }

    private func process(
        url: URL,
        metadata: EpisodeMetadata,
        settings: WaxOffSettings,
        tools: FFmpegManager.Paths,
        allocator: OutputAllocator,
        onPhase: (@Sendable (String) -> Void)? = nil,
        onLog: (@Sendable (String, LogLevel) -> Void)? = nil
    ) async throws -> ([URL], String?, SourceIssue?, [DeferredVerification]) {
        let ffmpeg = tools.ffmpeg
        var verifications: [DeferredVerification] = []
        // Probe source duration for proportional ffmpeg timeouts (FFmpegRunner.effectiveTimeoutSeconds).
        let fileDuration = await probeFileDuration(ffprobe: tools.ffprobe, url: url)
        let channelCount = await probeChannelCount(ffprobe: tools.ffprobe, url: url)
        // WaxOff takes voice recordings, which are mono or stereo. A source with
        // more channels fails here, on its own, before anything is written for it.
        if let channelCount, channelCount > 2 {
            throw DeliveryError.tooManyChannels(channelCount)
        }
        let isMono = channelCount == 1
        // True single-channel delivery only when the source is itself mono and the user
        // opted in. For mono delivery there is no dual-mono pair to create the +3 LU
        // measurement quirk, so the upmix workaround is skipped entirely (in both passes)
        // rather than applied and undone. A stereo source ignores the setting outright.
        let deliverMono = isMono && settings.monoDelivery
        let upmixToStereo = isMono && !deliverMono
        let outputChannelCount = deliverMono ? 1 : 2
        if deliverMono { onLog?("  mono delivery: single channel (dual-mono upmix skipped)", .verbose) }

        let outputDir = OutputDirectory.waxOffOutputDirectory(for: url, settings: settings) { message in
            onLog?("⚠ \(message)", .info)
        }

        let allocatedURL = allocator.allocate(for: url, in: outputDir)
        let outputStem = allocatedURL.deletingPathExtension().lastPathComponent
        let lufs = Self.formatNumber(settings.targetLUFS)
        let tp = String(format: "%.1f", settings.truePeak)
        let lra = Self.formatNumber(settings.lra)

        onLog?("▶ \(url.lastPathComponent)", .info)
        onLog?("  target: \(lufs) LUFS  |  TP \(tp) dBTP  |  LRA \(lra) LU", .verbose)
        onLog?("  phase rotation: 200 Hz allpass (always applied)", .verbose)
        // Phase 1: Analyze loudness
        onPhase?("Analyzing loudness…")
        try Task.checkCancellation()
        onLog?("  loudnorm: analyzing…", .verbose)
        let measurements = try await analyzeAudio(ffmpeg: ffmpeg, input: url, settings: settings, upmixToStereo: upmixToStereo, fileDuration: fileDuration)
        if let m = measurements {
            onLog?("  \(m.formattedSummary)", .info)
            onLog?(String(format: "  offset: %.2f dB  |  thresh %.1f LUFS", m.targetOffset, m.inputThresh), .verbose)
            // The gain the target implies. Not `targetOffset` — that is loudnorm's
            // residual correction (forwarded as `offset=`, and printed on the line
            // above), which stays near zero however far the source sits from the
            // target. Using it here reported "Δ -0.0 dB applied" beside a 7 dB move
            // and left the large-gain guard below unable to fire at all. WaxOn
            // computes the same figure the same way in AudioProcessor.
            let gainDB = settings.targetLUFS - m.inputI
            if abs(gainDB) > 12.0 {
                onLog?(String(format: "⚠ Large gain change (%+.1f dB) — verify the source level and output before delivery.",
                              gainDB), .info)
            }
            onLog?(String(format: "  Δ %+.1f dB applied  |  %.1f LUFS → %.0f LUFS",
                          gainDB, m.inputI, settings.targetLUFS), .info)
            // Detection only — changes nothing about the pass-2 filter built
            // below. loudnorm treats linear=true as a request it may refuse; the
            // pass-1 measurements are enough to predict the refusal, so say so
            // rather than delivering a quietly range-compressed file with no
            // explanation.
            if let warning = m.dynamicFallbackWarning(
                targetLUFS: settings.targetLUFS,
                truePeakDB: settings.truePeak,
                lra: settings.lra
            ) {
                onLog?(warning, .info)
            }
        } else {
            onLog?("⚠ Input is silent or near-silent — loudness normalization skipped.", .info)
        }

        // Phase 2: Render WAV
        onPhase?("Normalizing…")
        try Task.checkCancellation()
        onLog?("  loudnorm: normalizing…", .verbose)
        onLog?("  limiter: 2× oversample (\(settings.sampleRate * 2) Hz)  |  ceiling \(tp) dBTP  |  attack 5 ms  |  release 50 ms", .verbose)
        let wavTempURL = FileManager.waxonTempDirectory.appendingPathComponent("\(outputStem).\(UUID().uuidString.prefix(8)).wav")
        let wavFinalURL = outputDir.appendingPathComponent("\(outputStem).wav")

        // Ensure wavTempURL is cleaned up on all exit paths — a render that fails
        // or is cancelled part-way (ffmpeg leaves what it had written), MP3-only
        // mode (where it is the source for encodeMP3), and WAV+Both mode (where it
        // was already moved to wavFinalURL so removeItem is a benign no-op).
        // Registered before the render, not after it: a partial file left by a
        // throwing render would otherwise stay in temp until the app quit.
        defer { try? FileManager.default.removeItem(at: wavTempURL) }

        let (normalizationType, readLog) = try await renderWAV(
            ffmpeg: ffmpeg,
            input: url,
            output: wavTempURL,
            settings: settings,
            upmixToStereo: upmixToStereo,
            outputChannelCount: outputChannelCount,
            measurements: measurements,
            fileDuration: fileDuration
        )

        // The length from here on. `fileDuration` is what the source claims,
        // which for raw AAC or an MP3 with no Xing header is a guess from the
        // bitrate: chapters bounded by it were dropped from audio that had them.
        let renderedDuration = try await FFmpegRunner.renderedDuration(ffprobe: tools.ffprobe, url: wavTempURL)
        let sourceIssue = SourceIssue.assess(
            readLog: readLog,
            sourceDuration: await FFmpegRunner.audioStreamDuration(ffprobe: tools.ffprobe, url: url),
            outputDuration: renderedDuration,
            endsEarly: SourceEnd.isCutShort(url)
        )
        if let sourceIssue {
            onLog?(sourceIssue.logMessage(filename: url.lastPathComponent), .info)
        }

        // What pass 2 actually did. The warning above predicts this from the
        // pass-1 measurements; this is loudnorm reporting it after the fact.
        if let normalizationType {
            onLog?("  loudnorm: applied \(normalizationType) normalization", .verbose)

            // Cross-check the prediction against the ground truth. Log only —
            // never assert, and never fail on a mismatch.
            //
            // Agreement is expected for sources of 3 seconds or more. Below
            // that, af_loudnorm.c:446-461 forces linear mode from the
            // short-first-frame path, bypassing the init() predicate that
            // predictsLinearMode models — so a sub-3s file disagreeing is
            // correct behaviour on both sides, not a defect to be fixed.
            if let m = measurements {
                let predictedLinear = m.predictsLinearMode(
                    targetLUFS: settings.targetLUFS,
                    truePeakDB: settings.truePeak,
                    lra: settings.lra
                ) == nil
                let actualLinear = normalizationType == "linear"
                if predictedLinear != actualLinear {
                    onLog?("  loudnorm: predicted \(predictedLinear ? "linear" : "dynamic"), applied \(normalizationType)", .verbose)
                }
            }
        }

        guard FileManager.default.fileExists(atPath: wavTempURL.path) else {
            throw DeliveryError.outputNotCreated
        }

        var outputURLs: [URL] = []

        if settings.outputMode == .wav || settings.outputMode == .both {
            try FileManager.moveAtomically(at: wavTempURL, to: wavFinalURL)
            // wavTempURL is now gone (moved or deleted after cross-volume copy); defer is a no-op
            outputURLs.append(wavFinalURL)
            onLog?("✓ \(wavFinalURL.lastPathComponent)", .info)
            onLog?("  → \(wavFinalURL.path)", .verbose)
            verifications.append { [ffmpeg] in
                await self.verifyDeliveredWAV(ffmpeg: ffmpeg, output: wavFinalURL, fileDuration: renderedDuration, onLog: onLog)
            }
        }

        // Phase 3: Encode MP3 (if needed)
        if settings.outputMode == .mp3 || settings.outputMode == .both {
            onPhase?("Encoding MP3…")
            try Task.checkCancellation()
            let mp3TPCeiling = settings.truePeak - 1.0
            onLog?("  mp3: \(settings.mp3Bitrate)k  |  limiter: 2× oversample  |  ceiling \(String(format: "%.1f", mp3TPCeiling)) dBTP", .verbose)

            let sourceForMP3 = settings.outputMode == .both ? wavFinalURL : wavTempURL
            let mp3TempURL = FileManager.waxonTempDirectory.appendingPathComponent("\(outputStem).\(UUID().uuidString.prefix(8)).mp3")
            let mp3FinalURL = outputDir.appendingPathComponent("\(outputStem).mp3")

            defer {
                // wavTempURL is covered by the outer defer above.
                try? FileManager.default.removeItem(at: mp3TempURL)
            }

            do {
                try await encodeMP3(
                    ffmpeg: ffmpeg,
                    input: sourceForMP3,
                    output: mp3TempURL,
                    title: outputStem,
                    metadata: metadata,
                    settings: settings,
                    outputChannelCount: outputChannelCount,
                    fileDuration: renderedDuration,
                    onLog: onLog
                )

                guard FileManager.default.fileExists(atPath: mp3TempURL.path) else {
                    throw DeliveryError.encodingFailed("MP3 file was not created")
                }

                try FileManager.moveAtomically(at: mp3TempURL, to: mp3FinalURL)
                outputURLs.append(mp3FinalURL)
                onLog?("✓ \(mp3FinalURL.lastPathComponent)", .info)
                onLog?("  → \(mp3FinalURL.path)", .verbose)
                // MP3 verification intentionally stays on loudnorm's measurement
                // pass (unlike the WAV path above): its internal 192 kHz resample
                // resolves inter-sample peaks of lossy-decoded audio that
                // ebur128's fixed 4× interpolator underreads — measured 0.156 dB
                // low on a real music episode's MP3 versus an 8×/16× oversampled
                // reference that matched loudnorm within 0.003 dB. See commit
                // ef58d71 and dev/perf-2026-07/meter-agreement.md for the
                // full evidence table. Do not "unify" the two verification paths.
                verifications.append { [ffmpeg] in
                    await self.verifyDelivered(ffmpeg: ffmpeg, output: mp3FinalURL, settings: settings, fileDuration: renderedDuration, onLog: onLog)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if settings.outputMode == .both {
                    // WAV is already at wavFinalURL — partial success. The WAV's
                    // deferred verification still runs; no MP3 verification was
                    // queued since the encode never produced a file.
                    let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    onLog?("⚠ MP3 encoding failed: \(msg)", .info)
                    return (outputURLs, msg, sourceIssue, verifications)
                }
                throw error  // mp3-only mode: total failure
            }
        }

        return (outputURLs, nil, sourceIssue, verifications)
    }

    // MARK: - Private

    /// Whole numbers render without a decimal ("9"), fractions render with one ("9.5").
    /// Used for both display strings and FFmpeg filter parameters — `loudnorm`
    /// accepts either form.
    /// Uses no instance state, and `deliveredStem` — which the metadata sheet
    /// calls from the main actor — needs it, so it is `nonisolated static`.
    private nonisolated static func formatNumber(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))" : String(format: "%.1f", value)
    }

    /// Probe the source file duration for proportional ffmpeg timeouts.
    /// Returns nil on any ffprobe error or implausible value; callers fall back to the 900 s constant.
    private func probeFileDuration(ffprobe: String, url: URL) async -> TimeInterval? {
        guard let output = try? await FFmpegRunner.captureStdout(exe: ffprobe, args: [
            "-v", "error",
            "-show_entries", "format=duration",
            "-of", "default=noprint_wrappers=1:nokey=1",
            url.path
        ]) else { return nil }
        let str = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let d = Double(str) else { return nil }
        // Guard against non-finite, negative, or absurd values from corrupt container
        // headers. 30 days is a generous ceiling for any real podcast or long-form file.
        let maxDuration: Double = 30 * 24 * 3600
        guard d.isFinite, d >= 0, d <= maxDuration else {
            deliveryProcessorLogger.warning("Implausible audio duration '\(str, privacy: .public)' from \(url.lastPathComponent, privacy: .public) — ignoring, will use default timeout")
            return nil
        }
        return d
    }

    /// Probe the channel count of stream a:0. Returns nil on ffprobe error or an
    /// implausible value; callers treat nil as "channel count unknown" (stereo assumed).
    private func probeChannelCount(ffprobe: String, url: URL) async -> Int? {
        guard let output = try? await FFmpegRunner.captureStdout(exe: ffprobe, args: [
            "-v", "error",
            "-select_streams", "a:0",
            "-show_entries", "stream=channels",
            "-of", "default=nw=1:nk=1",
            url.path
        ]) else { return nil }
        let str = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let n = Int(str), n >= 1, n <= 32 else { return nil }
        return n
    }

    /// What both passes do to the source before loudnorm. One definition, since
    /// pass 1's measurements only fit pass 2 when the two are the same.
    private nonisolated static func sourceFilters(upmixToStereo: Bool) -> String {
        let upmix = upmixToStereo ? "pan=stereo|c0=c0|c1=c0," : ""
        return "\(FFmpegFilters.floatInput),\(upmix)\(FFmpegFilters.phaseRotation)"
    }

    /// Returns nil if the analysis ran but the input was silent / near-silent
    /// (loudnorm reports -inf / inf measurements that pass 2 cannot consume).
    /// Throws only on actual ffmpeg or JSON parsing failures.
    ///
    /// Sample-rate assumption: pass-1 (this analysis) and pass-2 (renderWAV) both operate
    /// on the source file at its native sample rate — neither resamples before loudnorm.
    /// They match coincidentally (not by explicit coordination). Any future change to
    /// renderWAV that inserts a pre-loudnorm resample MUST add the same resample here to
    /// keep the measured_I / offset values valid for the new rate.
    private func analyzeAudio(
        ffmpeg: String,
        input: URL,
        settings: WaxOffSettings,
        upmixToStereo: Bool,
        fileDuration: TimeInterval?
    ) async throws -> LoudnormMeasurements? {
        let lufs = Self.formatNumber(settings.targetLUFS)
        let tp   = String(format: "%.1f", settings.truePeak)
        let lra  = Self.formatNumber(settings.lra)
        // A mono source delivered as stereo is upmixed to dual-mono first so loudnorm
        // measures the stereo signal — matching what renderWAV will produce. (Skipped
        // for true mono delivery, where both passes operate on the native single channel.)
        // Phase rotation runs next so loudnorm's TP measurement reflects the post-rotation
        // waveform; without that the pass-2 gain correction overshoots target.
        let filterChain = "\(Self.sourceFilters(upmixToStereo: upmixToStereo)),loudnorm=I=\(lufs):TP=\(tp):LRA=\(lra):print_format=json"

        let args = [
            "-hide_banner", "-nostats", "-y",
            "-i", input.path, "-map", "0:a:0",
            "-af", filterChain,
            "-f", "null", "-"
        ]

        let stderr = try await FFmpegRunner.capture(exe: ffmpeg, args: args, fileDuration: fileDuration)

        guard let dict = FFmpegRunner.parseLoudnormJSON(from: stderr),
              let measurements = LoudnormMeasurements(json: dict.mapValues { $0 as Any }) else {
            // Include a stderr excerpt so future FFmpeg log-format changes are debuggable.
            let excerpt = String(stderr.prefix(500))
            throw DeliveryError.processingFailed(
                excerpt.isEmpty
                    ? "Could not parse loudnorm analysis output — ffmpeg produced no stderr."
                    : "Could not parse loudnorm analysis output. FFmpeg stderr: \(excerpt)"
            )
        }
        return measurements.isFinite ? measurements : nil
    }

    /// Post-render verification for the WAV output: re-measure the delivered
    /// file with `ebur128=peak=true` and log its integrated loudness and true
    /// peak. Purely advisory — never throws; a measurement hiccup only
    /// downgrades to a verbose note. Values are read at full precision from
    /// the filter's frame metadata (the stderr Summary block only prints one
    /// decimal). ebur128 is used here because loudnorm's measurement mode
    /// costs ~5× as much (internal 192 kHz resample) for an advisory readout;
    /// on linear PCM the two meters agree within 0.01 dB. The MP3 path keeps
    /// loudnorm — see the comment at its call site.
    private func verifyDeliveredWAV(
        ffmpeg: String,
        output: URL,
        fileDuration: TimeInterval?,
        onLog: (@Sendable (String, LogLevel) -> Void)?
    ) async {
        guard let m = await measureWAVOutput(ffmpeg: ffmpeg, output: output, fileDuration: fileDuration) else {
            onLog?("  could not verify \(output.lastPathComponent) — output loudness/true-peak not measured", .verbose)
            return
        }
        onLog?(String(format: "  delivered %@: %.1f LUFS · %.1f dBTP", output.lastPathComponent, m.integrated, m.truePeakDB), .info)
        onLog?(String(format: "  measured %@: I=%.2f LUFS  TP=%.2f dBTP  LRA=%.2f LU",
                      output.lastPathComponent, m.integrated, m.truePeakDB, m.lra), .verbose)
    }

    /// EBU R128 measurement of a delivered WAV via ebur128 with true-peak mode
    /// (4× oversampled per BS.1770), full-precision values from frame metadata
    /// printed to stdout. Returns nil if the pass or parse fails.
    private func measureWAVOutput(
        ffmpeg: String,
        output: URL,
        fileDuration: TimeInterval?
    ) async -> FFmpegRunner.Ebur128Reading? {
        let args = [
            "-hide_banner", "-nostats", "-y",
            "-i", output.path, "-map", "0:a:0",
            "-af", "ebur128=peak=true:metadata=1,ametadata=mode=print:file=-",
            "-f", "null", "-"
        ]
        guard let stdout = try? await FFmpegRunner.captureStdout(exe: ffmpeg, args: args, fileDuration: fileDuration),
              let m = FFmpegRunner.parseEbur128FrameMetadata(from: stdout)
        else { return nil }
        return m
    }

    /// Post-render verification for the MP3 output: re-measure with a loudnorm
    /// measurement pass and log integrated loudness and true peak. Purely
    /// advisory — the render already succeeded and the file is delivered, so
    /// this never throws and a measurement hiccup only downgrades to a verbose
    /// note. (Kept on loudnorm deliberately; see the call-site comment.)
    private func verifyDelivered(
        ffmpeg: String,
        output: URL,
        settings: WaxOffSettings,
        fileDuration: TimeInterval?,
        onLog: (@Sendable (String, LogLevel) -> Void)?
    ) async {
        guard let m = await measureOutput(ffmpeg: ffmpeg, output: output, settings: settings, fileDuration: fileDuration) else {
            onLog?("  could not verify \(output.lastPathComponent) — output loudness/true-peak not measured", .verbose)
            return
        }
        onLog?(String(format: "  delivered %@: %.1f LUFS · %.1f dBTP", output.lastPathComponent, m.inputI, m.inputTP), .info)
        onLog?(String(format: "  measured %@: I=%.2f LUFS  TP=%.2f dBTP  LRA=%.2f LU  thresh=%.2f LUFS",
                      output.lastPathComponent, m.inputI, m.inputTP, m.inputLRA, m.inputThresh), .verbose)
    }

    /// Loudnorm analysis pass over a finished output file, reusing the same
    /// capture + JSON parsing path as the pre-render analysis. The target
    /// params don't affect the reported `input_*` values, so any valid
    /// loudnorm call returns the output's own integrated loudness / true peak.
    /// Returns nil if the pass or parse fails.
    private func measureOutput(
        ffmpeg: String,
        output: URL,
        settings: WaxOffSettings,
        fileDuration: TimeInterval?
    ) async -> LoudnormMeasurements? {
        let lufs = Self.formatNumber(settings.targetLUFS)
        let tp   = String(format: "%.1f", settings.truePeak)
        let lra  = Self.formatNumber(settings.lra)
        let args = [
            "-hide_banner", "-nostats", "-y",
            "-i", output.path, "-map", "0:a:0",
            "-af", "loudnorm=I=\(lufs):TP=\(tp):LRA=\(lra):print_format=json",
            "-f", "null", "-"
        ]
        guard let stderr = try? await FFmpegRunner.capture(exe: ffmpeg, args: args, fileDuration: fileDuration),
              let dict = FFmpegRunner.parseLoudnormJSON(from: stderr),
              let m = LoudnormMeasurements(json: dict.mapValues { $0 as Any })
        else { return nil }
        return m
    }

    /// Renders the delivery WAV and returns loudnorm's own `normalization_type`
    /// — `"linear"` or `"dynamic"`, verbatim from the pass-2 JSON block. Returns
    /// nil when loudnorm did not run (silent input, so no measurements) or when
    /// the block could not be parsed.
    ///
    /// This is what pass 2 actually did, as opposed to what
    /// `predictsLinearMode` says it will do from the pass-1 measurements.
    private func renderWAV(
        ffmpeg: String,
        input: URL,
        output: URL,
        settings: WaxOffSettings,
        upmixToStereo: Bool,
        outputChannelCount: Int,
        measurements: LoudnormMeasurements?,
        fileDuration: TimeInterval?
    ) async throws -> (normalizationType: String?, readLog: String) {
        // A mono source delivered as stereo is upmixed to dual-mono first — matching the
        // analyzeAudio filter chain so measured_I / offset remain valid for the stereo
        // signal. (Skipped for true mono delivery; both passes then use the native channel.)
        // Phase rotation always runs. Loudnorm only runs when measurements
        // are available — silent inputs skip it to avoid pass-2 errors.
        var filterChain = Self.sourceFilters(upmixToStereo: upmixToStereo)
        // NOTE: loudnorm pass-2 runs at the source file's native sample rate — no pre-loudnorm
        // resample in this filter chain. If you add one here, update analyzeAudio to apply the
        // same resample before its pass-1 analysis so measured_I / offset remain valid.
        if let m = measurements {
            // print_format=json is appended here rather than inside
            // linearPassFilter: that builder is shared with WaxOn, where it is
            // fused into the loudnorm+limiter chain whose exact filter string
            // AudioProcessorIntegrationTests asserts against. Keeping the option
            // at this call site holds the change to WaxOff.
            //
            // loudnorm defaults print_format to NONE, so without this the pass-2
            // block is never emitted at all — it is not merely discarded.
            filterChain += "," + m.linearPassFilter(
                targetLUFS: settings.targetLUFS,
                truePeakDB: settings.truePeak,
                lra: settings.lra
            ) + ":print_format=json"
        }

        // Brick-wall limiter as a safety backstop for inter-sample peaks that
        // loudnorm's linear-mode TP analysis missed. Ceiling matches the user's
        // TP setting; on most material the limiter doesn't engage.
        let limitAmp = FFmpegFilters.limiterCeilingAmplitude(dBFS: settings.truePeak)
        let oversampleSr = settings.sampleRate * 2
        filterChain += ",\(FFmpegFilters.aresample(to: oversampleSr))"
        filterChain += ",alimiter=limit=\(limitAmp):attack=5:release=50:level=disabled"
        filterChain += ",\(FFmpegFilters.aresample(to: settings.sampleRate))"

        let args = [
            // Level tags for SourceIssue; info, because that is the level
            // loudnorm prints its JSON at.
            "-hide_banner", "-nostats", "-loglevel", "level+info", "-y",
            "-i", input.path, "-map", "0:a:0",
            "-af", filterChain,
            // Carry container-level metadata (title/artist/album/comment, BWF
            // chunks on WAV→WAV) from the input. FFmpeg's default for filter
            // graphs is to strip global metadata; a podcast delivery workflow
            // usually wants it preserved.
            "-map_metadata", "0",
            "-ar", String(settings.sampleRate),
            "-ac", String(outputChannelCount),
            "-c:a", "pcm_s24le"
        ] + FFmpegFilters.wavMuxerOptions + ["-f", "wav", output.path]

        let stderr = try await FFmpegRunner.captureLog(exe: ffmpeg, args: args, fileDuration: fileDuration)

        // The JSON block reports lowercase "linear"/"dynamic" (af_loudnorm.c:877).
        // Capitalised "Linear"/"Dynamic" belong to print_format=summary, which this
        // call never requests and parseLoudnormJSON could not read anyway.
        return (FFmpegRunner.parseLoudnormJSON(from: stderr)?["normalization_type"], stderr)
    }

    /// Builds the full FFmpeg argument list for the MP3 encode. Pure — no I/O,
    /// no process launch — because the input indices shift with which optional
    /// inputs are present, and an index error here is silent at runtime.
    ///
    /// Input order: audio is 0; chapters, when present, is 1; artwork is 2 with
    /// chapters and 1 without.
    ///
    /// `metadata.chapters` is deliberately NOT read here. Chapters must already
    /// be rendered to an ffmetadata file by the caller and passed as
    /// `chaptersFile` — this function is pure and does no file I/O. Passing
    /// metadata with populated chapters but no `chaptersFile` produces
    /// chapterless output with no error, so callers must render first.
    nonisolated static func mp3Arguments(
        input: URL,
        output: URL,
        title: String,
        metadata: EpisodeMetadata,
        chaptersFile: URL?,
        settings: WaxOffSettings,
        outputChannelCount: Int
    ) -> [String] {
        // 2× oversample → brick-wall limit → resample back. Lossy codecs add
        // ~0.5–1.5 dB of inter-sample overshoot on decode, so the limiter sits
        // 1 dB below the user's true-peak target as margin.
        let mp3TP = settings.truePeak - 1.0
        let limitAmp = FFmpegFilters.limiterCeilingAmplitude(dBFS: mp3TP)
        let mp3SampleRate = 44100
        let oversampleSr = mp3SampleRate * 2
        let preEncodeFilter = [
            FFmpegFilters.aresample(to: oversampleSr),
            "alimiter=limit=\(limitAmp):attack=1:release=20:level=disabled",
            FFmpegFilters.aresample(to: mp3SampleRate)
        ].joined(separator: ",")

        var args = ["-hide_banner", "-nostats", "-y", "-i", input.path]

        var nextInputIndex = 1
        var chaptersIndex: Int?
        if let chaptersFile {
            args += ["-i", chaptersFile.path]
            chaptersIndex = nextInputIndex
            nextInputIndex += 1
        }
        var artworkIndex: Int?
        if let artworkURL = metadata.artworkURL {
            args += ["-i", artworkURL.path]
            artworkIndex = nextInputIndex
            nextInputIndex += 1
        }

        // Explicit mapping is mandatory once a second input exists: FFmpeg's
        // default stream selection would otherwise start choosing for us.
        args += ["-map", "0:a:0"]
        if let artworkIndex {
            args += ["-map", "\(artworkIndex):v:0"]
        }

        args += [
            "-af", preEncodeFilter,
            "-c:a", "libmp3lame",
            "-b:a", "\(settings.mp3Bitrate)k",
            "-ar", String(mp3SampleRate),
            "-ac", String(outputChannelCount)
        ]

        if artworkIndex != nil {
            args += [
                "-c:v", "copy",
                "-disposition:v", "attached_pic",
                "-metadata:s:v", "title=Album cover",
                "-metadata:s:v", "comment=Cover (front)"
            ]
        }

        // Carry the source's tags, then override with ours.
        args += ["-map_metadata", "0"]
        if let chaptersIndex {
            args += ["-map_chapters", "\(chaptersIndex)"]
        }

        // Trimmed, not just checked for empty: a title of only spaces would
        // otherwise be written to the delivered file in place of the stem.
        let trimmedTitle = metadata.episodeTitle.trimmingCharacters(in: .whitespaces)
        let episodeTitle = trimmedTitle.isEmpty ? title : trimmedTitle
        args += ["-metadata", "title=\(FFmpegFilters.metadataValue(episodeTitle))"]
        let trimmedPodcast = metadata.podcastName.trimmingCharacters(in: .whitespaces)
        if !trimmedPodcast.isEmpty {
            args += ["-metadata", "album=\(FFmpegFilters.metadataValue(trimmedPodcast))"]
        }

        args += ["-id3v2_version", "3", "-f", "mp3", output.path]
        return args
    }

    /// Chapters that still fall inside the audio, given the duration measured
    /// at delivery time. The parser already bounded them when the text was
    /// pasted, but the file on disk may have been replaced since — and a
    /// chapter starting past the end makes FFmpeg write one whose END precedes
    /// its START. Order is preserved, which `ChapterMetadataFile` requires.
    nonisolated static func chaptersWithinDuration(
        _ chapters: [Chapter],
        duration: TimeInterval
    ) -> [Chapter] {
        chapters.filter { $0.start < duration }
    }

    /// `title` is the ID3 title fallback. It must come from the delivered
    /// output's stem, not from `input`: in MP3-only mode `input` is the temp
    /// WAV named `{outputStem}.{8-hex}.wav`, and `deletingPathExtension()`
    /// strips only the `.wav` — leaving the UUID fragment in the tag that ships
    /// to the podcast feed. `metadata.episodeTitle` overrides it when set.
    private func encodeMP3(
        ffmpeg: String,
        input: URL,
        output: URL,
        title: String,
        metadata: EpisodeMetadata,
        settings: WaxOffSettings,
        outputChannelCount: Int,
        fileDuration: TimeInterval?,
        onLog: (@Sendable (String, LogLevel) -> Void)?
    ) async throws {
        // Artwork that vanished between tagging and delivery is a warning, not
        // a failure: losing a whole delivery over cover art is the wrong trade.
        var effectiveMetadata = metadata
        // `isReadableFile` returns true for a readable directory, so it alone
        // is not enough: a directory reaching ffmpeg as `-i` fails the encode,
        // and in MP3-only mode that is a total delivery failure — precisely
        // what dropping the artwork is meant to avoid.
        var artworkIsDirectory: ObjCBool = false
        if let artworkURL = metadata.artworkURL {
            let exists = FileManager.default.fileExists(atPath: artworkURL.path, isDirectory: &artworkIsDirectory)
            if !exists || artworkIsDirectory.boolValue || !FileManager.default.isReadableFile(atPath: artworkURL.path) {
                onLog?("⚠ Artwork is missing, unreadable, or not a file — encoding without cover art: \(artworkURL.lastPathComponent)", .info)
                effectiveMetadata.artworkURL = nil
            }
        }

        // Chapters need a duration to close the final chapter. Without one we
        // cannot write a valid last END, so chapters are skipped rather than
        // written wrong.
        var chaptersFile: URL?
        if !effectiveMetadata.chapters.isEmpty {
            if let duration = fileDuration {
                let inRange = Self.chaptersWithinDuration(effectiveMetadata.chapters, duration: duration)
                if inRange.count != effectiveMetadata.chapters.count {
                    let dropped = effectiveMetadata.chapters.count - inRange.count
                    onLog?("⚠ \(title): \(dropped) chapter(s) start past the end of the audio — dropped.", .info)
                    effectiveMetadata.chapters = inRange
                }

                if !effectiveMetadata.chapters.isEmpty {
                    chaptersFile = try? ChapterMetadataFile.write(
                        chapters: effectiveMetadata.chapters,
                        duration: duration,
                        directory: FileManager.waxonTempDirectory
                    )
                    if chaptersFile == nil {
                        onLog?("⚠ \(title): could not write the chapter file — encoding without chapters.", .info)
                    }
                }
            } else {
                onLog?("⚠ \(title): could not determine file duration — encoding without chapters.", .info)
            }
        }
        defer { if let chaptersFile { try? FileManager.default.removeItem(at: chaptersFile) } }

        // Trimmed to match mp3Arguments, which discards whitespace-only values.
        // Reporting "title" for a tag that never gets written would make this
        // line lie about what shipped — the one thing it exists to answer.
        let summary = [
            effectiveMetadata.chapters.isEmpty ? nil : "\(effectiveMetadata.chapters.count) chapters",
            effectiveMetadata.artworkURL == nil ? nil : "artwork",
            effectiveMetadata.podcastName.trimmingCharacters(in: .whitespaces).isEmpty ? nil : "album",
            effectiveMetadata.episodeTitle.trimmingCharacters(in: .whitespaces).isEmpty ? nil : "title"
        ].compactMap { $0 }
        if !summary.isEmpty {
            onLog?("  id3: \(summary.joined(separator: "  |  "))", .verbose)
        }

        let args = Self.mp3Arguments(
            input: input,
            output: output,
            title: title,
            metadata: effectiveMetadata,
            chaptersFile: chaptersFile,
            settings: settings,
            outputChannelCount: outputChannelCount
        )

        try await FFmpegRunner.run(exe: ffmpeg, args: args, fileDuration: fileDuration)
    }
}

// MARK: - Errors

enum DeliveryError: Error, LocalizedError {
    case outputNotCreated
    case processingFailed(String)
    case encodingFailed(String)
    case tooManyChannels(Int)

    var errorDescription: String? {
        switch self {
        case .outputNotCreated:
            return "WaxOff did not create the output file."
        case .tooManyChannels(let count):
            return "The file has \(count) channels. WaxOff accepts mono or stereo sources."
        case .processingFailed(let msg):
            return "The processing failed. \(msg)"
        case .encodingFailed(let msg):
            return "The MP3 encoding failed. \(msg)"
        }
    }
}
