import AppKit
import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "io.github.sevmorris.WaxOnWaxOff", category: "ContentVM")

@Observable
@MainActor
final class ContentViewModel: BatchWork {
    let fileQueue = FileQueueCoordinator()
    var settings: WaxOnSettings {
        didSet {
            settings.save(to: defaults)
            syncNoiseFloorHPF()
        }
    }
    /// Whether a batch sends each source to the Trash once its outputs are
    /// written. Kept out of `WaxOnSettings` on purpose: that struct is what a
    /// preset stores and applies, so choosing a preset would be what starts
    /// or stops the app removing files.
    var trashOriginals: Bool {
        didSet { defaults.set(trashOriginals, forKey: Self.trashOriginalsKey) }
    }
    private static let trashOriginalsKey = "WaxOnTrashOriginals"
    var isProcessing = false {
        didSet { BatchActivity.set(self, running: isProcessing) }
    }
    var alertMessage: String?
    var showWaxonWarning = false
    private var pendingWaxonFiles: [URL] = []
    var presetStore: WaxOnPresetStore
    var log = ProcessingLog()
    /// Readable so a test can await a cancelled batch's unwind.
    private(set) var processingTask: Task<Void, Never>?
    private var processingCancelled = false
    /// The batch that owns the processing state, nil when none does.
    ///
    /// `cancelProcessing()` resets that state at once, but the cancelled task
    /// goes on unwinding, and Cancel is replaced in place by Process — so a
    /// double-click starts the next batch before the last one has finished.
    /// Its end-of-run handling used to land on the new batch: `isProcessing`
    /// false and `processingTask` nil while it rendered, which hid Cancel and
    /// left nothing able to stop it. A task now finishes the batch only if it
    /// still owns it.
    private var currentBatch: UUID?

    var files: [FileItem] {
        get { fileQueue.files }
        set { fileQueue.files = newValue }
    }
    var selectedFileIDs: Set<UUID> {
        get { fileQueue.selectedFileIDs }
        set { fileQueue.selectedFileIDs = newValue }
    }
    var isAnyFileAnalyzing: Bool { fileQueue.isAnyFileAnalyzing }

    /// Shows a different one of a completed row's outputs in the detail pane.
    func selectOutput(id: UUID, index: Int) {
        fileQueue.selectOutput(id: id, index: index)
    }

    /// Shows a completed row's source in place of its output.
    func showSource(id: UUID) {
        fileQueue.showSource(id: id)
    }

    /// Switches a completed row between its source and its output.
    func toggleSource(id: UUID) {
        fileQueue.toggleSource(id: id)
    }

    /// Whether the file list can be edited.
    ///
    /// A batch works from a snapshot taken at Process, so removing rows mid-run
    /// stops nothing — the completion callbacks simply stop finding their rows,
    /// and files keep landing on disk with no UI left showing them. WaxOn has
    /// no verification tail, so unlike WaxOff's version of this there is no
    /// window where a batch is outstanding but editing is harmless.
    var canEditFileList: Bool { !isProcessing }

    var isWritingFiles: Bool { isProcessing }

    // nonisolated: with SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor the implicit
    // deinit would be MainActor-isolated, and macOS 15's isolated-deinit runtime
    // (swift_task_deinitOnExecutor, reached via the back-deploy shim) malloc-aborts
    // tearing down its task-local scope when the last release happens outside a
    // task — e.g. RootContentView's @State view model being discarded when the
    // window closes. Nothing in teardown needs the actor, so opt out.
    nonisolated deinit {}

