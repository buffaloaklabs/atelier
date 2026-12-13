import Foundation

/// Every floor item used from its front has open floor ahead of it: the clear distance straight ahead of its front edge
/// (`RuleContext.clearDistance`, the sweep) is at least the kind's use depth, and scores 0 at half of it.
///
/// The kinds judged, with their use depths: a bookshelf or shelving unit 0.76 m and a dresser 1.07 m (`frontUseDepthShelving`,
/// `frontUseDepthDresser`), each with two tiers (decision 272): Panero and Zelnik's figure scores 1, the depth before,
/// 0.61 m and 0.91 m (`frontUseDepthShelvingKnee`, `frontUseDepthDresserKnee`), scores `twoTierKneeScore`, and half of
/// that earlier depth scores 0; a side table or nightstand 0.40 m, for its drawer (`frontUseDepthSmallTable`); and every
/// other kind whose use zone lies along its front (`AccessPoint`: sofas, loveseats, sectionals, armchairs, benches, TV
/// stands, sideboards, wardrobes) the depth of that zone, `accessZoneDepth`. A desk is left to `deskChairClearance`,
/// which sweeps the same floor with its chair set aside; chairs pulled up to a table or desk, beds, and kinds without a
/// use zone (coffee, console and dining tables, ottomans) are not judged.
///
/// For a lounge seat, coffee tables and ottomans are never obstacles, wherever they stand, and its zone's focal TV with
/// the stand under it is passed over at any distance: those distances are `coffeeTableGap`'s and
/// `tvViewingDistance`'s to judge. Any other focal item is an obstacle like anything else. A front edge that starts inside another floor item (more than
/// `containmentTolerance` into it, which the hard rules reject) reads 0. The overlay draws the use depth ahead of the
/// front, the floor the item needs.
public struct FrontIsOpenRule: DesignRule {
    public let id: RuleID = "frontIsOpen"
    public let name = "Open in front"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "What is used from the front needs floor in front of it: a drawer has to open, a shelf has to be reached, and a "
        + "chair should face into the room, not a wall."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let items = context.layout.items.filter { $0.mount == .floor && Self.useDepth(of: $0.kind, constants) != nil }
        guard !items.isEmpty else { return [notApplicable("Nothing used from its front.")] }
        return items.map { item in
            let depth = Self.useDepth(of: item.kind, constants) ?? 0
            let knee = Self.knee(of: item.kind, constants)
            let box = item.footprint
            let passed = Self.approvedAhead(of: item, context: context)
            // A front edge that starts inside another floor item, as in a layout the hard rules reject, reads 0: a
            // sweep from inside an item is undefined and would depend on where the room sits (fix round 1, A5).
            let blocked = context.floorItems.contains { other in
                other.id != item.id && !passed.contains(other.id)
                    && other.footprint.shape.overlaps(box.shape, tolerance: constants.containmentTolerance)
                    && other.footprint.shape.lengthInside(box.frontEdge) > constants.containmentTolerance
            }
            let clear =
                blocked
                ? 0
                : context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: Set([item.id] + passed))
            let measurement = RuleMeasurement(
                key: Self.key(for: item.kind), name: "clear in front of \(item.id)", value: clear, unit: .meters,
                ideal: depth...Double.infinity,
                acceptable: ((knee?.value ?? depth) * constants.frontOpenAcceptableShare)...Double.infinity, knee: knee)
            return scored(
                "\(item.name) has \(measurement.described) clear in front.", itemIDs: [item.id],
                measurements: [measurement],
                overlays: context.buildsDetail
                    ? [Overlay(.shape(box.zone(inFront: depth).shape), kind: .measurement)] : [])
        }
    }

    /// The measurement's key for a judged kind: one per use depth.
    static func key(for kind: FurnitureKind) -> String {
        switch kind {
        case .bookshelf, .shelvingUnit: "clearAheadOfShelf"
        case .dresser: "clearAheadOfDresser"
        case .sideTable, .nightstand: "clearAheadOfDrawer"
        default: "clearAhead"
        }
    }

    /// How deep the floor ahead of a `kind`'s front is used, or `nil` for a kind this rule does not judge.
    static func useDepth(of kind: FurnitureKind, _ c: RuleConstants) -> Double? {
        switch kind {
        case .bookshelf, .shelvingUnit: c.frontUseDepthShelving
        case .dresser: c.frontUseDepthDresser
        case .sideTable, .nightstand: c.frontUseDepthSmallTable
        case .sofa, .loveseat, .sectional, .armchair, .bench, .tvStand, .sideboard, .wardrobe: c.accessZoneDepth
        default: nil
        }
    }

    /// The knee of a `kind`'s two tiers, or `nil` for a kind with a single ramp: shelving and dressers have one.
    static func knee(of kind: FurnitureKind, _ c: RuleConstants) -> SoftScore.Knee? {
        switch kind {
        case .bookshelf, .shelvingUnit: SoftScore.Knee(value: c.frontUseDepthShelvingKnee, score: c.twoTierKneeScore)
        case .dresser: SoftScore.Knee(value: c.frontUseDepthDresserKnee, score: c.twoTierKneeScore)
        default: nil
        }
    }

    /// The items the sweep passes over for a lounge seat: every coffee table and ottoman on the floor, wherever it
    /// stands, since any geometric test of "in front" makes a step at its edge and armchairs around a coffee table sit
    /// at that edge (fix round 2 of Task 6), and its zone's focal TV with the stand under it, whose distance
    /// `tvViewingDistance` judges. Any other focal item is an obstacle like anything else. For the other kinds the rule
    /// judges, nothing is passed over.
    static func approvedAhead(of seat: PlacedItem, context: RuleContext) -> [String] {
        guard seat.kind.isLoungeSeat else { return [] }
        var approved = context.floorItems.filter { $0.kind == .coffeeTable || $0.kind == .ottoman }.map(\.id)
        if let zone = context.zone(of: seat), case .item(let id) = zone.focalPoint, let focal = context.layout.item(id),
            focal.kind == .tv
        {
            approved.append(focal.id)
            approved += context.floorItems.filter {
                $0.kind == .tvStand && $0.footprint.shape.contains(focal.position)
            }
            .map(\.id)
        }
        return approved
    }
}

