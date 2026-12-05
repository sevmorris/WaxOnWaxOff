import SwiftUI

/// The processing controls along the bottom of the window, drawn as the signal
/// flows: one card per stage, in the order the chain runs them, and an arrow
/// from each stage to the next.
///
/// WaxOn and WaxOff both build their bars from these pieces, which also keeps
/// the bar the same height in both modes. It used to differ by 12 pt, so the
/// middle of the window moved every time the mode changed.
///
/// The order is a claim about the audio, so it has to match the filter chains:
/// WaxOn's is `AudioProcessor`'s (high-pass, phase rotation, leveling,
/// loudness), and WaxOff's is `DeliveryProcessor`'s (loudness normalization,
/// then the true-peak limiter).
enum SignalChain {
    /// Every cell shares one grid, so the labels, the controls and the
    /// captions each sit on one line across the bar, whatever a cell holds.
    /// The cells used to centre their own content, so an 80 pt knob pushed its
    /// label far above the labels over the switches.
    static let cellWidth: CGFloat = 150
    /// Two lines of `AppFont.sectionLabel`. A one-line label sits on the
    /// bottom line, so every label shares a baseline.
    static let labelHeight: CGFloat = 28
    /// The knob's size. A switch is centred in the same height, so switches,
    /// knob centres and arrows all meet on one line.
    static let controlHeight: CGFloat = 80
    /// Three lines of caption.
    static let footerHeight: CGFloat = 48
    static let rowGap: CGFloat = 8
    static let cardPadding: CGFloat = 10
    static let cardCornerRadius: CGFloat = 10
    static let arrowWidth: CGFloat = 30

    static var cellHeight: CGFloat {
        labelHeight + rowGap + controlHeight + rowGap + footerHeight
    }

    static var cardHeight: CGFloat { cellHeight + 2 * cardPadding }

    /// Where the control row's centre line falls inside a card, measured from
    /// the card's top. The arrows run along it.
    static var flowLineY: CGFloat {
        cardPadding + labelHeight + rowGap + controlHeight / 2
    }
}

/// The bar itself: the stages and arrows, centred, on the window's material.
struct SignalChainBar<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Spacer(minLength: 0)
            content
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.brandAccent.opacity(0.35))
                .frame(height: 1)
        }
    }
}

/// One processing stage: a card around its cells.
///
/// The border takes the accent colour while the stage is on and turns neutral
/// when it is bypassed, so the bar shows at a glance which stages the signal
/// goes through. A stage's knob is inside its card, next to its switch, rather
/// than in a column of its own.
struct SignalChainStage<Content: View>: View {
    var isActive: Bool = true
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SignalChain.cardCornerRadius)
        HStack(alignment: .top, spacing: 0) {
            content
        }
        .padding(.vertical, SignalChain.cardPadding)
        .frame(height: SignalChain.cardHeight)
        .background(shape.fill(Color.primary.opacity(0.04)))
        .overlay(
            shape.strokeBorder(
                isActive ? Color.brandAccent.opacity(0.5) : Color.primary.opacity(0.1),
                lineWidth: 1
            )
        )
        .animation(.easeInOut(duration: 0.2), value: isActive)
    }
}

/// The arrow from one stage to the next, on the line through the controls.
/// It is decoration: VoiceOver reads the stages in order without it.
struct SignalFlowArrow: View {
    var body: some View {
        // Read outside the renderer, which runs as a function value: the
        // project's default actor isolation is MainActor, and these are not
        // worth making nonisolated for one closure.
        let y = SignalChain.flowLineY
        let color = Color.brandAccent.opacity(0.7)
        Canvas { context, size in
            let inset: CGFloat = 4
            let headLength: CGFloat = 7
            let headHalfHeight: CGFloat = 4.5
            let tipX = size.width - inset

            var shaft = Path()
            shaft.move(to: CGPoint(x: inset, y: y))
            shaft.addLine(to: CGPoint(x: tipX - headLength + 1, y: y))
            context.stroke(
                shaft,
                with: .color(color),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
            )

            var head = Path()
            head.move(to: CGPoint(x: tipX, y: y))
            head.addLine(to: CGPoint(x: tipX - headLength, y: y - headHalfHeight))
            head.addLine(to: CGPoint(x: tipX - headLength, y: y + headHalfHeight))
            head.closeSubpath()
            context.fill(head, with: .color(color))
        }
        .frame(width: SignalChain.arrowWidth, height: SignalChain.cardHeight)
        .accessibilityHidden(true)
    }
}

