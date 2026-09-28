import AtelierCore
import Foundation

/// The plan on a report card, drawn by Core's renderer with the layout's rule report: failing clearances, and hard and
/// soft failures drawn apart. Always the light theme, so a plan does not change with the viewer's appearance setting.
public struct RenderedPlanSVG: PlanSVGProviding {
    public var options: PlanOptions

    public init(options: PlanOptions = PlanOptions(theme: .light)) {
        self.options = options
    }

    public func svg(room: Room, layout: Layout, report: RuleReport) -> String {
        SVGPlanWriter.svg(PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options))
    }
}
