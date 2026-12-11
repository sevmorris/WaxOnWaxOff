import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) var appState
    var viewModel: ContentViewModel
    /// The window's player, shared with the other mode.
    let playback: PlaybackController
    @State private var fileListWidth: CGFloat = 250
    @State private var showConsole = false
    @State private var showSettings = true
    @State private var isDropTargeted = false
    /// The stretch of the selected file the waveform shows.
    @State private var viewport = WaveformViewport()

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
                        SettingsView(viewModel: viewModel)
                            .frame(width: 260)
                    }
                    .frame(maxHeight: .infinity)
                    .transition(.move(edge: .trailing))
                }
            }
            WaxOnControlBar(viewModel: viewModel)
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
        .focusedSceneValue(\.addFiles, AddFilesAction(mode: .waxOn) { urls in
            viewModel.addFiles(urls)
        })
        .focusedSceneValue(\.waveformZoom, selectedFile == nil || showConsole ? nil : viewport.menuAction(mode: .waxOn, playback: playback))
        .alert("Error", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
        .alert("Already Processed?", isPresented: Binding(
            get: { viewModel.showWaxonWarning },
            set: { if !$0 { viewModel.dismissWaxonWarning() } }
        )) {
            Button("Add Anyway") { viewModel.confirmWaxonWarning() }
            Button("Cancel", role: .cancel) { viewModel.dismissWaxonWarning() }
        } message: {
            Text("One or more files appear to have already been processed by WaxOn. Processing them again may degrade audio quality.")
        }
    }

    private var headerView: some View {
        HStack {
            ModeSwitcher()

            Divider()
                .frame(height: 20)

            WaxOnPresetPicker(viewModel: viewModel)

            Spacer()

            if viewModel.isProcessing {
                Button {
                    viewModel.cancelProcessing()
                } label: {
                    Label("Cancel", systemImage: "stop.fill")
                }
                .tint(.red)
            } else {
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

            // Remove and Clear used to sit here. They manage rows of the list,
            // not the document, so they now live in `FileListActionBar` under
            // the list itself. The top bar keeps what acts on the whole
            // document: mode, preset, Process/Cancel, the console and settings
            // toggles.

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
            fileListContent
            FileListActionBar(
                add: chooseAndAddFiles,
                removeSelected: { viewModel.removeSelected() },
                canRemove: !viewModel.selectedFileIDs.isEmpty && viewModel.canEditFileList,
                clearAll: { viewModel.clearAll() },
                // Editing the list is refused while a batch runs. The batch
                // works from a snapshot taken at Process, so removing rows does
                // not stop anything — the completion callbacks just stop
                // finding their rows, and files keep landing on disk with
                // nothing in the UI to show for them. WaxOff has the same
                // guard, with a tail exemption it needs and WaxOn does not
                // have.
                canClear: !viewModel.files.isEmpty && viewModel.canEditFileList
            )
        }
    }

    @ViewBuilder
    private var fileListContent: some View {
        if viewModel.files.isEmpty {
            EmptyFileListView()
        } else {
            VStack(spacing: 0) {
                // Show a non-blocking recommendation when phase rotation is on and
                // multiple files are queued. If they were recorded simultaneously in the
                // same room, independent phase rotation per track can cancel when mixed —
                // applying it once at the mix bus instead avoids that.
                // Dismisses automatically when the condition is no longer met.
                if viewModel.settings.phaseRotationEnabled && viewModel.files.count > 1 {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                            .font(.caption)
                            .padding(.top, 1)
                        Text("2+ files queued — if these were recorded in the same room, consider applying phase rotation at the mix bus instead of per-track (see Theory of Operation).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.secondary.opacity(0.07))
                    Rectangle()
                        .fill(Color.primary.opacity(0.1))
                        .frame(height: 1)
                }
                FileListView(viewModel: viewModel)
            }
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
                    mode: .waxOn,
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
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    FileInfoStatsView(
                        file: file,
                        onPlay: { playback.play(from: $0) },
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

#Preview {
    ContentView(viewModel: ContentViewModel(), playback: PlaybackController())
        .environment(AppState())
}
