#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The views take their colors and headings from the palette (decision 415).
    @MainActor
    struct ChromeSourceTests {
        private static var sources: [(name: String, text: String)] {
            let directory = repoRoot.appending(path: "Sources/AtelierStudioUI")
            let names =
                (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false)))
                ?? []
            return names.filter { $0.hasSuffix(".swift") }.sorted().compactMap { name in
                (try? String(contentsOf: directory.appending(path: name), encoding: .utf8)).map { (name, $0) }
            }
        }

        @Test func noViewNamesASystemStatusColor() throws {
            let sources = ChromeSourceTests.sources
            #expect(sources.count > 20)
            // `Color.red` or a bare `.red` (not a property such as `color.red`), and the system accent.
            let pattern = try NSRegularExpression(
                pattern:
                    #"Color\.(red|orange|green|yellow)\b|(?<![\w)\]])\.(red|orange|green|yellow)\b|accentColor|systemOrange|systemRed"#
            )
            for (name, text) in sources {
                for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                    let line = String(line)
                    let range = NSRange(line.startIndex..., in: line)
                    if pattern.firstMatch(in: line, range: range) != nil {
                        Issue.record("\(name):\(index + 1) names a system status color: \(line)")
                    }
                }
            }
        }

        /// A bare tap gesture gives a row no keyboard, no button trait and no action for VoiceOver: rows use `rowButton`
        /// (decision 1646). The files listed have a tap for a reason of their own.
        @Test func rowsAreButtonsNotTapGestures() {
            let allowed: [String: Int] = [
                // The modifier itself: with and without a double click.
                "RowButton.swift": 3,
                // Where on a picture the click fell.
                "AnnotationCanvas.swift": 1, "ListingPromptArea.swift": 1,
                // The row carries its own focus, key and action (decision 610).
                "WaitingListingsSection.swift": 1,
                // Shortcuts to what a menu, a header or a button beside them does: File > Rename House…, Edit Piece…, the
                // rule's name and the column's header, and the row's own buttons.
                "Sidebar.swift": 1, "PiecesSection.swift": 1, "CompareAllView.swift": 4, "ProductRow.swift": 1,
            ]
            for (name, text) in ChromeSourceTests.sources {
                let count = text.components(separatedBy: ".onTapGesture").count - 1
                #expect(count == allowed[name, default: 0], "\(name) has \(count) tap gestures")
            }
        }

        @Test func noViewWritesItsOwnSectionHeading() {
            for (name, text) in ChromeSourceTests.sources where name != "SectionHeading.swift" {
                #expect(!text.contains(".font(.caption2.weight(.semibold))"), "\(name) writes its own heading")
            }
        }

        private func pixels(_ image: CGImage) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return bytes
        }

        private func count(_ color: PlanTheme.Color, in bytes: [UInt8]) -> Int {
            stride(from: 0, to: bytes.count, by: 4).filter { offset in
                abs(Int(bytes[offset]) - color.red) + abs(Int(bytes[offset + 1]) - color.green)
                    + abs(Int(bytes[offset + 2]) - color.blue) <= 6
            }.count
        }

        @Test func aStripCardCarriesItsRing() throws {
            let colors = StudioColors.resolve(
                colorScheme: .light, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
            let entry = StudioModel.VariantEntry(
                id: "chair-in-door-swing", softScore: 0.82, plainScore: 0.82, isValid: false, profileID: nil,
                problem: nil, counts: FindingCounts(passing: 3, soft: 0, hard: 3))
            let card = LayoutCard(
                width: 140, variant: entry, name: entry.id, thumbnail: nil, isActive: false, isReference: false
            )
            .environment(\.studioColors, colors)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            let bytes = try pixels(try #require(renderer.cgImage))
            // The ring's hard half: a few dozen pixels at 2x, besides the INVALID badge's thin outline and text.
            #expect(count(colors.palette.ringHard, in: bytes) > 20)
            #expect(count(colors.palette.ringPass, in: bytes) > 20)
        }

        @Test func theImportCanvasMarksUseTheImportTokens() {
            for dark in [false, true] {
                let palette = StudioPalette.palette(dark: dark, increasedContrast: false)
                #expect(MarksLayer.token(.annotated, palette: palette) == palette.done)
                #expect(MarksLayer.token(.unconfirmed, palette: palette) == palette.soft)
                #expect(MarksLayer.token(.problem, palette: palette) == palette.problem)
                #expect(MarksLayer.token(.open, palette: palette) == palette.accent)
                #expect(MarksLayer.token(.detected, palette: palette) == nil)
            }
        }
    }
#endif
