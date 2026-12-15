import Foundation

/// How much of a wall a window covering is assumed to take (decision 898): working figures from the house project's rule
/// of thumb, changeable, and not a maker's. The USDZ export draws with the same constants (decision 884), and the
/// covering export reports the extents they give (decision 898). No rule reads them.
///
/// Positions are meters along the opening's wall from its start, so a value below zero or past the wall's length is a
/// covering that would run off the wall.
public struct CoveringExtent: Sendable, Equatable {
    /// 3″ each side of an outside mount (the house project's rule of thumb).
    public static let outsideSideAllowance = 0.0762
    /// 4″ above an outside mount.
    public static let outsideTopAllowance = 0.1016
    /// A drapery panel's width per side, as a share of the opening's width: a made-up stack ratio.
    public static let draperyStackRatio = 0.25
    /// The narrowest drapery panel.
    public static let draperyMinimumStack = 0.15
    /// How far an apron-length drapery falls below the sill: 4″.
    public static let apronDrop = 0.1016

    /// Where along the wall the covering starts and ends, in meters from the wall's start.
    public var from: Double
    public var to: Double
    /// Heights above the floor, in meters.
    public var bottom: Double
    public var top: Double

    public init(from: Double, to: Double, bottom: Double, top: Double) {
        self.from = from
        self.to = to
        self.bottom = bottom
        self.top = top
    }

    /// The extent of `covering` on `opening` in `room`: an inside or door mount takes the opening's frame; an outside
    /// mount the frame plus the allowances (4″ above, kept under the wall's top); a drapery its panels each side of the
    /// opening, from the outside mount's top to its length (the floor when unsaid). `nil` for `none` and for an opening
    /// whose wall the room lacks.
    public static func of(_ covering: WindowCovering, on opening: Opening, in room: Room) -> CoveringExtent? {
        guard covering.type != .none, let wall = room.wall(opening.wallID) else { return nil }
        let wallTop = min(wall.height, room.ceilingHeight)
        let left = opening.offset
        let right = opening.offset + opening.width
        let sill = opening.sillHeight
        let frameTop = min(opening.sillHeight + opening.height, wallTop)
        let outsideTop = min(frameTop + outsideTopAllowance, wallTop)
        if covering.type == .drapery {
            let stack = max(draperyMinimumStack, opening.width * draperyStackRatio)
            let bottom: Double =
                switch covering.length {
                case .sill: sill
                case .apron: max(0, sill - apronDrop)
                case .floor, nil: 0
                }
            return CoveringExtent(from: left - stack, to: right + stack, bottom: bottom, top: outsideTop)
        }
        if covering.mount == .outside {
            return CoveringExtent(
                from: left - outsideSideAllowance, to: right + outsideSideAllowance, bottom: sill, top: outsideTop)
        }
        return CoveringExtent(from: left, to: right, bottom: sill, top: frameTop)
    }
}
