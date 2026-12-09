import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

struct RenderedPlanSVGTests {
    @Test func drawsTheLayoutAndItsFailuresInTheLightTheme() throws {
        let room = try fixtures.room("living-rect")
        let layout = try fixtures.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let svg = RenderedPlanSVG().svg(room: room, layout: layout, report: report)
        #expect(svg.hasPrefix("<svg") || svg.hasPrefix("<?xml"))
        #expect(svg.contains(SVGPlanWriter.rootClass))
        // Light only: the report page is read in either appearance and the plan must not switch with it.
        #expect(!svg.contains("prefers-color-scheme"))
        for item in layout.items where item.mount == .floor {
            #expect(svg.contains(item.id), "\(item.id)")
        }
        #expect(svg.contains("Door swing clear"))
    }

    /// The plan an eval report shows stays in the classic look (decision 405).
    @Test func evalPlansUseTheClassicLook() {
        #expect(RenderedPlanSVG().options.look == .classic)
    }
}
