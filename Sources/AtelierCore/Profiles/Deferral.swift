import Foundation

/// One soft finding a design profile deferred: the rule, the tendency dimension the profile judges it by instead, the
/// items the finding names, what the finding scored, and how much of it was deferred.
public struct RuleDeferral: Codable, Sendable, Equatable {
    public var ruleID: RuleID
    public var dimension: TendencyDimension
    public var itemIDs: [String]
    /// The deferred finding's score.
    public var score: Double?
    /// The share of the finding deferred, above 0 and at most 1, for a deferral graded by how far the layout meets the
    /// tendency (`balance`, by `symmetry`), which reads 1 when the layout meets the target; `nil`, and absent from the
    /// encoding, for a deferral that is not graded, which is always in full.
    public var share: Double?

    public init(
        ruleID: RuleID, dimension: TendencyDimension, itemIDs: [String], score: Double?, share: Double? = nil
    ) {
        self.ruleID = ruleID
        self.dimension = dimension
        self.itemIDs = itemIDs
        self.score = score
        self.share = share
    }
}

/// Which soft findings a design profile defers to its tendencies, finding by finding.
///
/// Three soft rules cover ground a tendency also covers, and under a profile that targets that tendency the profile's
/// fit judges it instead. A deferred finding is reported as `deferred`, never as failed, keeps its measurements, score
/// and message, and leaves the soft score as a not-applicable finding does (`RuleReport`). Nothing else changes: no
/// hard finding, and no finding of any other rule. With no profile nothing defers, and the report is as it was.
///
/// - **`wallAnchoring` → `floated`**, when the profile targets `floated`: each finding keyed `sofaAgainstWall` or
///   `sofaWalkwayBehind` whose sofa's footprint stands at least `floatedWallClearance` from every wall, the test the
///   `floated` reading counts by. A sofa nearer a wall is not floated and is judged as written; a case piece's or a
///   bed's `backGap` finding never defers, since `floated` reads only seats.
/// - **`balance` → `symmetry`**, when the profile targets `symmetry` and the layout's `symmetry` reading is measured:
///   its finding, graded. The share deferred is `1 − miss`, the target's capped miss as `ProfileFit` reports it, so a
///   layout that meets the target defers `balance` in full, one that misses it fully keeps it in full (it is not
///   deferred at all), and in between the finding counts in the soft score by the share not deferred, linearly, with
///   no step (`RuleReport`); the record carries the share. A layout is let off `balance` only as far as it delivers
///   the symmetry the profile asks for (the controller's ruling on the Task 6 review's I1). A layout with no main
///   group (no conversation or media zone with a focal point and a floor item to mirror) reads `nil`, and its
///   `balance` finding is judged as written.
/// - **`alignment` → `angledPieces`**: a finding on a rug when the profile `allowsRugsOffDirections`; a finding on any
///   other item when the profile `allowsAngledFurniture` and the item's yaw is within `RoomDirections.mergeTolerance`
///   of one of its `ProfileYaws` yaws and not of the room's allowed yaws, so only a piece standing on one of the
///   profile's extra yaws (a 15° step, or the yaw facing its zone's focal point) defers. A finding that names several
///   items defers only when every one qualifies, and one that names none never does (`alignment` names one item per
///   finding). Any other turn is still marked down.
///
/// A finding defers only where its tendency has something to measure in the layout, so no rule is judged by neither
/// the rule nor the fit. Only `balance` needs the test: a deferred `wallAnchoring` finding names a floor-mounted sofa,
/// a lounge seat, so `floated` is measured; a deferred `alignment` finding on furniture names a floor item with a front
/// (the only items `ProfileYaws` gives extra yaws), so `angledPieces` is measured; and `rugsOffDirections` is a count,
/// never `nil`.
///
/// Only applicable findings defer.
public enum Deferral {
    /// Marks the findings `profile` defers in `findings` (one list per rule, as the catalog runs them) as `deferred`
    /// and returns one `RuleDeferral` per deferred finding, in order.
    public static func apply(
        to findings: inout [[RuleFinding]], profile: DesignProfile, layout: Layout, room: PreparedRoom
    ) -> [RuleDeferral] {
        var deferrals: [RuleDeferral] = []
        // Read once, and only when a `balance` finding would defer: the share of it deferred, `nil` when `symmetry`
        // has nothing to measure.
        var symmetryShare: Double??
        func balanceShare() -> Double? {
            if let known = symmetryShare { return known }
            let share = GroupTendencies.symmetry(TendencyInput(layout: layout, room: room)).map { value in
                1
                    - (ProfileFit.fit(TendencyReadings([.symmetry: value]), profile: profile, constants: room.constants)
                        .readings.first { $0.measure == .symmetry }?.miss ?? 0)
            }
            symmetryShare = .some(share)
            return share
        }
        for ruleIndex in findings.indices {
            for index in findings[ruleIndex].indices {
                let finding = findings[ruleIndex][index]
                guard finding.severity != .hard, finding.status != .notApplicable, finding.status != .deferred,
                    finding.status != .ignored,
                    let dimension = dimension(deferring: finding, profile: profile, layout: layout, room: room)
                else { continue }
                var share: Double?
                if dimension == .symmetry {
                    // A layout that misses the target fully keeps `balance` in full: nothing is deferred.
                    guard let graded = balanceShare(), graded > 1e-12 else { continue }
                    // A reading on the target's bound can miss it by a rounding error; that is the target met.
                    share = graded >= 1 - 1e-9 ? 1 : graded
                }
                findings[ruleIndex][index].status = .deferred
                deferrals.append(
                    RuleDeferral(
                        ruleID: finding.ruleID, dimension: dimension, itemIDs: finding.itemIDs, score: finding.score,
                        share: share))
            }
        }
        return deferrals
    }

