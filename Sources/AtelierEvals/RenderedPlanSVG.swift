import AtelierCore
import AtelierDesigner
import Foundation

/// The plan on a report card, drawn by Core's renderer with the layout's rule report: failing clearances, and hard and
/// soft failures drawn apart. Always the light theme, so a plan does not change with the viewer's appearance setting.
/// It draws the items a model is shown (`ClosetItemsNote`, decision 1317), and nothing of a finding about another; the
/// verdict and score under the title are the whole layout's.
public struct RenderedPlanSVG: PlanSVGProviding {
    public var options: PlanOptions

    public init(options: PlanOptions = PlanOptions(theme: .light)) {
        self.options = options
    }

    public func svg(room: Room, layout: Layout, report: RuleReport) -> String {
        SVGPlanWriter.svg(
            PlanSceneBuilder.build(
                room: room, layout: ClosetItemsNote.shown(layout, in: room).layout,
                report: ClosetItemsNote.drawn(report, of: layout, in: room), options: options))
    }
}
