import Foundation

struct WaxOnSettings: Codable, Equatable, Sendable {
    enum SampleRate: Int, CaseIterable, Codable, Sendable {
        case s44100 = 44100
        case s48000 = 48000
    }

    enum MonoChannel: String, CaseIterable, Codable, Sendable {
        case left
        case right
    }

    enum OutputChannels: String, CaseIterable, Codable, Sendable {
        case mono
        case stereo
        /// Two-microphone recordings with a different speaker on each channel:
        /// each channel is prepped independently and written as its own mono
        /// file. Requires a 2-channel source; anything else falls back to the
        /// single-file mono path with a warning.
        case splitLR
    }

    var sampleRate: SampleRate = .s44100
    var outputChannels: OutputChannels = .mono
    var channel: MonoChannel = .left
    var loudnormEnabled: Bool = false
    var loudnormTarget: Double = -30.0
    var highPassEnabled: Bool = true
    var phaseRotationEnabled: Bool = true
    var dynamicLevelingEnabled: Bool = false
    var dynamicLevelingAmount: Double = 0.5
    /// Loud Spots: turns down stretches well above the file's typical speech
    /// level, and nothing else. See `LoudSpotLeveler`.
    var loudSpotsEnabled: Bool = false
    /// How far above typical, in LU, a stretch may be before Loud Spots turns
    /// it down. Kept within `LoudSpotLeveler.thresholdRange`.
    var loudSpotsThreshold: Double = LoudSpotLeveler.defaultThreshold
    var outputDirectoryPath: String? = nil

    private static let storageKey = "WaxOnSettings"

    static func load(from defaults: UserDefaults = .app) -> WaxOnSettings {
        guard let data = defaults.data(forKey: storageKey),
              let settings = try? JSONDecoder().decode(WaxOnSettings.self, from: data)
        else {
            return WaxOnSettings()
        }
        return settings
    }

    func save(to defaults: UserDefaults = .app) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}

extension WaxOnSettings {
    /// The leveling stage's three choices. The two levelers are stored as
    /// separate settings, so presets saved before Loud Spots keep their
    /// Dynamic Leveling, but the control bar offers one or the other: Dynamic
    /// Leveling already turns loud stretches down, and running both is never
    /// what a recording needs. `AudioProcessor` would run both, Loud Spots first.
    enum Leveling: String, CaseIterable, Sendable {
        case off
        case loudSpots
        case dynamic
    }

    var leveling: Leveling {
        get {
            if dynamicLevelingEnabled { return .dynamic }
            if loudSpotsEnabled { return .loudSpots }
            return .off
        }
        set {
            dynamicLevelingEnabled = newValue == .dynamic
            loudSpotsEnabled = newValue == .loudSpots
        }
    }
}

extension WaxOnSettings {
    /// What a preset holds: these settings less the output folder. Where the
    /// files go is not part of a preset, so choosing one never moves them,
    /// and choosing a folder never makes the settings differ from one.
    var withoutOutputDirectory: WaxOnSettings {
        var settings = self
        settings.outputDirectoryPath = nil
        return settings
    }
}

// Custom decoder lives in an extension so the synthesized memberwise initializer
// remains available. Any missing key falls back to the property default — adding
// a new field to a persisted struct won't invalidate existing UserDefaults blobs.
extension WaxOnSettings {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = WaxOnSettings()
        self.init(
            sampleRate:             try c.decodeIfPresent(SampleRate.self,     forKey: .sampleRate)            ?? d.sampleRate,
            outputChannels:         try c.decodeIfPresent(OutputChannels.self, forKey: .outputChannels)        ?? d.outputChannels,
            channel:                try c.decodeIfPresent(MonoChannel.self,    forKey: .channel)               ?? d.channel,
            loudnormEnabled:        try c.decodeIfPresent(Bool.self,           forKey: .loudnormEnabled)       ?? d.loudnormEnabled,
            loudnormTarget:         try c.decodeIfPresent(Double.self,         forKey: .loudnormTarget)        ?? d.loudnormTarget,
            highPassEnabled:        try c.decodeIfPresent(Bool.self,           forKey: .highPassEnabled)       ?? d.highPassEnabled,
            phaseRotationEnabled:   try c.decodeIfPresent(Bool.self,           forKey: .phaseRotationEnabled)  ?? d.phaseRotationEnabled,
            dynamicLevelingEnabled: try c.decodeIfPresent(Bool.self,           forKey: .dynamicLevelingEnabled) ?? d.dynamicLevelingEnabled,
            dynamicLevelingAmount:  try c.decodeIfPresent(Double.self,         forKey: .dynamicLevelingAmount) ?? d.dynamicLevelingAmount,
            loudSpotsEnabled:       try c.decodeIfPresent(Bool.self,           forKey: .loudSpotsEnabled)      ?? d.loudSpotsEnabled,
            loudSpotsThreshold:     try c.decodeIfPresent(Double.self,         forKey: .loudSpotsThreshold)    ?? d.loudSpotsThreshold,
            outputDirectoryPath:    try c.decodeIfPresent(String.self,         forKey: .outputDirectoryPath)   ?? d.outputDirectoryPath
        )
    }
}

/// How one file's channels are handled, in place of the Channels setting for
/// that file alone.
///
/// Mono names its channel, because which channel holds the voice is a fact
/// about the recording: a file with its voice on the right would come out
/// silent under a Left meant for the rest of the batch.
///
/// nil on a `FileItem` is the default and means the file follows the settings,
/// Split L/R included. Split L/R is not a choice here, so a file set to one of
/// these in a Split L/R batch is written as one file.
enum WaxOnChannelMode: String, CaseIterable, Sendable {
    case stereo
    case monoLeft
    case monoRight

    /// Menu wording.
    var label: String {
        switch self {
        case .stereo:    return "Stereo"
        case .monoLeft:  return "Mono — Left"
        case .monoRight: return "Mono — Right"
        }
    }

    /// The short form shown on the row.
    var badge: String {
        switch self {
        case .stereo:    return "stereo"
        case .monoLeft:  return "mono L"
        case .monoRight: return "mono R"
        }
    }
}

extension WaxOnSettings {
    /// These settings as they apply to a file with its own channel choice, or
    /// unchanged for one without. `nonisolated` because `AudioProcessor`, an
    /// actor, calls it per job.
    nonisolated func applying(_ mode: WaxOnChannelMode?) -> WaxOnSettings {
        var settings = self
        switch mode {
        case nil:
            break
        case .stereo:
            settings.outputChannels = .stereo
        case .monoLeft:
            settings.outputChannels = .mono
            settings.channel = .left
        case .monoRight:
            settings.outputChannels = .mono
            settings.channel = .right
        }
        return settings
    }
}

extension WaxOnSettings {
    /// The source channel each output of a job was made from alone, in the
    /// order `AudioProcessor` writes them, nil for an output made from every
    /// channel. Only a two-channel source is ever split or picked from: a mono
    /// source passes through, and a source with more channels is downmixed,
    /// whatever Channels and Source Channel say.
    func sourceChannels(outputCount: Int, inputChannelCount: Int?) -> [Int?] {
        let none = [Int?](repeating: nil, count: outputCount)
        guard inputChannelCount == 2 else { return none }
        switch outputChannels {
        case .stereo:
            return none
        case .mono:
            return outputCount == 1 ? [channel == .left ? 0 : 1] : none
        case .splitLR:
            return outputCount == 2 ? [0, 1] : none
        }
    }
}
