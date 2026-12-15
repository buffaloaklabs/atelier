import AtelierCore
import Foundation

/// Where a window covering is drawn (decision 884): thin panels in room coordinates, from drawing values that are
/// working figures, changeable, and not a maker's. No rule reads them.
///
/// - A shade or blind mounted inside (or with no mount said, or on a door's glass) fills the opening's frame, a
///   centimeter in from each side and the top; one mounted outside takes the opening plus `outsideSideAllowance` each
///   side and `outsideTopAllowance` above, the house project's rule of thumb, kept to the wall's ends and its height.
///   Either is drawn lowered by `shadeLowered` of the way from its top to the sill.
/// - A drapery is two panels on the wall beside the opening, each `draperyStackRatio` of the opening's width (at least
///   `draperyMinimumStack`), from the outside mount's top down to its length: the floor (also when unsaid), the sill,
///   or `apronDrop` below the sill.
/// - `none` draws nothing.
///
/// A drapery over a covering (decision 902) is drawn the same way, `layeredDraperyOffset` from the wall, which is past
/// every panel of the covering under it, so the two never share a surface.
///
/// An inside mount sits in the wall's thickness, behind the wall line; an outside mount, a door's and a drapery's sit
/// in front of it, in the room.
enum CoveringGeometry {
    /// 3″ each side of an outside mount (the house project's rule of thumb).
    static let outsideSideAllowance = CoveringExtent.outsideSideAllowance
    /// 4″ above an outside mount.
    static let outsideTopAllowance = CoveringExtent.outsideTopAllowance
    /// How far a shade is lowered, from its top toward the sill.
    static let shadeLowered = 0.5
    /// A drapery panel's width per side, as a share of the opening's width: a made-up stack ratio.
    static let draperyStackRatio = CoveringExtent.draperyStackRatio
    /// The narrowest drapery panel.
    static let draperyMinimumStack = CoveringExtent.draperyMinimumStack
    /// How far an apron-length drapery falls below the sill: 4″.
    static let apronDrop = CoveringExtent.apronDrop
    /// How deep a shade's or blind's panel is drawn.
    static let panelDepth = 0.02
    /// How deep a drapery panel is drawn.
    static let draperyDepth = 0.05
    /// How far an inside mount stands in from the frame.
    static let insideInset = 0.01
    /// How far a drapery stops above the floor.
    static let floorClearance = 0.01
    /// How far from the wall's face a drapery over another covering starts: past a drapery's own depth (0.01 + 0.05),
    /// plus a centimeter so its panels never z-fight with the covering under it.
    static let layeredDraperyOffset = 0.07

    /// The panels of `covering` in `room`, empty for `none` or an opening the room lacks.
    static func panels(for covering: OpeningCovering, in room: Room) -> [Prism] {
        panels(of: covering.covering, openingID: covering.openingID, in: room, draperyNear: 0.01)
    }

    /// The panels of the drapery over `covering`, empty when it has none.
    static func overPanels(for covering: OpeningCovering, in room: Room) -> [Prism] {
        guard let over = covering.over, over.type == .drapery, covering.covering.type != .none else { return [] }
        return panels(of: over, openingID: covering.openingID, in: room, draperyNear: layeredDraperyOffset)
    }

    private static func panels(
        of covering: WindowCovering, openingID: String, in room: Room, draperyNear near: Double
    ) -> [Prism] {
        guard covering.type != .none, let opening = room.opening(openingID),
            let wall = room.wall(opening.wallID)
        else { return [] }
        let along = wall.segment.direction
        let inward = wall.inwardNormal
        let wallTop = min(wall.height, room.ceilingHeight)
        func box(from start: Double, to end: Double, nearer: Double, farther: Double, bottom: Double, top: Double)
            -> Prism?
        {
            let start = max(0, start)
            let end = min(wall.length, end)
            guard end - start > 1e-6, top - bottom > 1e-6 else { return nil }
            let corners = [
                wall.start + along * start + inward * nearer, wall.start + along * end + inward * nearer,
                wall.start + along * end + inward * farther, wall.start + along * start + inward * farther,
            ]
            return Prism(base: corners, bottom: bottom, top: top)
        }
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
                case .apron: max(floorClearance, sill - apronDrop)
                case .floor, nil: floorClearance
                }
            let far = near + draperyDepth
            return [
                box(from: left - stack, to: left, nearer: near, farther: far, bottom: bottom, top: outsideTop),
                box(from: right, to: right + stack, nearer: near, farther: far, bottom: bottom, top: outsideTop),
            ].compactMap { $0 }
        }

        switch covering.mount {
        case .outside:
            let top = outsideTop
            let bottom = top - shadeLowered * (top - sill)
            return [
                box(
                    from: left - outsideSideAllowance, to: right + outsideSideAllowance, nearer: 0.01,
                    farther: 0.01 + panelDepth, bottom: bottom, top: top)
            ].compactMap { $0 }
        case .onDoor:
            let top = frameTop - insideInset
            let bottom = top - shadeLowered * (top - sill)
            return [
                box(
                    from: left + insideInset, to: right - insideInset, nearer: 0.01, farther: 0.01 + panelDepth,
                    bottom: bottom, top: top)
            ].compactMap { $0 }
        case .inside, nil:
            let top = frameTop - insideInset
            let bottom = top - shadeLowered * (top - sill)
            return [
                box(
                    from: left + insideInset, to: right - insideInset, nearer: -0.03 - panelDepth, farther: -0.03,
                    bottom: bottom, top: top)
            ].compactMap { $0 }
        }
    }
}
