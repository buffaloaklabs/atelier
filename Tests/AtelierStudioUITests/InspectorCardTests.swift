#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The inspector's cards (decision 414).
    @MainActor
    struct InspectorCardTests {
        private func delta(_ before: Double, _ after: Double) throws -> ReportDelta {
            let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            var delta = ReportDelta(before: report, after: report)
            delta.scoreBefore = before
            delta.scoreAfter = after
            return delta
        }

        @Test func theChangeLineSaysWhereTheScoreCameFrom() throws {
            #expect(
                InspectorText.changeLine(try delta(0.81, 0.77))
                    == InspectorText.ChangeLine(text: "from 0.81", trend: .fell))
            #expect(InspectorText.changeLine(try delta(0.70, 0.77))?.trend == .rose)
            #expect(InspectorText.changeLine(try delta(0.77, 0.77))?.trend == .unchanged)
            #expect(InspectorText.changeLine(nil) == nil)
        }

        @Test func theCountsLeaveOutZeroKinds() {
            #expect(InspectorText.counts(FindingCounts(passing: 64, soft: 0, hard: 0)) == ["64 passing"])
            #expect(
                InspectorText.counts(FindingCounts(passing: 64, soft: 2, hard: 1)) == [
                    "1 hard", "2 soft", "64 passing",
                ])
        }

        @Test func thePassingFoldSaysUnchangedAfterAnEdit() {
            #expect(InspectorText.passingFold(count: 64, afterEdit: false) == "64 passing")
            #expect(InspectorText.passingFold(count: 62, afterEdit: true) == "62 passing, unchanged")
        }

        @Test func theBannerSentenceIsKept() throws {
            let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            #expect(InspectorText.invalidBanner(report) == "Invalid: Door swing clear, reach into the swing 0′ 5½″")
        }

        @Test func aRulesFindingsShareOneCard() {
            let finding = RuleFinding(
                ruleID: "primaryWalkway", status: .fail, severity: .soft(weight: 3), itemIDs: [], openingIDs: [],
                featureIDs: [], measurements: [], score: 0, message: "", overlays: [])
            let change = ReportDelta.FindingChange(change: .unchanged, before: finding, after: finding)
            let lines = [
                InspectorText.FindingLine(change: change, namesRule: true),
                InspectorText.FindingLine(change: change, namesRule: false),
                InspectorText.FindingLine(change: change, namesRule: true),
            ]
            #expect(FindingCard.cards(lines).map(\.count) == [2, 1])
            #expect(FindingCard.trailing(finding) == "Soft · 0.00")
        }

        @Test func theInspectorRendersInBothSchemes() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            for scheme in [ColorScheme.light, .dark] {
                let colors = StudioColors.resolve(
                    colorScheme: scheme,
                    appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
                let view = Inspector(model: model)
                    .environment(\.colorScheme, scheme)
                    .environment(\.studioColors, colors)
                    .frame(width: 296, height: 900)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 1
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
                let card = colors.palette.card
                var cardPixels = 0
                var distinct = Set<Int>()
                for offset in stride(from: 0, to: bytes.count, by: 4) {
                    let (r, g, b) = (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
                    distinct.insert((r << 16) | (g << 8) | b)
                    if abs(r - card.red) <= 1 && abs(g - card.green) <= 1 && abs(b - card.blue) <= 1 { cardPixels += 1 }
                }
                #expect(distinct.count > 20, "\(scheme): blank")
                #expect(cardPixels > 2000, "\(scheme): \(cardPixels) card pixels")
            }
        }
    }
#endif
