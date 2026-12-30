import SwiftUI

/// Semantic color tokens: the brand accent, the signal chain's setting color, and the
/// metering warning/critical colors, named here so the palette can be tuned in one place.
///
/// In the signal chain bar the first two divide the work: `brandAccent` means "this
/// stage is on", and `settingValue` means "what it's set to".
extension Color {
    /// Brand accent used across controls, highlights, and the waveform gradient.
    static let brandAccent = Color.accentColor

    /// What a signal chain stage is set to: the lit ticks around a knob, the value under
    /// it, and the format names on WaxOff's Output card. Not for the waveform, where blue
    /// already means "quiet". Light and dark variants are in the asset.
    static let settingValue = Color("SettingBlue")

    /// Metering caution: peak ≥ −3 dBFS, noise floor > −50 dBFS, high-noise-floor badge.
    static let meterWarning = Color.orange

    /// Metering danger: peak ≥ 0 dBFS, noise floor > −40 dBFS.
    static let meterCritical = Color.red
}
