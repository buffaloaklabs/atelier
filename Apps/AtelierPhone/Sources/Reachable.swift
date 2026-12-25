import SwiftUI

extension View {
    /// What a pinch and a double tap do, for VoiceOver, Switch Control and an iPad's keyboard: ⌘+, ⌘− and ⌘0 (decision
    /// 1712). `zoom` takes whether to come closer.
    func reachable(zoom: @escaping (Bool) -> Void, fit: @escaping () -> Void) -> some View {
        accessibilityZoomAction { zoom($0.direction == .zoomIn) }
            .accessibilityAction(named: "Fit the Room", fit)
            .background {
                Group {
                    Button("Zoom In") { zoom(true) }.keyboardShortcut("+", modifiers: .command)
                    // The key as it is without Shift.
                    Button("Zoom In") { zoom(true) }.keyboardShortcut("=", modifiers: .command)
                    Button("Zoom Out") { zoom(false) }.keyboardShortcut("-", modifiers: .command)
                    Button("Fit the Room", action: fit).keyboardShortcut("0", modifiers: .command)
                }
                .opacity(0)
                .accessibilityHidden(true)
            }
    }
}
