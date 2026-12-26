import Foundation

/// Every surface item rests on something (decisions-log entry 196). A surface item other than a ceiling light passes
/// when `Resting.supports` names a support for it: a floor or surface item (not a rug or a ceiling light) whose top lies
/// within `restingTolerance` of its elevation and whose footprint overlaps its own, the same reading `windowBlocking`
/// and repair use. A ceiling light hangs from the ceiling and passes at any drop below it, since a pendant on a cord
/// hangs below by design; it fails only when its top is more than `restingTolerance` above the ceiling, through it
/// (ruling of 2026-11-27 on Task 9's first report). `gapToCeiling` is signed: the ceiling's height less the light's top,
/// positive for a drop, negative for a rise through the ceiling, acceptable from `-restingTolerance` up. How low a light
/// may hang (head-height clearance) is not judged here.
///
/// One finding per surface item, in layout order; `notApplicable` when the layout has none. `gapBelow` is the vertical
/// gap between the item's bottom and the top of the piece it rests on, or, when it rests on nothing, of the nearest
/// piece whose footprint overlaps its own; an item over nothing but the floor or a rug has no measurement. A rug is
/// not a support: a lamp on a rug stands on the floor, where a surface item does not belong. An item a person stood on a
/// built-in passes too (`Resting.builtIns`, decisions 1843 and 1844), and the finding names the fixed feature. One a
/// person stood on a seat or a mattress rests at its seat height, not its top (`Stacking.level(of:under:)`, decision
/// 1874).
public struct SurfaceSupportedRule: DesignRule {
    public let id: RuleID = "surfaceSupported"
    public let name = "Resting on something"
    public let severity = Severity.hard
    public let rationale =
        "A lamp, a TV or a vase stands on a piece of furniture; one that touches nothing would fall. A ceiling light "
        + "hangs from the ceiling at any drop, never through it."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let tolerance = context.constants.restingTolerance
        let items = context.layout.items
        let surface = items.filter { $0.mount == .surface }
        guard !surface.isEmpty else { return [notApplicable("No surface item.")] }
        let supports = Resting.supports(of: items, tolerance: tolerance)
        let builtIns = Resting.builtIns(under: items, in: context.room, tolerance: tolerance)
        return surface.map { item in
            if item.kind == .ceilingLight { return ceilingFinding(item, room: context.room, tolerance: tolerance) }
            let overlay = Overlay(.shape(item.footprint.shape), kind: .violation)
            if let supportID = supports[item.id], let support = context.layout.item(supportID) {
                let gap = abs(Stacking.level(of: support, under: item) - item.elevation)
                return finding(
                    .pass, "\(item.name) rests on \(support.name).", itemIDs: [item.id],
                    measurements: [measurement(gap, tolerance: tolerance)])
            }
            if let builtInID = builtIns[item.id], let builtIn = context.room.fixedFeature(builtInID) {
                return finding(
                    .pass, "\(item.name) rests on \(builtInID).", itemIDs: [item.id], featureIDs: [builtInID],
                    measurements: [measurement(abs(builtIn.top - item.elevation), tolerance: tolerance)])
            }
            guard let nearest = Self.nearestUnder(item, in: items, room: context.room) else {
                return finding(
                    .fail,
                    "\(item.name) has nothing under it but the floor\(Self.overRug(item, in: items) ? " and a rug" : ""); "
                        + "set it on a piece of furniture.",
                    itemIDs: [item.id], overlays: [overlay])
            }
            let gap = nearest.gap
            let place = nearest.top > item.elevation ? "below" : "above"
            return finding(
                .fail,
                "\(item.name) is \(feetAndInches(gap)) \(place) the top of \(nearest.name); it must rest within "
                    + "\(feetAndInches(tolerance)) of the top of what is under it.",
                itemIDs: [item.id], measurements: [measurement(gap, tolerance: tolerance)],
                overlays: [overlay])
        }
    }

    private func ceilingFinding(_ item: PlacedItem, room: Room, tolerance: Double) -> RuleFinding {
        let drop = room.ceilingHeight - (item.elevation + item.size.height)
        let measurements = [
            RuleMeasurement(
                key: "gapToCeiling", name: "drop from the ceiling", value: drop, unit: .meters,
                acceptable: -tolerance...Double.infinity)
        ]
        guard drop < -tolerance - 1e-9 else {
            return finding(
                .pass, "\(item.name) hangs from the ceiling.", itemIDs: [item.id], measurements: measurements)
        }
        return finding(
            .fail,
            "\(item.name)'s top is \(feetAndInches(-drop)) above the ceiling; a ceiling light hangs from it, at most "
                + "\(feetAndInches(tolerance)) into it.",
            itemIDs: [item.id], measurements: measurements,
            overlays: [Overlay(.shape(item.footprint.shape), kind: .violation)])
    }

    private func measurement(_ gap: Double, tolerance: Double) -> RuleMeasurement {
        RuleMeasurement(key: "gapBelow", name: "gap below", value: gap, unit: .meters, acceptable: 0...tolerance)
    }

    /// The pieces that could hold `item`: floor and surface items other than itself, rugs and ceiling lights, whose
    /// footprint overlaps its own, as `Resting.supports` reads them.
    static func piecesUnder(_ item: PlacedItem, in items: [PlacedItem]) -> [PlacedItem] {
        let shape = item.footprint.shape
        return items.filter { piece in
            piece.id != item.id && piece.kind != .rug && piece.kind != .ceilingLight
                && (piece.mount == .floor || piece.mount == .surface)
                && Polygon(vertices: piece.footprint.corners).clipped(to: shape).area > 1e-9
        }
    }

    /// The piece under `item` whose top lies nearest its elevation, by name, with that top and gap; the lower ID on a tie.
    /// For an item a person placed, a built-in under its center counts too, after the pieces (decision 1843).
    static func nearestUnder(_ item: PlacedItem, in items: [PlacedItem], room: Room) -> (
        id: String, name: String, top: Double, gap: Double
    )? {
        var under = piecesUnder(item, in: items).map {
            (id: $0.id, name: $0.name, top: Stacking.level(of: $0, under: item))
        }
        if item.placedBy == .user, let builtIn = Stacking.builtIn(at: item.position, in: room) {
            under.append((builtIn.id, builtIn.id, builtIn.top))
        }
        return under.map { (id: $0.id, name: $0.name, top: $0.top, gap: abs($0.top - item.elevation)) }
            .min { $0.gap < $1.gap - 1e-9 || (abs($0.gap - $1.gap) <= 1e-9 && $0.id < $1.id) }
    }

    private static func overRug(_ item: PlacedItem, in items: [PlacedItem]) -> Bool {
        let shape = item.footprint.shape
        return items.contains { rug in
            rug.kind == .rug && Polygon(vertices: rug.footprint.corners).clipped(to: shape).area > 1e-9
        }
    }
}

extension SurfaceSupportedRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "gapBelow", unit: .meters, acceptable: 0...c.restingTolerance, constants: ["restingTolerance"]),
            RuleThreshold(
                key: "gapToCeiling", unit: .meters, acceptable: -c.restingTolerance...Double.infinity,
                constants: ["restingTolerance"]),
        ]
    }

    public var constantsRead: [String] {
        ["restingTolerance"]
    }
}
