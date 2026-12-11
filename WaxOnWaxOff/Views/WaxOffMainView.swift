import SwiftUI

struct WaxOffMainView: View {
    @Environment(AppState.self) var appState
    var viewModel: DeliveryViewModel
    /// The window's player, shared with the other mode.
    let playback: PlaybackController
    @State private var fileListWidth: CGFloat = 250
    @State private var showConsole = false
    @State private var showSettings = true
    @State private var isDropTargeted = false
    /// The stretch of the selected file the waveform shows.
    @State private var viewport = WaveformViewport()
    @State private var metadataTarget: MetadataTarget?

    /// What the metadata sheet is editing, snapshotted when the button is
    /// pressed.
    ///
    /// `.sheet(item:)` over a snapshot rather than `.sheet(isPresented:)` over
    /// `selectedFile`, because the presented closure is re-evaluated whenever
    /// the view model changes. Reading the live selection in there gives two
    /// failure modes: a selection change behind the sheet would leave the
    /// already-seeded editor showing one file's values while Save wrote them to
    /// another, and a `selectedFile` that went nil (the row removed, the
    /// selection cleared) would render an empty sheet — with no Cancel button
    /// inside it, and no way to close it. A snapshot has neither: the sheet
    /// edits what it was opened on, and `updateMetadata` already no-ops if that
    /// row is gone by the time Save lands.
    ///
    /// It copies five fields rather than holding the `FileItem` itself, even
    /// though `FileItem` is already `Identifiable` and would bind to
    /// `.sheet(item:)` directly. Doing that would pin `waveform`,
    /// `analysisStats` and the whole `outputs` array — every rendered file's
    /// waveform and stats — alive for as long as the sheet is open, none of
    /// which the sheet reads.
    private struct MetadataTarget: Identifiable {
        let id: UUID
        let fileName: String
        /// The source file itself, not just its name: the Episode Title
        /// placeholder is the stem `DeliveryProcessor` will deliver this file
        /// under, and that is computed from the whole URL.
        let sourceURL: URL
        let duration: TimeInterval?
        let metadata: EpisodeMetadata

        init(file: FileItem) {
            self.id = file.id
            self.fileName = file.url.lastPathComponent
            self.sourceURL = file.url
            // The optional passes straight through. Coalescing to 0 would make
            // `ChapterParser`'s `start < duration` check reject every line the
            // user pastes into a file that is still analyzing.
            self.duration = file.fileInfo?.duration
            self.metadata = file.metadata
        }
    }

    private var selectedFile: FileItem? {
        guard viewModel.selectedFileIDs.count == 1,
              let id = viewModel.selectedFileIDs.first,
              let file = viewModel.files.first(where: { $0.id == id })
        else { return nil }
        return file
    }

