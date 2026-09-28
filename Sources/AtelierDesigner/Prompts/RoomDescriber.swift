import AtelierCore
import Foundation

/// The room as text a model can place furniture in: every coordinate it needs, computed here so the model never has to
/// derive one (spec section 2, principle 3).
public enum RoomDescriber {
    /// Deterministic text, meters to two decimals: the room's size and type, the outline, one line per wall, opening
    /// and fixed feature, and the floor area. `room` must already be validated.
    public static func describe(_ room: Room) -> String {
        let outline = room.outlinePolygon
        let bounds = outline.boundingBox
        var lines = [
            "\(room.name) (\(words(room.roomType))): \(PromptFormat.meters(bounds.width)) wide along x by "
                + "\(PromptFormat.meters(bounds.depth)) deep along z, from \(PromptFormat.point(bounds.min)) to "
                + "\(PromptFormat.point(bounds.max)); ceiling \(PromptFormat.meters(room.ceilingHeight)); "
                + "floor area \(PromptFormat.number(outline.area)) square meters.",
            "Outline, counterclockwise seen from above: "
                + room.outline.map(PromptFormat.point).joined(separator: ", ") + ".",
            "",
            "Walls. \"Faces the room at yaw N\" is the yaw of an item standing with its back to that wall:",
        ]
        lines += room.walls.map(wallLine)
        lines += ["", "Openings. Offsets run along each wall from its start; head is the top of the opening:"]
        lines += room.openings.isEmpty ? ["- none"] : room.openings.map { openingLine($0, in: room) }
        lines += ["", "Fixed features (nothing may be placed on one that blocks the floor):"]
        lines += room.fixedFeatures.isEmpty ? ["- none"] : room.fixedFeatures.map(featureLine)
        return lines.joined(separator: "\n")
    }

    private static func wallLine(_ wall: Wall) -> String {
        "- \(wall.id): from \(PromptFormat.point(wall.start)) to \(PromptFormat.point(wall.end)), length "
            + "\(PromptFormat.meters(wall.length)); the room lies toward \(PromptFormat.direction(wall.inwardNormal)); "
            + "faces the room at yaw \(PromptFormat.degrees(PromptFormat.yaw(facing: wall.inwardNormal)))"
    }

    private static func openingLine(_ opening: Opening, in room: Room) -> String {
        guard let span = opening.segment(in: room) else {
            return "- \(opening.id), a \(words(opening.kind)) on unknown wall \(opening.wallID)"
        }
        var line =
            "- \(opening.id), a \(words(opening.kind)) in \(opening.wallID): from \(PromptFormat.point(span.a)) to "
            + "\(PromptFormat.point(span.b)), width \(PromptFormat.meters(opening.width)), sill "
            + "\(PromptFormat.meters(opening.sillHeight)), head \(PromptFormat.meters(opening.sillHeight + opening.height))"
        if opening.isDoor {
            line += "; " + swing(of: opening, span: span)
        }
        return line + "."
    }

    private static func swing(of opening: Opening, span: Segment) -> String {
        let radius = PromptFormat.meters(opening.width)
        guard let swing = opening.swing else {
            return "swing not recorded, so it is treated as swinging into the room from either end: quarter circles "
                + "of radius \(radius) hinged at \(PromptFormat.point(span.a)) and at \(PromptFormat.point(span.b))"
        }
        switch (swing.style, swing.direction) {
        case (.hinged, .inward):
            let hinge = swing.hinge == .nearStart ? span.a : span.b
            return "hinged at \(PromptFormat.point(hinge)), it swings into the room through a quarter circle of "
                + "radius \(radius)"
        case (.hinged, .outward):
            return "it swings out of the room and sweeps nothing inside"
        default:
            return "a \(swing.style.rawValue) door that sweeps nothing inside"
        }
    }

    private static func featureLine(_ feature: FixedFeature) -> String {
        let box = feature.footprint
        let blocks = feature.blocksFloor ? "blocks the floor" : "does not block the floor"
        return "- \(feature.id), a \(words(feature.kind)) that \(blocks), \(PromptFormat.meters(feature.height)) tall: "
            + "corners " + box.corners.map(PromptFormat.point).joined(separator: ", ") + "; its front runs from "
            + "\(PromptFormat.point(box.frontEdge.a)) to \(PromptFormat.point(box.frontEdge.b)) and faces yaw "
            + "\(PromptFormat.degrees(PromptFormat.yaw(facing: box.forward)))."
    }

    private static func words(_ type: RoomType) -> String {
        switch type {
        case .livingRoom: "living room"
        case .bedroom: "bedroom"
        case .homeOffice: "home office"
        case .diningRoom: "dining room"
        case .other: "room"
        }
    }

    private static func words(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "door"
        case .window: "window"
        case .passage: "passage (an opening with no door)"
        case .closetDoor: "closet door"
        }
    }

    private static func words(_ kind: FixedFeature.Kind) -> String {
        switch kind {
        case .builtIn: "built-in"
        case .other: "fixed feature"
        default: kind.rawValue
        }
    }
}