    /// The dimension the findings of the rule `ruleID` can defer to under `profile`, or `nil` when none of them can:
    /// `wallAnchoring` to `floated` when the profile targets `floated`, `balance` to `symmetry` when it targets
    /// `symmetry`, and `alignment` to `angledPieces` when it `allowsRugsOffDirections` or `allowsAngledFurniture`.
    /// Whether a given finding defers also depends on the layout (`apply(to:profile:layout:room:)`); this is the part
    /// that depends on the profile alone, which `apply` checks first.
    public static func dimension(deferringRule ruleID: RuleID, under profile: DesignProfile) -> TendencyDimension? {
        switch ruleID {
        case "wallAnchoring": profile.target(.floated) != nil ? .floated : nil
        case "balance": profile.target(.symmetry) != nil ? .symmetry : nil
        case "alignment":
            profile.allowsRugsOffDirections || profile.allowsAngledFurniture ? .angledPieces : nil
        default: nil
        }
    }

    /// The rules of `catalog` some of whose findings can defer under `profile`, in catalog order, each with the
    /// dimension it defers to.
    public static func rules(
        deferringUnder profile: DesignProfile, catalog: RuleCatalog = .standard
    ) -> [(ruleID: RuleID, dimension: TendencyDimension)] {
        catalog.rules.compactMap { rule in
            dimension(deferringRule: rule.id, under: profile).map { (rule.id, $0) }
        }
    }

    /// The dimension `finding` defers to under `profile`, or `nil` when it does not defer.
    static func dimension(
        deferring finding: RuleFinding, profile: DesignProfile, layout: Layout, room: PreparedRoom
    ) -> TendencyDimension? {
        guard let gate = dimension(deferringRule: finding.ruleID, under: profile) else { return nil }
        switch finding.ruleID {
        case "wallAnchoring":
            // The sofa is a floor-mounted lounge seat (`wallAnchoring` reads floor items only), so `floated` is measured.
            guard
                finding.measurements.contains(where: { $0.key == "sofaAgainstWall" || $0.key == "sofaWalkwayBehind" }),
                every(
                    finding, in: layout,
                    where: { item in
                        item.kind.isSofa
                            && SpaceTendencies.isFloated(item, walls: room.room.walls, constants: room.constants)
                    })
            else { return nil }
            return gate
        case "balance":
            return gate
        case "alignment":
            // `rugsOffDirections` is a count, never `nil`; a piece on an extra yaw is a floor item with a front, so
            // `angledPieces` is measured.
            let defers = every(finding, in: layout) { item in
                if item.kind == .rug { return profile.allowsRugsOffDirections }
                return standsOnAnExtraYaw(item, layout: layout, room: room, profile: profile)
            }
            return defers ? gate : nil
        default:
            return nil
        }
    }

    /// Whether `finding` names at least one item, every one of them in `layout`, and each meets `test`.
    private static func every(_ finding: RuleFinding, in layout: Layout, where test: (PlacedItem) -> Bool) -> Bool {
        !finding.itemIDs.isEmpty
            && finding.itemIDs.allSatisfy { id in layout.item(id).map(test) ?? false }
    }

    /// Whether `item` stands on one of `profile`'s extra yaws: within `mergeTolerance` of a `ProfileYaws` yaw and of
    /// none of the room's allowed yaws. Always false without `allowsAngledFurniture`.
    private static func standsOnAnExtraYaw(
        _ item: PlacedItem, layout: Layout, room: PreparedRoom, profile: DesignProfile
    ) -> Bool {
        guard profile.allowsAngledFurniture else { return false }
        func near(_ yaws: [Double]) -> Bool {
            yaws.contains {
                RoomDirections.difference($0, item.yawDegrees, period: 360) <= RoomDirections.mergeTolerance + 1e-9
            }
        }
        let zone = item.zoneID.flatMap { id in layout.zones.first { $0.id == id } }
        let yaws = ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, profile: profile)
        return near(yaws) && !near(room.directions.yaws)
    }
}
