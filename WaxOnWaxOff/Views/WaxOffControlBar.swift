import SwiftUI

/// WaxOff's adjustable stages, left to right in the order `DeliveryProcessor`
/// runs them: loudness normalization to the target, then the limiter whose
/// ceiling is the true-peak setting. The bar showed True Peak first until the
/// arrows went in, which would have drawn the chain backwards.
struct WaxOffControlBar: View {
    @Bindable var viewModel: DeliveryViewModel

    var body: some View {
        SignalChainBar {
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
        }
    }
}
