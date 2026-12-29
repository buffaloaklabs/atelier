#if os(macOS)
    import AppKit
    import AtelierStudio
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// What a few small pieces of the window look like, read from their layers and pixels (decisions 2086 to 2088).
    @MainActor
    struct SheetAndPillColorTests {
        private static let light = StudioColors.resolve(
            colorScheme: .light, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
        private static let dark = StudioColors.resolve(
            colorScheme: .dark, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))

        private func window(_ view: some View, size: CGSize) -> NSWindow {
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.contentView?.layoutSubtreeIfNeeded()
            window.display()
            return window
        }

        /// A border's continuous corners leave a tick beyond each end of a capsule.
        @Test func aPillsBorderHasRoundEnds() throws {
            let window = window(CanvasPill { Text("EDITING good") }.padding(20), size: CGSize(width: 200, height: 80))
            func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
            let borders = layers(try #require(window.contentView?.layer)).filter { $0.borderWidth > 0 }
            // A machine with no screen may draw no layers.
            if NSScreen.screens.isEmpty, borders.isEmpty { return }
            #expect(!borders.isEmpty)
            #expect(borders.allSatisfy { $0.cornerCurve == .circular })
        }

        /// With no model drawn the box is the window's own card; the light gray is for a drawn model, which has it too.
        @Test func anEmptyModelBoxFollowsTheAppearance() {
            for colors in [Self.light, Self.dark] {
                #expect(PieceSheet.modelBackdrop(isDrawn: false, colors) == colors.card)
                #expect(PieceSheet.modelBackdrop(isDrawn: true, colors) == Color(white: 0.93))
            }
        }
    }
#endif
