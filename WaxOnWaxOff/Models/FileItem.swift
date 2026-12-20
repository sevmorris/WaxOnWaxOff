import Foundation

struct FileInfo: Sendable, Equatable {
    let format: String
    let sampleRate: Double
    let channelCount: Int
    let bitDepth: Int?
    let duration: TimeInterval
    let bitRate: Double?
}

struct AudioStats: Equatable, Sendable {
    let rms: Double
    /// Sample peak (dBFS) — max absolute sample value.
    let peak: Double
    let crest: Double
    let lufs: Double
    /// Estimated noise floor in dBFS (10th percentile of block RMS values).
    /// nil if not enough blocks to estimate.
    let noiseFloor: Double?
    /// The loudest 3 s short-term loudness (LUFS, EBU Tech 3341). nil when
    /// the file is shorter than one window.
    let loudestShortTerm: Double?
    /// Where that loudest window starts, in seconds.
    let loudestShortTermStart: TimeInterval?
    /// Integrated loudness (LUFS) of each channel on its own, for a file with
    /// two or more channels; nil for a mono file. Playback uses it to match
    /// the loudness of one channel of a source against the mono output WaxOn
    /// made from it.
    let channelLUFS: [Double]?
    /// Where the file clips (Find Clipping), drops out to digital silence,
    /// and is silent for 2 s or more. nil only for stats made without the
    /// analyzer, as tests do.
    let clipping: StretchReport?
    let dropouts: StretchReport?
    let silence: StretchReport?

    init(
        rms: Double,
        peak: Double,
        crest: Double,
        lufs: Double,
        noiseFloor: Double? = nil,
        loudestShortTerm: Double? = nil,
        loudestShortTermStart: TimeInterval? = nil,
        channelLUFS: [Double]? = nil,
        clipping: StretchReport? = nil,
        dropouts: StretchReport? = nil,
        silence: StretchReport? = nil
    ) {
        self.rms = rms
        self.peak = peak
        self.crest = crest
        self.lufs = lufs
        self.noiseFloor = noiseFloor
        self.loudestShortTerm = loudestShortTerm
        self.loudestShortTermStart = loudestShortTermStart
        self.channelLUFS = channelLUFS
        self.clipping = clipping
        self.dropouts = dropouts
        self.silence = silence
    }
}

enum FileStatus: Equatable, Sendable {
    case pending
    case analyzing
    case processing
    case ready(AudioStats)
    /// Every file the job wrote, in the order the processor produced them.
    /// One entry normally; two when WaxOn's Channels is Split L/R (left first)
    /// or WaxOff's format is Both (WAV first).
    case processed(outputURLs: [URL])
    case error(String)

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}

/// One rendered output plus whatever has been measured about it. A row keeps
/// one of these per file the job wrote, so a split or dual-format render can
/// show either side rather than silently dropping all but the first.
struct OutputFile: Identifiable, Equatable {
    let url: URL
    /// Short tag distinguishing this output from its siblings ("L"/"R",
    /// "WAV"/"MP3"). Empty when the job produced a single file.
    let label: String
    var waveform: WaveformData?
    var stats: AudioStats?
    var fileInfo: FileInfo?
    /// The channel of the source this output was made from, when it was made
    /// from one channel alone (WaxOn's Mono from a stereo source, or one side
    /// of Split L/R). nil when it was made from every channel. Playback plays
    /// the source the same way, so a comparison is of like with like.
    var sourceChannel: Int?

    var id: URL { url }

    init(url: URL, label: String, sourceChannel: Int? = nil) {
        self.url = url
        self.label = label
        self.sourceChannel = sourceChannel
    }

