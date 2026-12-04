import Foundation

/// A ceiling light hangs high enough to walk under: its bottom is at least 2.13 m above the floor, scoring 0 at 1.93 m,
/// unless it hangs over furniture nobody walks under.
///
/// A light's bottom is its `elevation`, which every contract gives as the item's bottom above the floor; a pendant's
/// drop below the ceiling is the ceiling's height less its elevation and height, so the rule reads the elevation
/// itself (decision 275). A light over a dining table, a coffee table, a desk, a bed or a seat (a sofa, loveseat,
/// sectional, armchair, bench, ottoman, desk chair or dining chair), where nobody walks, may hang lower: Panero and
/// Zelnik's loft note (section C2.3, "Sleeping Lofts/End Elevation", PDF page 309 of the owner's ebook) lets the
/// clearance drop where the space below is used for dining or a desk rather than walked through. The share of the light's
/// footprint those items' footprints cover, at most 1, exempts it in proportion, and the finding scores
/// `1 − (1 − share) × (1 − height score)`. So a light sliding off a table toward a walkway is judged more and more
/// fully, with no step. The kinds have no kitchen island; one would join them. `notApplicable` with no ceiling light.
public struct PendantHeadClearanceRule: DesignRule {
    public let id: RuleID = "pendantHeadClearance"
    public let name = "Pendant head clearance"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A light hanging where people walk must clear their heads; over a table, a desk, a bed or a seat, where nobody walks "
        + "under it, it may hang lower."

    public init() {}

    /// The kinds a light may hang low over: tables people sit at, a desk, a bed, and seats.
    static func exempts(_ kind: FurnitureKind) -> Bool {
        switch kind {
        case .diningTable, .coffeeTable, .desk, .bed, .ottoman: true
        default: kind.isSeating
        }
    }

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let c = context.constants
        let lights = context.layout.items.filter { $0.kind == .ceilingLight }
        guard !lights.isEmpty else { return [notApplicable("No ceiling light.")] }
        let under = context.floorItems.filter { Self.exempts($0.kind) }
        return lights.map { light in
            let height = RuleMeasurement(
                key: "bottomHeight", name: "height of \(light.id)'s bottom above the floor", value: light.elevation,
                unit: .meters, ideal: c.pendantClearanceIdeal, acceptable: c.pendantClearanceAcceptable)
            let footprint = Polygon(vertices: light.footprint.shape.vertices)
            let area = footprint.area
            var covered = 0.0
            var over: [String] = []
            for item in under {
                let shared = footprint.clipped(to: item.footprint.shape).area
                guard shared > 1e-12 else { continue }
                covered += shared
                over.append(item.id)
            }
            let share = area > 1e-12 ? min(1, covered / area) : 0
            let roundedShare = (share * 1e9).rounded() / 1e9
            let message = "\(light.name) hangs with its bottom \(height.described) above the floor"
            guard roundedShare > 0 else {
                return scored(message + ".", itemIDs: [light.id], measurements: [height])
            }
            let heightScore = SoftScore.score(
                height.value, ideal: c.pendantClearanceIdeal, acceptable: c.pendantClearanceAcceptable)
            let total = ((1 - (1 - roundedShare) * (1 - heightScore)) * 1e9).rounded() / 1e9
            let percent = Int((roundedShare * 100).rounded())
            return finding(
                total > 0 ? .pass : .fail,
                message + ", \(percent)% of it over \(over.joined(separator: ", ")), where nobody walks.",
                itemIDs: [light.id] + over,
                measurements: [
                    height,
                    RuleMeasurement(
                        key: "overFurniture", name: "share of \(light.id) over furniture", value: roundedShare,
                        unit: .ratio),
                ], score: total)
        }
    }
}

extension PendantHeadClearanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "bottomHeight", unit: .meters, ideal: c.pendantClearanceIdeal,
                acceptable: c.pendantClearanceAcceptable,
                constants: ["pendantClearanceIdeal", "pendantClearanceAcceptable"]),
            RuleThreshold(key: "overFurniture", unit: .ratio),
        ]
    }

    public var constantsRead: [String] {
        ["pendantClearanceIdeal", "pendantClearanceAcceptable"]
    }
}