    /// Where settings and presets are loaded from and saved to.
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .app) {
        self.defaults = defaults
        self.presetStore = WaxOnPresetStore(defaults: defaults)
        self.settings = WaxOnSettings.load(from: defaults)
        self.trashOriginals = defaults.bool(forKey: Self.trashOriginalsKey)
        syncNoiseFloorHPF()
        // The selected preset is not applied here. Every change is saved as it
        // is made, so what was saved is what the user last had. Applying the
        // preset at launch threw away every change made since choosing it, and
        // left the menu naming a preset the settings no longer matched.
        // `presetIsModified` now says when they differ.
    }

    private func syncNoiseFloorHPF() {
        fileQueue.noiseFloorHighPassHz = settings.highPassEnabled ? 80 : 20
    }

    func addFiles(_ urls: [URL]) {
        reportSkips(fileQueue.addFiles(
            urls,
            skippedFormatMessage: { count in
                "\(count) file\(count == 1 ? "" : "s") skipped — unsupported format. Supported: wav, aif, aiff, aifc, mp3, flac, m4a, caf, aac, mp4, mov."
            },
            beforeCommit: { valid in
                if valid.contains(where: OutputNaming.looksLikeWaxOnPrep) {
                    self.pendingWaxonFiles = valid
                    self.showWaxonWarning = true
                    return false
                }
                return true
            }
        ))
    }

    /// Where a skip is told: an alert when nothing loaded, the Console when
    /// something did. Keeping notices out of `alertMessage` is what lets that
    /// alert stay titled "Error" — everything it carries now is one.
    ///
    /// `alertMessage` is still written on every add rather than only when there
    /// is an alert to raise, so a fresh add replaces what the last one left on
    /// screen instead of stranding it there. That is the behavior the three
    /// call sites guard a cancelled panel's empty array against.
    private func reportSkips(_ report: FileQueueCoordinator.SkipReport?) {
        switch report {
        case .alert(let message):
            alertMessage = message
        case .notice(let message):
            log.append("⚠ \(message)")
            alertMessage = nil
        case nil:
            alertMessage = nil
        }
    }

    func confirmWaxonWarning() {
        let toAdd = pendingWaxonFiles
        pendingWaxonFiles = []
        showWaxonWarning = false
        fileQueue.commitFiles(toAdd)
    }

    func dismissWaxonWarning() {
        pendingWaxonFiles = []
        showWaxonWarning = false
    }

    // Guarded here rather than at each call site. Disabling the toolbar's
    // Remove and Clear covered one route into these and left the list's own
    // two — swipe-to-delete and the Delete key — wide open, so the rule held
    // only where somebody had remembered to apply it. Same shape as the
    // toolbar deriving its own state: a rule enforced by the view is a rule
    // with holes in it.
    func removeSelected() {
        guard canEditFileList else { return }
        fileQueue.removeSelected()
    }
    func clearAll() {
        guard canEditFileList else { return }
        fileQueue.clearAll()
    }
    func removeFiles(at offsets: IndexSet) {
        guard canEditFileList else { return }
        fileQueue.removeFiles(at: offsets)
    }
    // Not guarded: reordering removes nothing, and the batch matches its
    // callbacks to rows by id rather than by position.
    func moveFiles(from source: IndexSet, to destination: Int) { fileQueue.moveFiles(from: source, to: destination) }

    // MARK: - Per-file channels

    /// Whether the file's own channel choice can still change what is written.
    /// A processed row is not processed again, so its choice stays as a record
    /// of how its output was made, and a batch works from a snapshot.
    func canSetChannelMode(_ file: FileItem) -> Bool {
        canEditFileList && !file.isProcessed
    }

    /// Gives every file in `ids` its own channel choice, or with nil sets them
    /// back to following the settings. Rows that can't take one are passed over.
    func setChannelMode(_ mode: WaxOnChannelMode?, for ids: Set<UUID>) {
        for index in files.indices where ids.contains(files[index].id) && canSetChannelMode(files[index]) {
            files[index].channelMode = mode
        }
    }

    /// Whether every file in `ids` has exactly this choice, nil being "follows
    /// the settings". Drives the menu's checkmark; a selection that disagrees
    /// shows none.
    func allFiles(in ids: Set<UUID>, have mode: WaxOnChannelMode?) -> Bool {
        let targets = files.filter { ids.contains($0.id) }
        return !targets.isEmpty && targets.allSatisfy { $0.channelMode == mode }
    }

    func applyPreset(_ preset: WaxOnPreset) {
        var applied = preset.settings
        applied.outputDirectoryPath = settings.outputDirectoryPath
        settings = applied
        presetStore.selectPreset(preset.id)
    }

    /// Whether the settings have moved away from the selected preset. The
    /// selection stays, so the Preset menu still names where they started, and
    /// choosing that preset again goes back to it. The output folder is not
    /// part of a preset, so it does not count.
    var presetIsModified: Bool {
        guard let preset = presetStore.selectedPreset else { return false }
        return settings.withoutOutputDirectory != preset.settings.withoutOutputDirectory
    }

    func saveCurrentAsPreset(name: String) {
        presetStore.savePreset(WaxOnPreset(name: name, settings: settings))
    }

    func process() {
        guard !files.isEmpty else { return }

        if let customPath = settings.outputDirectoryPath,
           !FileManager.default.isWritableFile(atPath: customPath) {
            alertMessage = "Output directory is not writable: \(customPath)"
            return
        }

        let inputs = files.compactMap { file -> JobInput? in
            guard case .ready = file.status else { return nil }
            return JobInput(id: file.id, url: file.url, channelMode: file.channelMode)
        }
        guard !inputs.isEmpty else {
            alertMessage = "No files are ready to process — wait for analysis to finish or fix errors first."
            return
        }

        let outputDirectories = inputs.map {
            OutputDirectory.waxOnOutputDirectory(for: $0.url, settings: settings)
        }
        if let reason = OutputDirectory.unwritableReason(outputDirectories) {
            alertMessage = reason
            return
        }

        guard OutputDirectory.confirmDesktopFallback(outputDirectories: outputDirectories) else { return }

        let concurrentJobs = ProcessingConfig.maxConcurrentJobs
        if let reason = DiskSpaceChecker.waxOnBatchBlockedReason(
            inputURLs: inputs.map(\.url),
            stereoOutputs: inputs.map { settings.applying($0.channelMode).outputChannels == .stereo },
            outputDirectories: outputDirectories,
            concurrentJobs: concurrentJobs
        ) {
            alertMessage = reason
            return
        }

        isProcessing = true
        processingCancelled = false
        log.clear()
        fileQueue.snapshotReadyStats()

        let batchID = UUID()
        currentBatch = batchID
        let currentSettings = settings
        let channelModes = Dictionary(uniqueKeysWithValues: inputs.map { ($0.id, $0.channelMode) })
        let trashOriginals = trashOriginals

        // `[self]` states what the Task already did implicitly: it holds the view
        // model for the whole run. The callbacks below still capture it weakly.
        processingTask = Task { [self] in
            do {
                let processor = AudioProcessor(settings: currentSettings,
                    trashOriginals: trashOriginals,
                    onFileStarted: { [weak self] id in
                        guard let self else { return }
                        Task { @MainActor [self] in
                            guard !self.processingCancelled else { return }
                            guard let index = self.files.firstIndex(where: { $0.id == id }) else { return }
                            self.files[index].status = .processing
                        }
                    },
                    onFileCompleted: { [weak self] result in
                        guard let self else { return }
                        Task { @MainActor [self] in
                            guard let id = result.id,
                                  let index = self.files.firstIndex(where: { $0.id == id }) else { return }
                            self.files[index].status = .processed(outputURLs: result.outputs)
                            // Attaches every output the job wrote; stats and the
                            // output waveform come from a single shared decode.
                            // Each output also records the source channel it was
                            // made from, so playback compares it with that channel.
                            self.fileQueue.attachOutputs(
                                id: id,
                                urls: result.outputs,
                                sourceChannels: currentSettings.applying(channelModes[id] ?? nil).sourceChannels(
                                    outputCount: result.outputs.count,
                                    inputChannelCount: self.files[index].fileInfo?.channelCount
                                )
                            )
                        }
                    },
                    onFileFailed: { [weak self] failure in
                        guard let self else { return }
                        Task { @MainActor [self] in
                            guard let index = self.files.firstIndex(where: { $0.id == failure.id }) else { return }
                            self.files[index].status = .error(failure.message)
                        }
                    },
                    onLog: { [weak self] message, level in
                        Task { @MainActor [weak self] in
                            self?.log.append(message, level: level)
                        }
                    })
                let batch = try await processor.run(inputs: inputs)

                guard currentBatch == batchID else { return }
                fileQueue.restoreProcessingRows()

                if batch.failures.isEmpty {
                    NotificationService.showCompletionNotification(mode: .waxOn, fileCount: batch.successes.count)
                } else if batch.successes.isEmpty {
                    alertMessage = "Processing failed. Select the console button at the top right of the waveform area to see the details."
                } else {
                    alertMessage = "\(batch.successes.count) file\(batch.successes.count == 1 ? "" : "s") processed, \(batch.failures.count) failed. See Console for details."
                    NotificationService.showCompletionNotification(mode: .waxOn, fileCount: batch.successes.count)
                }
                if let damaged = SourceIssue.alertMessage(batch.successes.map { ($0.input.lastPathComponent, $0.sourceIssue) }) {
                    // Beside a failure notice, never in place of it.
                    alertMessage = [alertMessage, damaged].compactMap { $0 }.joined(separator: "\n\n")
                }
            } catch is CancellationError {
                // User cancelled — cancelProcessing() already restored row state
            } catch {
                guard currentBatch == batchID else { return }
                logger.error("Processing failed: \(error.localizedDescription, privacy: .public)")
                log.append("✗ \(error.localizedDescription)", level: .info)
                fileQueue.restoreProcessingRows()
                alertMessage = "Processing failed. Select the console button at the top right of the waveform area to see the details."
            }

            // A cancelled batch lands here too, after cancelProcessing() has
            // already done this — and possibly after the next batch started.
            guard currentBatch == batchID else { return }
            currentBatch = nil
            isProcessing = false
            processingTask = nil
        }
    }

    func cancelProcessing() {
        processingCancelled = true
        currentBatch = nil
        processingTask?.cancel()
        processingTask = nil
        isProcessing = false
        fileQueue.restoreProcessingRowsAfterCancel()
    }
}
