import AppKit
import SwiftUI

/// The divider between the file list and the waveform, which drags to resize
/// the list.
///
/// It draws the same 1 pt hairline as the divider before the settings panel.
/// It used to be a 4 pt grey bar, four times as heavy as every other divider
/// in the window, because the bar was also the thing to grab. The grab area is
/// now a wider clear strip around the line, so the line can be thin without
/// being hard to hit.
struct PaneResizeHandle: View {
    @Binding var width: CGFloat
    var range: ClosedRange<CGFloat> = 150...600

    /// Wide enough to grab without aiming; the line sits in its middle.
    private static let grabWidth: CGFloat = 7

    var body: some View {
        Color.clear
            .frame(width: Self.grabWidth)
            .overlay {
                Rectangle()
                    .fill(Color.primary.opacity(0.15))
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .onHover { hovering in
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                // The translation is measured in the handle's own coordinate
                // space, which moves with the handle as the list resizes, so
                // each change is the distance since the last one.
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        let newWidth = width + value.translation.width
                        width = max(range.lowerBound, min(newWidth, range.upperBound))
                    }
            )
            .accessibilityHidden(true)
    }
}
