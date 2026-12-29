#if os(macOS)
    import SwiftUI

    /// A sheet whose buttons are always on screen (decision 1889): as tall as its content where the window has room, and
    /// in a shorter window the content scrolls over the buttons, which stay under it.
    ///
    /// `beside` stays put left of the content while it scrolls, as a plan does beside the fields that draw on it, and
    /// `leading` holds a button at the row's other end (decision 1910).
    struct FittedSheet<Beside: View, Content: View, Buttons: View, Leading: View>: View {
        private let beside: Beside
        private let content: Content
        private let buttons: Buttons
        private let leading: Leading
        @Environment(\.sheetRoom) private var room

        init(
            @ViewBuilder beside: () -> Beside = { EmptyView() }, @ViewBuilder content: () -> Content,
            @ViewBuilder buttons: () -> Buttons, @ViewBuilder leading: () -> Leading = { EmptyView() }
        ) {
            self.beside = beside()
            self.content = content()
            self.buttons = buttons()
            self.leading = leading()
        }

        /// What the padding, the line and a row of buttons take of the sheet's height.
        private static var chrome: CGFloat { 113 }
        /// The least the content is given, however short the window.
        private static var leastContent: CGFloat { 160 }
        /// What the scrolling area reaches past the content on each side, so a field at its edge keeps its border and its
        /// focus ring (decision 2078).
        private static var edge: CGFloat { 4 }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 20) {
                    beside
                    ScrollView {
                        content.frame(maxWidth: .infinity, alignment: .leading).padding(Self.edge)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: max(Self.leastContent, room - Self.chrome) + 2 * Self.edge)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(-Self.edge)
                }
                // Where the content ends, or is cut off to scroll.
                Divider()
                HStack {
                    leading
                    Spacer()
                    buttons
                }
            }
            .padding(20)
        }
    }

    extension View {
        /// The height of a sheet that scrolls a list of its own between its title and its buttons: `height`, or what the
        /// window has room for (decision 1910). `others` is what stands under the view in the same sheet.
        func sheetHeight(_ height: CGFloat, others: CGFloat = 0) -> some View {
            modifier(SheetHeight(height: height, others: others))
        }
    }

    private struct SheetHeight: ViewModifier {
        let height: CGFloat
        let others: CGFloat
        @Environment(\.sheetRoom) private var room

        func body(content: Content) -> some View {
            // The least keeps a title, a few lines and the buttons, however short the window.
            content.frame(height: min(height, max(300, room - 26) - others))
        }
    }

    extension EnvironmentValues {
        /// How tall a sheet may be: the window's height under its toolbar.
        @Entry var sheetRoom: CGFloat = .infinity
    }
#endif