    /// Short labels that tell a job's outputs apart. Outputs whose extensions
    /// all differ label by extension (WAV / MP3); outputs sharing one label by
    /// the part of the stem that differs (L / R). Falls back to ordinals if
    /// neither yields a distinct set.
    static func labels(for urls: [URL]) -> [String] {
        guard urls.count > 1 else { return urls.map { _ in "" } }
        let exts = urls.map { $0.pathExtension.uppercased() }
        if Set(exts).count == urls.count { return exts }

        let stems = urls.map { Array($0.deletingPathExtension().lastPathComponent) }
        let shortest = stems.map(\.count).min() ?? 0
        var prefix = 0
        while prefix < shortest, stems.allSatisfy({ $0[prefix] == stems[0][prefix] }) { prefix += 1 }
        var suffix = 0
        while prefix + suffix < shortest,
              stems.allSatisfy({ $0[$0.count - 1 - suffix] == stems[0][stems[0].count - 1 - suffix] }) {
            suffix += 1
        }
        let separators = CharacterSet(charactersIn: "-_ .")
        let trimmed = stems.map {
            String($0[prefix..<($0.count - suffix)]).trimmingCharacters(in: separators).uppercased()
        }
        // Collision disambiguation can leave a long diff ("L-A1B2C3"); its
        // leading component is still the part that tells the outputs apart.
        let heads = trimmed.map { $0.split(separator: "-").first.map(String.init) ?? $0 }
        if !heads.contains(where: \.isEmpty), Set(heads).count == urls.count,
           heads.allSatisfy({ $0.count <= 4 }) {
            return heads
        }
        guard !trimmed.contains(where: \.isEmpty), Set(trimmed).count == urls.count else {
            return urls.indices.map { String($0 + 1) }
        }
        return trimmed
    }
}

struct FileItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    var status: FileStatus
    var waveform: WaveformData?
    var analysisStats: AudioStats?
    var fileInfo: FileInfo?
    /// Populated when the job completes — one entry per file it wrote.
    var outputs: [OutputFile] = []
    /// Which of `outputs` the detail pane is showing, or would show if it
    /// were not showing the source.
    var selectedOutputIndex: Int = 0
    /// The detail pane shows (and plays) the source file rather than an
    /// output, once there are outputs to choose from.
    var showingSource = false
    var metadata = EpisodeMetadata()
    /// WaxOn's channel choice for this file alone. nil, the default, follows
    /// the Channels setting. Kept on the file and not in `WaxOnSettings`, so
    /// no preset carries it and it goes when the file leaves the list.
    var channelMode: WaxOnChannelMode?

    init(url: URL) {
        self.id = UUID()
        self.url = url
        self.status = .pending
        self.waveform = nil
        self.analysisStats = nil
        self.fileInfo = nil
    }

    var stats: AudioStats? {
        if case .ready(let stats) = status { return stats }
        return analysisStats
    }

    var isProcessed: Bool {
        if case .processed = status { return true }
        return false
    }

    /// Everything the job wrote, for Finder reveal and multi-output UI.
    var outputURLs: [URL] {
        if case .processed(let urls) = status { return urls }
        return []
    }

    /// The output the detail pane is showing, once its analysis has landed.
    /// nil while it shows the source, so everything that falls back to the
    /// source's waveform, stats and format does so.
    var selectedOutput: OutputFile? {
        showingSource ? nil : comparisonOutput
    }

    /// The output the source is compared with: the one selected, whether or
    /// not the pane is showing the source just now.
    var comparisonOutput: OutputFile? {
        outputs.indices.contains(selectedOutputIndex) ? outputs[selectedOutputIndex] : outputs.first
    }

    static func == (lhs: FileItem, rhs: FileItem) -> Bool {
        lhs.id == rhs.id && lhs.status == rhs.status && lhs.analysisStats == rhs.analysisStats && lhs.waveform == rhs.waveform && lhs.fileInfo == rhs.fileInfo && lhs.outputs == rhs.outputs && lhs.selectedOutputIndex == rhs.selectedOutputIndex && lhs.showingSource == rhs.showingSource && lhs.metadata == rhs.metadata && lhs.channelMode == rhs.channelMode
    }
}
