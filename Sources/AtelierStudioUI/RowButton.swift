#if os(macOS)
    import SwiftUI

    /// A row, card or table cell that acts as a button (decision 1646): a click, Return or Space while it has the
    /// keyboard, and VoiceOver's press all run `action`. It takes the keyboard as a button does, by Tab with Keyboard
    /// Navigation on in System Settings and never by a click, so a click on a card leaves the plan's keys where they
    /// were. VoiceOver reads its texts together, or `label` in their place, and says when it is the one selected.
    struct RowButton: ViewModifier {
        let isSelected: Bool
        var label: String?
        /// A double click, which VoiceOver is offered as an action of that name.
        var doubleClick: (name: String, action: () -> Void)?
        let action: () -> Void

        func body(content: Content) -> some View {
            content
                .contentShape(Rectangle())
                .modifier(Clicks(doubleClick: doubleClick?.action, action: action))
                .focusable(interactions: .activate)
                .onKeyPress(keys: [.return, .space]) { _ in
                    action()
                    return .handled
                }
                .modifier(Element(label: label))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, action)
                .modifier(NamedAction(doubleClick: doubleClick))
        }

        private struct Clicks: ViewModifier {
            let doubleClick: (() -> Void)?
            let action: () -> Void

            func body(content: Content) -> some View {
                if let doubleClick {
                    content.onTapGesture(count: 2, perform: doubleClick).onTapGesture(perform: action)
                } else {
                    content.onTapGesture(perform: action)
                }
            }
        }

        private struct Element: ViewModifier {
            let label: String?

            func body(content: Content) -> some View {
                if let label {
                    content.accessibilityElement(children: .ignore).accessibilityLabel(label)
                } else {
                    content.accessibilityElement(children: .combine)
                }
            }
        }

        private struct NamedAction: ViewModifier {
            let doubleClick: (name: String, action: () -> Void)?

            func body(content: Content) -> some View {
                if let doubleClick {
                    content.accessibilityAction(named: doubleClick.name, doubleClick.action)
                } else {
                    content
                }
            }
        }
    }

    extension View {
        /// Makes the row a button (`RowButton`).
        func rowButton(
            isSelected: Bool = false, label: String? = nil, doubleClick: (name: String, action: () -> Void)? = nil,
            action: @escaping () -> Void
        ) -> some View {
            modifier(RowButton(isSelected: isSelected, label: label, doubleClick: doubleClick, action: action))
        }
    }
#endif
