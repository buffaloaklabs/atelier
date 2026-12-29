#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The window's shell in the palette (decision 413).
    @MainActor
    struct ShellTests {
        @Test func aSelectedRowsMarksTakeTheSelectionSecondaryColor() {
            for dark in [false, true] {
                let palette = StudioPalette.palette(dark: dark, increasedContrast: false)
                let selected = RoomRow.marks(isSelected: true, palette: palette)
                #expect(selected.badgeText == palette.selectionSecondaryText)
                #expect(selected.problem == palette.selectionSecondaryText)
                #expect(selected.secondaryText == palette.selectionSecondaryText)
                #expect(selected.badgeFill == nil)
                let plain = RoomRow.marks(isSelected: false, palette: palette)
                #expect(plain.badgeText == palette.secondaryText)
                #expect(plain.badgeFill == palette.border)
                #expect(plain.problem == palette.soft)
            }
        }

        @Test func theHeadingIsUppercased() {
            #expect(SectionHeading<EmptyView>.text("House") == "HOUSE")
        }

        @Test func aPillIsSolidUnderReduceTransparency() throws {
            let appearance = StudioAppearance(increasedContrast: false, reduceTransparency: true)
            let colors = StudioColors.resolve(colorScheme: .light, appearance: appearance)
            let pill = CanvasPill { Color.clear.frame(width: 80, height: 30) }
                .environment(\.studioAppearance, appearance)
                .environment(\.studioColors, colors)
                .background(Color.black)
            let renderer = ImageRenderer(content: pill)
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            let offset = (image.height / 2 * image.width + image.width / 2) * 4
            let card = colors.palette.card
            #expect(abs(Int(bytes[offset]) - card.red) <= 1)
            #expect(abs(Int(bytes[offset + 1]) - card.green) <= 1)
            #expect(abs(Int(bytes[offset + 2]) - card.blue) <= 1)
        }

        @Test func theScaleNoteFollowsTheGrid() {
            #expect(ScaleNote.text(.dotsAndPluses) == "1 dot = 1 ft")
            #expect(ScaleNote.text(.plusesOnly) == "1 plus = 4 ft")
            #expect(ScaleNote.text(BlueprintGrid.Marks.none) == nil)
            #expect(ScaleNote.text(nil) == nil)
        }

        @Test func repairIsProminentOnlyWhenInvalid() {
            #expect(StudioToolbar.repairStyle(isValid: false) == .prominent)
            #expect(StudioToolbar.repairStyle(isValid: true) == .plain)
            #expect(StudioToolbar.repairStyle(isValid: nil) == .plain)
        }

        @Test func theWindowIsTitledWithTheRoom() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            #expect(model.windowTitle == model.houseName)
            #expect(model.windowSubtitle == nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.windowTitle == "living-rect")
            #expect(model.windowSubtitle == "\(model.houseName) · 14′ 0″ × 16′ 0″")
        }

        /// Hiding the sidebar narrows its pane to nothing and showing it gives back its own widths, so the split keeps
        /// one pane throughout rather than adding one back (decision 416).
        @Test func theSidebarPaneStaysInTheSplit() throws {
            let shown = StudioWindow.sidebarWidth(showing: true)
            #expect(shown.minimum == 170 && shown.ideal == 236 && shown.maximum == 240)
            let hidden = StudioWindow.sidebarWidth(showing: false)
            #expect(hidden.minimum == 0 && hidden.ideal == 0 && hidden.maximum == 0)
            // An unreadable source fails the test rather than passing it.
            let source = try String(
                contentsOf: repoRoot.appending(path: "Sources/AtelierStudioUI/StudioWindow.swift"), encoding: .utf8)
            #expect(source.contains("StudioWindow.sidebarWidth(showing: model.showsSidebar)"))
            #expect(source.contains(".allowsHitTesting(model.showsSidebar)"))
            #expect(source.contains(".accessibilityHidden(!model.showsSidebar)"))
            #expect(!source.contains("if model.showsSidebar"))
        }

        /// The panes keep their widths when a mode swaps what they hold (decision 2083): with the divider never placed, the
        /// import mode squeezed the sidebar to its least and left it so.
        @Test func theSidebarKeepsItsWidthAcrossModes() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            let host = NSHostingView(rootView: StudioWindow(model: model))
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 1440, height: 900), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            func split(in view: NSView) -> NSSplitView? {
                (view as? NSSplitView) ?? view.subviews.lazy.compactMap(split).first
            }
            /// The panes' widths once they have stood still for a while.
            func widths() async throws -> [CGFloat] {
                var last: [CGFloat] = []
                for _ in 0..<40 {
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(100))
                    let now = split(in: host)?.arrangedSubviews.map(\.frame.width) ?? []
                    if now == last, now.count == 3 { return now }
                    last = now
                }
                return last
            }
            #expect(try await widths().first == 236)
            model.mode = .importing
            #expect(try await widths().first == 236)
            model.annotateRoom("living-rect")
            #expect(try await widths().first == 236)
            // The owner's own width is theirs, in every mode, and through hiding the sidebar.
            try #require(split(in: host)).setPosition(190, ofDividerAt: 0)
            #expect(try await widths().first == 190)
            model.mode = .edit
            #expect(try await widths().first == 190)
            model.showsSidebar = false
            #expect(try await widths().first == 0)
            model.showsSidebar = true
            #expect(try await widths().first == 190)
        }

        /// The least the panes take is what the smallest window has (decision 2083).
        @Test func thePanesFitTheSmallestWindow() {
            let dividers: CGFloat = 2
            #expect(
                StudioWindow.sidebarWidth(showing: true).minimum + StudioWindow.centerMinimumWidth
                    + StudioWindow.inspectorMinimumWidth + dividers <= StudioWindow.minimumSize.width)
        }
    }
#endif
