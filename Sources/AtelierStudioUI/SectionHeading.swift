#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A section's heading in the board's style (decision 413): 11 pt semibold, 0.44 pt tracking, uppercase, in the
    /// palette's secondary text, with an optional control on its right.
    struct SectionHeading<Trailing: View>: View {
        let title: String
        let trailing: Trailing

        @Environment(\.studioColors) private var colors

        init(_ title: String, @ViewBuilder trailing: () -> Trailing) {
            self.title = title
            self.trailing = trailing()
        }

        /// The heading's words as drawn.
        static func text(_ title: String) -> String { title.uppercased() }

        var body: some View {
            HStack(spacing: 6) {
                Text(SectionHeading.text(title))
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.44)
                    .foregroundStyle(colors.secondaryText)
                Spacer(minLength: 4)
                trailing
            }
            .accessibilityAddTraits(.isHeader)
        }
    }

    extension SectionHeading where Trailing == EmptyView {
        init(_ title: String) {
            self.init(title) { EmptyView() }
        }
    }

    /// A card: the palette's card fill with a 1 pt border, radius 9.
    struct Card<Content: View>: View {
        let padding: CGFloat
        let content: Content

        @Environment(\.studioColors) private var colors

        init(padding: CGFloat = 10, @ViewBuilder content: () -> Content) {
            self.padding = padding
            self.content = content()
        }

        var body: some View {
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(colors.border, lineWidth: 1))
        }
    }

    /// A button in a sheet that deletes or gives up something for good. Its role alone colors it only in an alert, not in a
    /// sheet, so its words are red while it can be pressed (decision 2088).
    struct DestructiveButton: View {
        let words: String
        let action: () -> Void

        init(_ words: String, action: @escaping () -> Void) {
            self.words = words
            self.action = action
        }

        var body: some View {
            Button(role: .destructive, action: action) { Words(words: words) }
        }

        /// The words, which read whether the button around them is off.
        private struct Words: View {
            let words: String
            @Environment(\.studioColors) private var colors
            @Environment(\.isEnabled) private var isEnabled

            var body: some View {
                if isEnabled {
                    Text(words).foregroundStyle(colors.hard)
                } else {
                    Text(words)
                }
            }
        }
    }

    /// A pill floating over the canvas (ruling 7): a material, or the solid card color under Reduce Transparency.
    struct CanvasPill<Content: View>: View {
        let content: Content

        @Environment(\.studioColors) private var colors
        @Environment(\.studioAppearance) private var appearance

        init(@ViewBuilder content: () -> Content) {
            self.content = content()
        }

        var body: some View {
            // A capsule's own continuous corners leave a tick beyond each end of its border (decision 2086).
            let shape = Capsule(style: .circular)
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background {
                    if appearance.reduceTransparency {
                        shape.fill(colors.card)
                    } else {
                        shape.fill(.regularMaterial)
                    }
                }
                .overlay(shape.strokeBorder(colors.border, lineWidth: 1))
        }
    }
#endif
