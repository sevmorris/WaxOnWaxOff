import SwiftUI

/// Semantic color tokens. Routes the brand accent and the metering warning/critical
/// colors through named values so the palette can be tuned in one place later.
extension Color {
    /// Brand accent used across controls, highlights, and the waveform gradient.
    static let brandAccent = Color.accentColor

    /// What a stage is set to: a knob's lit ticks and the reading under it, and
    /// the format names on WaxOff's Output card. Blue, so it stands apart from
    /// the accent, which says a stage is on.
    static let settingValue = Color("SettingBlue")

    /// Metering caution: peak ≥ −3 dBFS, noise floor > −50 dBFS, high-noise-floor badge.
    static let meterWarning = Color.orange

    /// Metering danger: peak ≥ 0 dBFS, noise floor > −40 dBFS.
    static let meterCritical = Color.red
}
