import Foundation
import Testing

@testable import AtelierCore

/// `PlanOptions.textScale` (decision 420): the text placed on the plan, and the gaps and boxes measured from it, scale
/// together; at 1 every scene is what it was.
struct PlanTextScaleTests {
    /// Options like the studio canvas's: no title, legend or rulers, whose sizes the text scale leaves alone.
    static func options(textScale: Double, look: PlanOptions.Look = .blueprint) -> PlanOptions {
        PlanOptions(
            showCoordinateTicks: false, pixelsPerMeter: 65, margin: 1.7, showTitle: false, showLegend: false,
            look: look, textScale: textScale)
    }

    /// The sizes of the text placed on the plan: every text but the scale bar's and the axis marker's, which keep
    /// theirs.
    static func fontSizes(_ scene: PlanScene) -> [Double] {
        scene.elements.compactMap { element -> Double? in
            guard element.style != .scaleBar, element.style != .axis else { return nil }
            switch element.shape {
            case .text(_, _, _, let fontSize, _), .verticalText(_, _, _, let fontSize, _): return fontSize
            default: return nil
            }
        }
    }

    @Test(arguments: PlanOptions.Look.allCases)
    func aTextScaleOfOneChangesNothing(_ look: PlanOptions.Look) throws {
        let catalog = try FixtureCatalog()
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let explicit = Self.options(textScale: 1, look: look)
        let unscaled = PlanSceneBuilder.build(
            room: room, layout: layout, report: report,
            options: PlanOptions(
                showCoordinateTicks: false, pixelsPerMeter: 65, margin: 1.7, showTitle: false, showLegend: false,
                look: look))
        let scaled = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: explicit)
        #expect(unscaled == scaled)
        #expect(SVGPlanWriter.svg(unscaled) == SVGPlanWriter.svg(scaled))
    }

    @Test(arguments: [0.5, 1.6])
    func everyPlacedTextIsDrawnAtAScaledSize(_ textScale: Double) throws {
        let catalog = try FixtureCatalog()
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let scene = PlanSceneBuilder.build(
            room: room, layout: layout, report: report, options: Self.options(textScale: textScale))
        #expect(scene.textScale == textScale)
        // The look's label sizes, and the width labels' 9 and 8, all at the text scale.
        let allowed = (PlanOptions.labelSizes(for: .blueprint) + [9, 8]).map { $0 * textScale }
        let sizes = Self.fontSizes(scene)
        #expect(!sizes.isEmpty)
        for size in sizes {
            #expect(allowed.contains { abs($0 - size) < 1e-9 }, "\(size) at \(textScale)")
        }
    }

    /// Text scales a canvas takes for these rooms in panes from a small window to a large one. Text much larger than
    /// usual against the room does not always fit: at 1.4 the office's radiator label has no clean spot.
    @Test(arguments: [0.45, 0.6, 1.0])
    func theLabelsArePlacedCleanlyAtTheScaledSize(_ textScale: Double) throws {
        let catalog = try FixtureCatalog()
        for (roomName, variant) in [("office-small", "good"), ("living-rect", "good"), ("living-dining-open", "good")] {
            let room = try catalog.room(roomName)
            let layout = try catalog.layout(room: roomName, variant: variant)
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let scene = PlanSceneBuilder.build(
                room: room, layout: layout, report: report, options: Self.options(textScale: textScale))
            #expect(scene.unplacedLabels.isEmpty, "\(roomName)/\(variant) at \(textScale): \(scene.unplacedLabels)")
        }
    }

    @Test func theHaloWidensWithTheText() {
        let theme = PlanTheme.blueprintLight
        #expect(theme.scalingTextHalo(by: 1).textHalo == theme.textHalo)
        #expect(theme.scalingTextHalo(by: 0.5).textHalo == theme.textHalo * 0.5)
    }
}
