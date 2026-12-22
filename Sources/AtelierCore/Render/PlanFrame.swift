import Foundation

/// Where a plan puts the room: scene units per meter, and the room point at the canvas's (margin, margin). In the
/// blueprint look the room's closets are drawn with it, so they count as part of it here (decision 1318).
///
/// A room point `p` is drawn at `((p.x − origin.x + margin) × pixelsPerMeter, (p.z − origin.z + margin) ×
/// pixelsPerMeter)`, +z down the page with no flip. `PlanSceneBuilder` places everything through it, and `PlanScene`
/// carries it, so a view drawing the scene can hit-test an item in room meters (decision 254).
public struct PlanFrame: Sendable, Equatable {
    /// The minimum of the box drawn (`drawnBox`): the outline's, grown in the blueprint look to hold the closets.
    public var origin: Vec2
    /// Meters of canvas on every side of the box drawn, as the builder chose it: `PlanOptions.margin`, but
    /// when rulers are drawn at least `minimumMarginWithTicks` and enough for the left ruler's widest number, so the
    /// rulers and their numbers always sit outside the room and on the canvas.
    public var margin: Double
    public var pixelsPerMeter: Double

    static let minimumMarginWithTicks = 1.5
    /// How far the top ruler sits above the room, and the left ruler left of it: beyond the wall labels.
    static let topRulerOffset = 0.84
    static let leftRulerOffset = 1.32

    public init(room: Room, options: PlanOptions) {
        let box = PlanFrame.drawnBox(of: room, look: options.look)
        origin = box.min
        pixelsPerMeter = options.pixelsPerMeter
        margin =
            options.showCoordinateTicks
            ? max(
                options.margin, PlanFrame.minimumMarginWithTicks,
                PlanFrame.leftRulerOffset + PlanFrame.leftRulerLabelRoom(box) / options.pixelsPerMeter)
            : options.margin
    }

    /// The box a plan of the room is drawn around and its rulers span, in room meters: the outline's, and in the
    /// blueprint look every closet's with it (decision 1318).
    static func drawnBox(of room: Room, look: PlanOptions.Look) -> BoundingBox {
        let outline = room.outlinePolygon.boundingBox
        guard look == .blueprint, let closets = room.closets, !closets.isEmpty else { return outline }
        return BoundingBox(enclosing: [outline.min, outline.max] + closets.flatMap(\.outline))
    }

    /// A room point in scene units.
    public func scenePoint(_ roomPoint: Vec2) -> PlanScene.Point {
        PlanScene.Point(
            x: (roomPoint.x - origin.x + margin) * pixelsPerMeter, y: (roomPoint.z - origin.z + margin) * pixelsPerMeter
        )
    }

    /// The room point drawn at a scene point.
    public func roomPoint(_ scenePoint: PlanScene.Point) -> Vec2 {
        Vec2(x: scenePoint.x / pixelsPerMeter - margin + origin.x, z: scenePoint.y / pixelsPerMeter - margin + origin.z)
    }

    /// A whole number of meters, as the rulers print it.
    static func rulerNumber(_ value: Double) -> String {
        String(Int(value.rounded()))
    }

    /// The scene units the left ruler's labels need left of the ruler line, with a few to spare: its widest number
    /// (4 units from the line), or half its "z (m)" caption, which is centered on the line.
    static func leftRulerLabelRoom(_ box: BoundingBox) -> Double {
        var widest = 0.0
        var value = box.min.z.rounded(.up)
        while value <= box.max.z + 1e-9 {
            widest = max(widest, PlanScene.estimatedWidth(rulerNumber(value), fontSize: 8))
            value += 1
        }
        return max(widest + 4, PlanScene.estimatedWidth("z (m)", fontSize: 8) / 2) + 4
    }
}
