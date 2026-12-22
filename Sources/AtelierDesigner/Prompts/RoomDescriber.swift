import AtelierCore
import Foundation

/// The room as text a model can place furniture in: every coordinate it needs, computed here so the model never has to
/// derive one (spec section 2, principle 3).
public enum RoomDescriber {
    /// Deterministic text, meters to two decimals: the room's size and type, the outline, one line per wall, opening
    /// and fixed feature, the main entry when the room names one, the floor area, and the areas the rules keep clear.
    /// `room` must already be validated.
    ///
    /// The "Keep clear" areas come from the same Core helpers the rules use (`Opening.swingSectors(in:)`,
    /// `DoorApproachClearRule.approachArea`, `FireplaceClearRule.clearArea`, `WindowBlockingRule.zone`), with the
    /// depths from `constants`, so the description cannot disagree with the rules.
    public static func describe(_ room: Room, constants: RuleConstants = .standard) -> String {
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
        lines +=
            room.openings.isEmpty ? ["- none"] : room.openings.map { openingLine($0, in: room, constants: constants) }
        if let mainEntryID = room.mainEntryID {
            lines.append("Main entry: \(mainEntryID).")
        }
        lines += ["", "Fixed features (nothing may be placed on one that blocks the floor):"]
        lines += room.fixedFeatures.isEmpty ? ["- none"] : room.fixedFeatures.map(featureLine)
        lines += [
            "",
            "Keep clear. A floor item is one with mount floor that is not a rug. The hard rules keep every floor "
                + "item off each door's swing, off each approach and off a fireplace's clearance. Rugs are exempt from "
                + "all three. The soft rule windowBlocking wants no floor item standing in a window's area to rise more "
                + "than "
                + "\(PromptFormat.meters(constants.windowSillAllowance)) above its sill. Corners are (x, z), in order "
                + "around each area:",
        ]
        lines += keepClear(room, constants: constants)
        return lines.joined(separator: "\n")
    }

    private static func keepClear(_ room: Room, constants: RuleConstants) -> [String] {
        var lines: [String] = []
        for opening in room.openings where opening.kind != .window {
            for sector in opening.swingSectors(in: room) ?? [] {
                let closed = Sector.direction(atDegrees: sector.startDegrees)
                let open = Sector.direction(atDegrees: sector.startDegrees + sector.sweepDegrees)
                let hinge = sector.center
                let square = [
                    hinge, hinge + closed * sector.radius, hinge + (closed + open) * sector.radius,
                    hinge + open * sector.radius,
                ]
                lines.append(
                    "- \(opening.id) swing, hinged at \(PromptFormat.point(hinge)), radius "
                        + "\(PromptFormat.meters(sector.radius)), sweeping from yaw "
                        + "\(PromptFormat.degrees(PromptFormat.yaw(facing: closed))) (closed) to yaw "
                        + "\(PromptFormat.degrees(PromptFormat.yaw(facing: open))) (open); the quarter circle lies "
                        + "inside the square " + PromptFormat.points(square))
            }
            // A pass-through, set above the floor, is not walked through and has no approach (decision 631).
            if opening.isWalkable(maximumSill: constants.walkableSillMaximum),
                let area = DoorApproachClearRule.approachArea(of: opening, in: room, depth: constants.doorApproachDepth)
            {
                lines.append(
                    "- \(opening.id) approach, \(PromptFormat.meters(constants.doorApproachDepth)) deep: "
                        + PromptFormat.points(area.vertices))
            }
        }
        for feature in room.fixedFeatures where feature.kind == .fireplace {
            let area = FireplaceClearRule.clearArea(of: feature, in: room, clearance: constants.fireplaceClearance)
            lines.append(
                "- \(feature.id) clearance, \(PromptFormat.meters(constants.fireplaceClearance)) deep: "
                    + PromptFormat.points(area.vertices))
        }
        for window in room.openings where window.kind == .window {
            guard let area = WindowBlockingRule.zone(of: window, in: room, depth: constants.windowZoneDepth) else {
                continue
            }
            lines.append(
                "- \(window.id) (sill \(PromptFormat.meters(window.sillHeight)); nothing here taller than "
                    + "\(PromptFormat.meters(window.sillHeight + constants.windowSillAllowance))), "
                    + "\(PromptFormat.meters(constants.windowZoneDepth)) deep: " + PromptFormat.points(area.vertices))
        }
        return lines.isEmpty ? ["- none"] : lines
    }

    private static func wallLine(_ wall: Wall) -> String {
        "- \(wall.id): from \(PromptFormat.point(wall.start)) to \(PromptFormat.point(wall.end)), length "
            + "\(PromptFormat.meters(wall.length)); the room lies toward \(PromptFormat.direction(wall.inwardNormal)); "
            + "faces the room at yaw \(PromptFormat.degrees(PromptFormat.yaw(facing: wall.inwardNormal)))"
    }

    private static func openingLine(_ opening: Opening, in room: Room, constants: RuleConstants) -> String {
        guard let span = opening.segment(in: room) else {
            return "- \(opening.id), a \(words(opening, constants: constants)) on unknown wall \(opening.wallID)"
        }
        var line =
            "- \(opening.id), a \(words(opening, constants: constants)) in \(opening.wallID): from \(PromptFormat.point(span.a)) to "
            + "\(PromptFormat.point(span.b)) (offset \(PromptFormat.meters(opening.offset)) from the start of "
            + "\(opening.wallID)), width \(PromptFormat.meters(opening.width)), sill "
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
        case (.hinged, .inward) where swing.isPair:
            return "a pair of doors hinged at \(PromptFormat.point(span.a)) and at \(PromptFormat.point(span.b)), each "
                + "swinging into the room through a quarter circle of radius \(PromptFormat.meters(opening.width / 2))"
        case (.hinged, .outward) where swing.isPair:
            return "a pair of doors that swing out of the room and sweep nothing inside"
        case (.hinged, .inward):
            let hinge = swing.hinge == .nearStart ? span.a : span.b
            return "hinged at \(PromptFormat.point(hinge)), it swings into the room through a quarter circle of "
                + "radius \(radius)"
        case (.hinged, .outward):
            return "it swings out of the room and sweeps nothing inside"
        default:
            return swing.isPair
                ? "a pair of \(swing.style.rawValue) doors that sweep nothing inside"
                : "a \(swing.style.rawValue) door that sweeps nothing inside"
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
        case .other, .unspecified: "room"
        }
    }

    /// The opening's kind in words; a passage set above the floor is a pass-through (decision 631).
    private static func words(_ opening: Opening, constants: RuleConstants) -> String {
        if opening.kind == .passage, !opening.isWayIn(maximumSill: constants.walkableSillMaximum) {
            return "pass-through (an opening with no door, above a stretch of wall; not a way in)"
        }
        return words(opening.kind)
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
        case .baseCabinet: "base cabinet"
        case .wallCabinet: "wall cabinet"
        case .tallCabinet: "tall cabinet"
        case .other: "fixed feature"
        default: kind.rawValue
        }
    }
}
