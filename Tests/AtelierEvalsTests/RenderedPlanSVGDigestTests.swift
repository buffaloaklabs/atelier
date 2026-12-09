import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

/// The plan an eval report shows, pinned by digest beside the PNG a model sees (`ModelImageDigestTests` in
/// `AtelierDesignerTests`), so the studio's blueprint look cannot move it (decision 405).
struct RenderedPlanSVGDigestTests {
    @Test(arguments: ModelImageCases.withLayouts)
    func evalSVGsAreUnchanged(_ imageCase: ModelImageCase) throws {
        let (room, loaded) = try imageCase.load()
        let layout = try #require(loaded)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let svg = RenderedPlanSVG().svg(room: room, layout: layout, report: report)
        let digest = ModelImageCases.digest(Data(svg.utf8))
        let key = "svg/\(imageCase.room)/\(imageCase.variant)"
        if ModelImageCases.updating {
            try ModelImageCases.record(digest, for: key)
            return
        }
        #expect(
            try ModelImageCases.recorded()[key] == digest,
            "\(key): the plan an eval report shows changed. \(ModelImageCases.mismatchMessage)")
    }
}
