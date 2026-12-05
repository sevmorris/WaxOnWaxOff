import SwiftUI

/// Pill-style toggle switch. When `tinted` is true the track glows accent-orange when on;
/// when false the track stays neutral and only the thumb position conveys state.
struct ToggleSwitch: View {
    @Binding var isOn: Bool
    var size: CGFloat = 22
    var tinted: Bool = true

    private var trackWidth: CGFloat { size * 1.85 }
    private var thumbSize: CGFloat { size - 4 }
    private var thumbOffset: CGFloat { (trackWidth - thumbSize) / 2 - 2 }

    var body: some View {
        ZStack {
            Capsule()
                .fill(trackFill)
                .overlay(
                    Capsule()
                        .stroke(Color.primary.opacity(0.18), lineWidth: 0.5)
                )
                .shadow(
                    color: tinted && isOn ? Color.brandAccent.opacity(0.6) : .clear,
                    radius: tinted && isOn ? 4 : 0
                )

            Circle()
                .fill(Color.white)
                .frame(width: thumbSize, height: thumbSize)
                .shadow(color: .black.opacity(0.35), radius: 1, x: 0, y: 0.5)
                .offset(x: isOn ? thumbOffset : -thumbOffset)
        }
        .frame(width: trackWidth, height: size)
        .contentShape(Capsule())
        .onTapGesture {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                isOn.toggle()
            }
        }
    }

    private var trackFill: AnyShapeStyle {
        if tinted && isOn {
            return AnyShapeStyle(Color.brandAccent)
        }
        return AnyShapeStyle(Color.primary.opacity(0.18))
    }
}

#Preview {
    @Previewable @State var on = false

    VStack(spacing: 24) {
        ToggleSwitch(isOn: $on)
        ToggleSwitch(isOn: $on, size: 18)
    }
    .padding(40)
}
