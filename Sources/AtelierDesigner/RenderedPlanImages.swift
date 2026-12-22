import AtelierCore
import Foundation

/// The plan image a model is shown, drawn by Core's renderer: `PlanSceneBuilder` and `CGPlanRasterizer`, always in the
/// light theme, at the options' pixels per meter (100 by default, the size the rasterizer is legible at). It draws what
/// `ClosetItemsNote.shown` leaves of a layout (decision 1317).
public struct RenderedPlanImages: PlanImageProviding {
    public var options: PlanOptions

    public init(options: PlanOptions = PlanOptions(theme: .light)) {
        self.options = options
    }

    public func png(room: Room, layout: Layout?) -> Data? {
        let scene = PlanSceneBuilder.build(
            room: room, layout: layout.map { ClosetItemsNote.shown($0, in: room).layout }, report: nil, options: options
        )
        return CGPlanRasterizer.png(scene)
    }
}
