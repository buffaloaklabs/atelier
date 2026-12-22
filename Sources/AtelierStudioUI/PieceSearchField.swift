#if os(macOS)
    import AppKit
    import SwiftUI

    /// The search field at the top of PIECES (decision 1416): the system's own, so its clear button and Escape work as
    /// everywhere, telling each change as it is typed.
    struct PieceSearchField: NSViewRepresentable {
        @Binding var text: String

        func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

        func makeNSView(context: Context) -> NSSearchField {
            let field = Field()
            field.controlSize = .small
            field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
            field.placeholderString = "Search pieces"
            field.setAccessibilityLabel("Search pieces")
            field.sendsSearchStringImmediately = true
            field.delegate = context.coordinator
            // The clear button and Escape send the action; typing also tells the delegate.
            field.target = context.coordinator
            field.action = #selector(Coordinator.changed(_:))
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            return field
        }

        func updateNSView(_ field: NSSearchField, context: Context) {
            context.coordinator.text = $text
            if field.stringValue != text { field.stringValue = text }
        }

        /// A search field a new window does not start typing in: with nothing focused yet, AppKit would give the
        /// keyboard to the window's first field. A click always reaches it, and Tab does from another field.
        final class Field: NSSearchField {
            override var canBecomeKeyView: Bool {
                guard let window, window.firstResponder !== window else { return false }
                return super.canBecomeKeyView
            }
        }

        @MainActor
        final class Coordinator: NSObject, NSSearchFieldDelegate {
            var text: Binding<String>

            init(text: Binding<String>) { self.text = text }

            @objc func changed(_ field: NSSearchField) { set(field.stringValue) }

            func controlTextDidChange(_ notification: Notification) {
                guard let field = notification.object as? NSSearchField else { return }
                set(field.stringValue)
            }

            private func set(_ value: String) {
                if text.wrappedValue != value { text.wrappedValue = value }
            }
        }
    }
#endif