/// A stage that is either on or bypassed: its label, its switch and a short
/// caption.
struct SignalChainSwitchCell: View {
    /// May hold a line break, for a two-line label.
    let label: String
    let caption: String
    let help: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(spacing: SignalChain.rowGap) {
            SignalChainLabel(text: label)

            ToggleSwitch(isOn: $isOn, size: 18)
                .frame(height: SignalChain.controlHeight)

            Text(caption)
                .font(AppFont.value)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: .infinity)
                .frame(height: SignalChain.footerHeight, alignment: .top)
        }
        .padding(.horizontal, 12)
        .frame(width: SignalChain.cellWidth, height: SignalChain.cellHeight)
        .help(help)
    }
}

/// A stage's knob: its label, the knob, the value it is set to and an
/// optional caption.
struct SignalChainKnobCell: View {
    let label: String
    let valueLabel: String
    var caption: String = ""
    @Binding var value: Double
    let step: Double
    var enabled: Bool = true
    let help: String

    var body: some View {
        VStack(spacing: SignalChain.rowGap) {
            SignalChainLabel(text: label)

            RotaryKnobView(
                value: $value,
                size: SignalChain.controlHeight,
                step: step,
                accessibilityLabel: label.replacingOccurrences(of: "\n", with: " "),
                accessibilityValueText: valueLabel
            )
            .disabled(!enabled)
            // Dim the knob itself, not just its label and value below. A
            // full-colour knob in a 150 pt slot reads as an active control
            // even when its stage is off, which is most of the time for
            // Dynamic Leveling. Grey as well as faint: dimming alone turned
            // the orange knob brown, which reads as a different control
            // rather than one that is off.
            .saturation(enabled ? 1 : 0)
            .opacity(enabled ? 1 : 0.35)

            VStack(spacing: 4) {
                Text(valueLabel)
                    .font(AppFont.valueMono)
                    .foregroundStyle(.secondary)
                if !caption.isEmpty {
                    Text(caption)
                        .font(AppFont.value)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                }
            }
            .opacity(enabled ? 1 : 0.35)
            .frame(maxWidth: .infinity)
            .frame(height: SignalChain.footerHeight, alignment: .top)
        }
        .padding(.horizontal, 12)
        .frame(width: SignalChain.cellWidth, height: SignalChain.cellHeight)
        .help(help)
    }
}

/// The ALL-CAPS label over a cell, on the bottom of its two-line slot.
private struct SignalChainLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(AppFont.sectionLabel)
            .foregroundStyle(.secondary)
            .kerning(0.4)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .frame(maxWidth: .infinity)
            .frame(height: SignalChain.labelHeight, alignment: .bottom)
    }
}

#Preview {
    @Previewable @State var on = true
    @Previewable @State var off = false
    @Previewable @State var amount = 0.5

    SignalChainBar {
        SignalChainStage(isActive: on) {
            SignalChainSwitchCell(label: "HIGH\nPASS", caption: "80 Hz — removes rumble & proximity", help: "", isOn: $on)
        }
        SignalFlowArrow()
        SignalChainStage(isActive: off) {
            SignalChainSwitchCell(label: "DYNAMIC\nLEVELING", caption: "Panels & live Q&As", help: "", isOn: $off)
            SignalChainKnobCell(label: "STRENGTH", valueLabel: "Medium", value: $amount, step: 0.125, enabled: off, help: "")
        }
    }
    .frame(width: 900)
}