extension FrontIsOpenRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        let share = c.frontOpenAcceptableShare
        func threshold(_ key: String, _ depth: Double, _ constant: String, knee: (Double, String)? = nil)
            -> RuleThreshold
        {
            RuleThreshold(
                key: key, unit: .meters, ideal: depth...Double.infinity,
                acceptable: ((knee?.0 ?? depth) * share)...Double.infinity,
                knee: knee.map { SoftScore.Knee(value: $0.0, score: c.twoTierKneeScore) },
                constants: [constant] + (knee.map { [$0.1, "twoTierKneeScore"] } ?? []) + ["frontOpenAcceptableShare"])
        }
        return [
            threshold("clearAhead", c.accessZoneDepth, "accessZoneDepth"),
            threshold(
                "clearAheadOfShelf", c.frontUseDepthShelving, "frontUseDepthShelving",
                knee: (c.frontUseDepthShelvingKnee, "frontUseDepthShelvingKnee")),
            threshold(
                "clearAheadOfDresser", c.frontUseDepthDresser, "frontUseDepthDresser",
                knee: (c.frontUseDepthDresserKnee, "frontUseDepthDresserKnee")),
            threshold("clearAheadOfDrawer", c.frontUseDepthSmallTable, "frontUseDepthSmallTable"),
        ]
    }

    public var constantsRead: [String] {
        [
            "frontUseDepthShelving", "frontUseDepthShelvingKnee", "frontUseDepthDresser", "frontUseDepthDresserKnee",
            "twoTierKneeScore", "frontUseDepthSmallTable", "accessZoneDepth", "frontOpenAcceptableShare",
        ] + ContextConstants.sweeps
    }
}
