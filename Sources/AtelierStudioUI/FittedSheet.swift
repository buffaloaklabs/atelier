#if os(macOS)
    import SwiftUI

    /// A sheet whose buttons are always on screen (decision 1889): as tall as its content where the window has room, and
    /// in a shorter window the content scrolls over the buttons, which stay under it.
    struct FittedSheet<Content: View, Buttons: View>: View {
        @ViewBuilder let content: Content
        @ViewBuilder let buttons: Buttons
        @Environment(\.sheetRoom) private var room

        /// What the padding, the line and a row of buttons take of the sheet's height.
        private static var chrome: CGFloat { 113 }
        /// The least the content is given, however short the window.
        private static var leastContent: CGFloat { 160 }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                ScrollView {
                    content.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: max(Self.leastContent, room - Self.chrome))
                .fixedSize(horizontal: false, vertical: true)
                // Where the content ends, or is cut off to scroll.
                Divider()
                HStack {
                    Spacer()
                    buttons
                }
            }
            .padding(20)
        }
    }

    extension EnvironmentValues {
        /// How tall a sheet may be: the window's height under its toolbar.
        @Entry var sheetRoom: CGFloat = .infinity
    }
#endif
