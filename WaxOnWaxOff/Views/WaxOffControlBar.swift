import SwiftUI

/// WaxOff's chain, left to right in the order `DeliveryProcessor` runs it:
/// phase rotation, loudness normalization to the target, the limiter whose
/// ceiling is the true-peak setting, and the files it writes.
///
/// The bar used to show only the two knobs, True Peak first until the arrows
/// went in, which would have drawn the chain backwards. Phase rotation always
/// runs, so its stage has a badge instead of a switch. The Output card only
/// reports the format: its controls stay in the settings panel with Sample
/// Rate and Channels, so the output settings are all in one place.
struct WaxOffControlBar: View {
    @Bindable var viewModel: DeliveryViewModel

    var body: some View {
        SignalChainBar {
            SignalChainStage {
                SignalChainFixedCell(
                    label: "PHASE\nROTATION",
                    caption: "200 Hz allpass — recovers headroom",
                    help: "Always applied, before loudness normalization: an allpass at 200 Hz recovers headroom on asymmetric voice waveforms."
                )
            }

            SignalFlowArrow()

            SignalChainStage {
                SignalChainKnobCell(
                    label: "TARGET LUFS",
                    valueLabel: "\(viewModel.settings.targetLUFSString) LUFS",
                    caption: "Integrated loudness",
                    value: Binding(
                        get: { (viewModel.settings.targetLUFS - (-24)) / (-14 - (-24)) },
                        set: { viewModel.settings.targetLUFS = ($0 * (-14 - (-24)) + (-24)).rounded() }
                    ),
                    step: 1.0 / 10.0,
                    help: "Integrated loudness target for the delivery output. −18 LUFS is the typical podcast standard; lower values leave more headroom, higher values sound louder on platforms that do not normalize on playback."
                )
            }

            SignalFlowArrow()

            SignalChainStage {
                SignalChainKnobCell(
                    label: "TRUE PEAK",
                    valueLabel: "\(viewModel.settings.truePeakString) dBTP",
                    caption: "Limiter ceiling",
                    value: Binding(
                        get: { (viewModel.settings.truePeak - (-3.0)) / (-0.5 - (-3.0)) },
                        set: { viewModel.settings.truePeak = (($0 * (-0.5 - (-3.0)) + (-3.0)) * 2).rounded() / 2 }
                    ),
                    step: 1.0 / 5.0,
                    help: "Maximum true peak for the WAV output. The MP3 pre-encode limiter automatically tracks 1 dB below this value to absorb the inter-sample peak overshoot lossy decoders introduce — set this to −1.0 and the decoded MP3 lands at or below −1.0 dBTP."
                )
            }

            SignalFlowArrow()

            SignalChainStage {
                SignalChainSummaryCell(
                    label: "OUTPUT",
                    rows: WaxOffOutputSummary.rows(for: viewModel.settings),
                    caption: "Set in the Settings sidebar",
                    help: "The files WaxOff writes. Choose WAV, MP3 or both, the sample rate and the MP3 bitrate in the Settings sidebar."
                )
            }
        }
    }
}

/// The Output card's lines: one for each file WaxOff writes, as
/// `DeliveryProcessor` writes it.
enum WaxOffOutputSummary {
    static func rows(for settings: WaxOffSettings) -> [SignalChainSummaryCell.Row] {
        var rows: [SignalChainSummaryCell.Row] = []
        if settings.outputMode != .mp3 {
            // The WAV is always 24-bit PCM, at the sample rate setting.
            let rate = FileInfoText.sampleRate(Double(settings.sampleRate))
            rows.append(.init(name: "WAV", detail: "24-bit · \(rate)"))
        }
        if settings.outputMode != .wav {
            // The MP3 is always encoded at 44.1 kHz, whatever the setting:
            // the settings panel says so under Sample Rate.
            rows.append(.init(name: "MP3", detail: "\(settings.mp3Bitrate) kbps · 44.1 kHz"))
        }
        return rows
    }
}