    var body: some View {
        VStack(spacing: 0) {
            headerView
            HStack(spacing: 0) {
                fileListSection
                    .frame(width: fileListWidth)

                PaneResizeHandle(width: $fileListWidth)

                waveformSection
                    .frame(minWidth: 300)

                if showSettings {
                    HStack(spacing: 0) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.15))
                            .frame(width: 1)
                        WaxOffSettingsView(viewModel: viewModel)
                            .frame(width: 260)
                    }
                    .frame(maxHeight: .infinity)
                    .transition(.move(edge: .trailing))
                }
            }
            WaxOffControlBar(viewModel: viewModel)
        }
        .frame(minWidth: 1092, minHeight: 624)
        // Playback follows the detail pane: the file shown, and its source or
        // output. The Console covers the pane, and the play button with it,
        // so it pauses playback rather than leave it running out of reach.
        .onChange(of: selectedFile.map(PlaybackPair.make), initial: true) { _, pair in
            playback.load(pair)
        }
        .onChange(of: showConsole) { _, shown in
            if shown { playback.pause() }
        }
        // Another file shows whole. Its source and its outputs share a
        // timeline, so switching between them keeps the zoom.
        .onChange(of: selectedFile?.id) { _, _ in
            viewport.reset()
        }
        .playbackKeys(
            playback,
            toggleSource: selectedFile.flatMap { file in
                file.outputs.isEmpty || showConsole ? nil : { viewModel.toggleSource(id: file.id) }
            }
        )
        .dropDestination(for: URL.self) { urls, _ in
            viewModel.addFiles(urls)
            return !urls.isEmpty
        } isTargeted: { targeted in
            // Read by the empty pane's drop zone, which lights up while files
            // are over any part of the window.
            isDropTargeted = targeted
        }
        // Same entry point as the drop above, published so the File menu can
        // reach it — the view models live here, not up in the Scene.
        .focusedSceneValue(\.addFiles, AddFilesAction(mode: .waxOff) { urls in
            viewModel.addFiles(urls)
        })
        .focusedSceneValue(\.waveformZoom, selectedFile == nil || showConsole ? nil : viewport.menuAction(mode: .waxOff, playback: playback))
        .alert("Error", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
        .alert("Already Delivered?", isPresented: Binding(
            get: { viewModel.showWaxoffWarning },
            set: { if !$0 { viewModel.dismissWaxoffWarning() } }
        )) {
            Button("Add Anyway") { viewModel.confirmWaxoffWarning() }
            Button("Cancel", role: .cancel) { viewModel.dismissWaxoffWarning() }
        } message: {
            Text("One or more files appear to have already been processed by WaxOff. Running delivery again may over-limit or drift from your target loudness.")
        }
        // `.sheet(item:)` clears `metadataTarget` itself on dismiss, so both
        // Save and Cancel leave no presentation state behind.
        .sheet(item: $metadataTarget) { target in
            MetadataSheet(
                fileName: target.fileName,
                duration: target.duration,
                // Read live rather than snapshotted: the output mode is the one
                // input here that is not per-file, and the notice should be
                // right even if something changed it while the sheet is up.
                appliesToOutput: viewModel.settings.outputMode != .wav,
                // Same reason for the target loudness: it is a settings value,
                // and it is part of the delivered name. Reading it live keeps
                // the placeholder honest if the target changes with the sheet
                // open. The stem itself comes from `DeliveryProcessor`, which
                // is what actually names the file.
                deliveredStem: DeliveryProcessor.deliveredStem(
                    forSource: target.sourceURL,
                    targetLUFS: viewModel.settings.targetLUFS
                ),
                metadata: target.metadata
            ) { updated in
                viewModel.updateMetadata(updated, for: target.id)
            }
        }
    }

    private var headerView: some View {
        HStack {
            ModeSwitcher()

            Divider()
                .frame(height: 20)

            WaxOffPresetPicker(viewModel: viewModel)

            Spacer()

            // Batch-level, and here rather than in the waveform pane on purpose.
            // Verification runs after every row has already said Complete, so it
            // belongs to the batch, not to a row; and the pane's fallback chain
            // only renders when nothing is selected, so a readout placed there
            // disappears the moment the user clicks a finished row. Sitting next
            // to Cancel also puts it beside the control you would reach for if it
            // looked stuck — which is the complaint that prompted #23.
            if let completed = viewModel.verificationsCompleted {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Verifying delivered files… \(completed) done")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Four states, and the view no longer works out which one it is in.
            // It used to walk isRestarting / isProcessing / isVerifying itself,
            // which meant the rule "Process is offered exactly when the model
            // would start a batch" lived in two places and was pinned in
            // neither. `toolbarState` decides; the tests assert the
            // correspondence.
            //
            // The reasons each state exists, since the enum cases cannot carry
            // them: isProcessing stays true until run() returns, which is after
            // the verification pool drains — keying Cancel/Process off it alone
            // left the toolbar claiming a delivery was still running for the
            // whole tail (#24). And a restart has isProcessing already false
            // while the previous batch is still unwinding, so without its own
            // state the toolbar showed an idle Process button and invited the
            // second press that `process()` now refuses.
            switch viewModel.toolbarState {
            case .restarting:
                // No control. The wait is subprocess teardown, it is short, and
                // there is nothing here worth cancelling.
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Starting next batch…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            case .verifying:
                // Both controls, because both are meaningful here. Stop
                // verifying ends the advisory pass; Process starts the next
                // batch, cancelling that pass on its way. Cancel stays
                // available rather than hidden: drainVerifications honors
                // cancellation, so the button does something real — and what it
                // cancels costs nothing on disk, since every file is already
                // delivered. The label says so.
                //
                // Process stays disabled while newly dropped files analyze,
                // which is what makes "drop during the tail, then start" work
                // without any queueing machinery — the button simply lights up
                // when the new files are ready.
                Button {
                    viewModel.cancelProcessing()
                } label: {
                    Label("Stop verifying", systemImage: "stop.fill")
                }
                .help("Files are delivered. This stops the remaining verification passes only.")

                Button {
                    viewModel.process()
                } label: {
                    Label("Process", systemImage: "play.fill")
                }
                // Prominent: it is the one thing to do next, and it was drawn
                // like every other button in the bar. Disabled, it greys out
                // as before.
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.files.isEmpty || viewModel.isAnyFileAnalyzing)
                .help(viewModel.isAnyFileAnalyzing
                      ? "Waiting for analysis to complete…"
                      : "Starts the next batch and stops the remaining verification passes.")

            case .delivering:
                Button {
                    viewModel.cancelProcessing()
                } label: {
                    Label("Cancel", systemImage: "stop.fill")
                }
                .tint(.red)

            case .idle:
                Button {
                    viewModel.process()
                } label: {
                    Label("Process", systemImage: "play.fill")
                }
                // Prominent: it is the one thing to do next, and it was drawn
                // like every other button in the bar. Disabled, it greys out
                // as before.
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.files.isEmpty || viewModel.isAnyFileAnalyzing)
                .help(viewModel.isAnyFileAnalyzing ? "Waiting for analysis to complete…" : "")
            }

            // Remove, Clear and Metadata used to sit here. All three manage a
            // row of the list rather than the document, so they now live in
            // `FileListActionBar` under the list itself. The top bar keeps what
            // acts on the whole document: mode, preset, Process/Cancel, the
            // verification readout, the console and settings toggles.

            Divider()
                .frame(height: 20)

            WindowPaneToggles(showConsole: $showConsole, showSettings: $showSettings)
        }
        .padding()
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.brandAccent.opacity(0.35))
                .frame(height: 1)
        }
    }

    private var fileListSection: some View {
        // The bar is outside the empty/populated branch on purpose: Add is the
        // only keyboard-reachable way into an empty list, so hiding it with the
        // list would hide it at exactly the moment it is needed.
        VStack(spacing: 0) {
            if viewModel.files.isEmpty {
                EmptyFileListView()
            } else {
                DeliveryFileListView(viewModel: viewModel)
            }

            FileListActionBar(
                add: chooseAndAddFiles,
                removeSelected: { viewModel.removeSelected() },
                // Editing the list is refused while renders are in flight. The
                // batch works from a snapshot taken at Process, so removing rows
                // does not stop anything — the completion callbacks just stop
                // finding their rows, and files keep landing on disk with
                // nothing in the UI to show for them. Still allowed during the
                // tail, where the files are already written.
                canRemove: !viewModel.selectedFileIDs.isEmpty && viewModel.canEditFileList,
                clearAll: { viewModel.clearAll() },
                canClear: !viewModel.files.isEmpty && viewModel.canEditFileList,
                editMetadata: {
                    guard let file = selectedFile else { return }
                    metadataTarget = MetadataTarget(file: file)
                },
                // Single selection only: every field the sheet edits is
                // per-episode, so there is no sensible batch meaning for it.
                // Gated on `canEditFileList` for the same reason Remove and
                // Clear are — the run works from a snapshot taken at Process, so
                // an edit made mid-batch would never reach the file being
                // delivered.
                canEditMetadata: viewModel.selectedFileIDs.count == 1 && viewModel.canEditFileList
            )
        }
    }

    @ViewBuilder
    private var waveformSection: some View {
        Group {
            if showConsole {
                ConsoleView(log: viewModel.log)
                    .padding([.top, .leading, .trailing])
                    .padding(.bottom, 72)
            } else if viewModel.files.isEmpty {
                DropZoneView(
                    mode: .waxOff,
                    isTargeted: isDropTargeted,
                    addFiles: chooseAndAddFiles
                )
            } else if let file = selectedFile {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.url.lastPathComponent)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            // The full path, as WaxOn's identical header does.
                            .help(file.url.path)
                        FileFormatLine(file: file)
                    }

                    PlaybackBar(
                        file: file,
                        playback: playback,
                        selectOutput: { viewModel.selectOutput(id: file.id, index: $0) },
                        showSource: { viewModel.showSource(id: file.id) },
                        toggleSource: { viewModel.toggleSource(id: file.id) }
                    )

                    WaveformView(
                        waveformData: file.selectedOutput?.waveform ?? file.waveform,
                        failed: file.status.isError,
                        playback: playback,
                        loudestStart: (file.selectedOutput?.stats ?? file.stats)?.loudestShortTermStart,
                        findings: WaveformFindings(file.selectedOutput?.stats ?? file.stats),
                        viewport: viewport,
                        url: file.selectedOutput?.url ?? file.url
                    )
                        .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity)
                        .background(.black.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    FileInfoStatsView(
                        file: file,
                        applyFloorWarnings: false, onPlay: { playback.play(from: $0) },
                        onReveal: { viewport.reveal($0) }
                    )
                }
                .padding()
            } else {
                VStack {
                    Image(systemName: "waveform")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("Select a file to view waveform")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The Open panel, for the list bar's + and the empty pane's Add Files…
    /// button alike.
    ///
    /// The empty guard is not cosmetic: `addFiles` clears `alertMessage` when it
    /// has nothing to report, so handing it a cancelled panel's empty array
    /// would clear a message the user has not read yet.
    private func chooseAndAddFiles() {
        let urls = AudioFilePicker.chooseFiles(
            validExtensions: viewModel.fileQueue.validExtensions
        )
        guard !urls.isEmpty else { return }
        viewModel.addFiles(urls)
    }

    private var alertBinding: Binding<Bool> {
        Binding(
            get: { viewModel.alertMessage != nil },
            set: { if !$0 { viewModel.alertMessage = nil } }
        )
    }
}

// MARK: - DeliveryFileListView

private struct DeliveryFileListView: View {
    @Bindable var viewModel: DeliveryViewModel

    var body: some View {
        List(selection: $viewModel.selectedFileIDs) {
            ForEach(viewModel.files) { file in
                FileRowView(
                    file: file,
                    isProcessing: viewModel.isProcessing,
                    channelBadge: Self.upmixBadge(for: file),
                    applyFloorWarnings: false,
                    phase: viewModel.filePhases[file.id],
                    showsMetadataBadge: true
                )
                    .tag(file.id)
            }
            .onDelete { offsets in
                viewModel.removeFiles(at: offsets)
            }
            .onMove { source, destination in
                viewModel.moveFiles(from: source, to: destination)
            }
        }
        .onDeleteCommand {
            guard !viewModel.selectedFileIDs.isEmpty else { return }
            viewModel.removeSelected()
        }
    }

    private static func upmixBadge(for file: FileItem) -> ChannelBadge? {
        guard file.fileInfo?.channelCount == 1 else { return nil }
        return ChannelBadge(
            label: "MONO",
            help: "Mono input — upmixed to dual-mono stereo before processing, unless Mono delivery is on"
        )
    }
}
