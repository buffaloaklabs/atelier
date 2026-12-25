import Foundation

/// One thing wrong that a finding reports, for a rule whose findings can report several (decision 1406).
public struct FindingProblem: Sendable, Equatable {
    /// The problem in stable words separated by single spaces, IDs among them, such as `noCeilingLight` or
    /// `sideClearance under left`. An ignore stores these, so a reworded message changes none. For
    /// most rules the side and the IDs are read from a measurement's name, so rewording a name does change them.
    public var words: String
    /// What is wrong now, as a clause for a person with no period, such as "the room now has no ceiling light".
    public var clause: String
    /// Whether it is past the tolerance. One that is not is stored with an ignore but does not bring a finding back, so
    /// a nudge across the edge of an ideal range changes nothing.
    public var isPlain: Bool

    init(_ words: String, clause: String, isPlain: Bool = true) {
        self.words = words
        self.clause = clause
        self.isPlain = isPlain
    }
}

/// What a finding has wrong, where its identity, value and score alone could pass one problem off as another: a desk
/// facing a window and one backing onto it, a room with no lamp that then loses its ceiling light (decision 1406).
public enum FindingProblems {
    /// The problems `finding`, whose identity in its report is `identity`, has in `layout`; empty for a rule whose
    /// findings each report one problem, which the identity names already.
    ///
    /// They are read from the finding, the room and the layout, never from the message, which some modes leave out.
    /// `room` and `layout` are the whole ones; a finding is judged in the region it is about, the room without its
    /// closets' items or `identity.closetID`'s closet as a small room.
    public static func problems(
        of finding: RuleFinding, identity: FindingIdentity, in room: PreparedRoom, layout: Layout
    ) -> [FindingProblem] {
        problems(of: finding, identity: identity, in: ClosetParts(layout, in: room))
    }

    /// `problems(of:identity:in:layout:)` with the layout already split; empty for a closet `parts` does not hold.
    static func problems(
        of finding: RuleFinding, identity: FindingIdentity, in parts: ClosetParts
    ) -> [FindingProblem] {
        guard let (room, layout) = parts.region(identity.closetID) else { return [] }
        return problems(of: finding, identity: identity, inRegion: room, layout: layout)
    }

    private static func problems(
        of finding: RuleFinding, identity: FindingIdentity, inRegion room: PreparedRoom, layout: Layout
    ) -> [FindingProblem] {
        switch finding.ruleID.rawValue {
        case "containment": containment(finding, room.room, layout)
        case "surfaceSupported": surfaceSupported(finding, room.room, layout)
        case "passageConnectivity": passageConnectivity(finding, identity, room.constants, layout)
        case "focalPointDefined": focalPointDefined(identity, layout)
        case "deskGlare": deskGlare(finding, room, layout)
        case "lightingLayers": lightingLayers(finding, layout)
        case "groupOpensToEntry", "sofaBackToEntry", "doorwayUncrowded", "coffeeTableGap", "seatSidesClear",
            "conversationDistance", "tvViewingDistance", "seatingFacesFocal", "seatFacesRoom", "bedSideAccess",
            "nightstandPairing", "rugSizing", "furnitureScale", "deskChairAtDesk", "diningClearance",
            "ceilingLightCentered":
            shortfalls(finding, room, layout)
        default: [FindingProblem]()
        }
    }

    /// The words of `problems`, sorted, each once, as an ignore stores them.
    static func words(_ problems: [FindingProblem]) -> [String] {
        Set(problems.map(\.words)).sorted()
    }

    /// One problem per measurement short of its ideal range: its key, which side of the range it is on, the side of the
    /// piece it reads and the IDs its name holds. So a bed's right side closing is not its left, and too near is not too
    /// far.
    private static func shortfalls(_ finding: RuleFinding, _ room: PreparedRoom, _ layout: Layout) -> [FindingProblem] {
        var ids = Set(layout.items.map(\.id)).union(layout.zones.map(\.id))
        ids.formUnion(room.room.walls.map(\.id))
        // Where the policy leaves openings unread, the entry the rule measures from may change with nothing worse: it is
        // the nearest one when the room has no main entry.
        let policy = FindingIdentityPolicy.policy(for: finding.ruleID, key: finding.tellingMeasurement?.key ?? "")
        if policy?.openings != .unread { ids.formUnion(room.room.openings.map(\.id)) }
        ids.formUnion(room.room.fixedFeatures.map(\.id))
        // A narrow bed and a crib are read on whichever side is more open, so which one it is says nothing.
        let readsOneSide =
            finding.ruleID == "bedSideAccess" && finding.measurements.filter { $0.key == "sideClearance" }.count == 1
        return finding.measurements.compactMap { measurement in
            guard let ideal = measurement.ideal, let acceptable = measurement.acceptable else { return nil }
            let score = SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable, knee: measurement.knee)
            guard score < 1 else { return nil }
            let isUnder = measurement.value < ideal.lowerBound
            let tokens = measurement.name.split(separator: " ").map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            }
            var words = [measurement.key, isUnder ? "under" : "over"]
            if !readsOneSide {
                words += zip(tokens, tokens.dropFirst()).compactMap { side, noun in
                    ["left", "right", "front", "back"].contains(side) && ["side", "end"].contains(noun) ? side : nil
                }
            }
            words += Set(tokens).intersection(ids).sorted()
            return FindingProblem(
                words.joined(separator: " "),
                clause:
                    "\(measurement.name) is now \(IgnoredFindings.valueText(measurement.value, unit: measurement.unit))"
                    + ", too \(isUnder ? "little" : "much")",
                isPlain: score < 1 - room.constants.ignoredFindingScoreTolerance)
        }
    }

    /// Every opening a wall item hangs across: the finding names the first alone.
    private static func containment(_ finding: RuleFinding, _ room: Room, _ layout: Layout) -> [FindingProblem] {
        guard let item = finding.itemIDs.first.flatMap(layout.item), let named = finding.openingIDs.first,
            let wall = room.opening(named).flatMap({ room.wall($0.wallID) })
        else { return [] }
        return ContainmentRule.openingsCovered(by: item, on: wall, in: room).map {
            FindingProblem("across \($0.opening.id)", clause: "it now hangs across \($0.opening.id) too")
        }
    }

    /// The piece or built-in a surface item misses, and on which side of its top it is.
    private static func surfaceSupported(_ finding: RuleFinding, _ room: Room, _ layout: Layout) -> [FindingProblem] {
        guard let item = finding.itemIDs.first.flatMap(layout.item), item.kind != .ceilingLight,
            let nearest = SurfaceSupportedRule.nearestUnder(item, in: layout.items, room: room)
        else { return [] }
        let isBelow = nearest.top > item.elevation
        return [
            FindingProblem(
                "\(isBelow ? "below" : "above") \(nearest.id)",
                clause: "it is now \(isBelow ? "below" : "above") the top of \(nearest.id)")
        ]
    }

    /// Which side of a bed cannot be reached. A bed at least `wideBedWidth` wide has a finding for each side, left
    /// first; a narrower one and a crib have one, for whichever side is more open.
    private static func passageConnectivity(
        _ finding: RuleFinding, _ identity: FindingIdentity, _ constants: RuleConstants, _ layout: Layout
    ) -> [FindingProblem] {
        guard let bed = finding.itemIDs.first.flatMap(layout.item), bed.kind == .bed || bed.kind == .crib else {
            return []
        }
        guard bed.kind == .bed, bed.size.width >= constants.wideBedWidth else {
            return [FindingProblem("oneSide", clause: "neither side of it can be reached now")]
        }
        let side = identity.occurrence == 0 ? "left" : "right"
        return [FindingProblem("side \(side)", clause: "it is now its \(side) side that cannot be reached")]
    }

    /// The zone with no focal point: zones with no members have identities alike but for `occurrence`.
    private static func focalPointDefined(_ identity: FindingIdentity, _ layout: Layout) -> [FindingProblem] {
        let zones = layout.zones.filter { zone in
            FocalPointDefinedRule.purposes.contains(zone.purpose)
                && layout.items.filter { $0.zoneID == zone.id }.map(\.id).sorted() == identity.itemIDs
        }
        guard zones.indices.contains(identity.occurrence) else { return [] }
        let zone = zones[identity.occurrence]
        return [FindingProblem("zone \(zone.id)", clause: "it is now zone '\(zone.id)' that has no focal point")]
    }

    /// Every window in line with the desk, and whether the desk faces it or backs onto it: the finding names the one
    /// nearest its axis alone.
    private static func deskGlare(_ finding: RuleFinding, _ room: PreparedRoom, _ layout: Layout) -> [FindingProblem] {
        guard let desk = finding.itemIDs.first.flatMap(layout.item) else { return [] }
        let limit = room.constants.deskGlareAngle
        return DeskGlareRule.windowAngles(from: desk, in: room.room).filter { $0.angle <= limit }.map {
            let id = $0.window.id
            return FindingProblem(
                "\($0.isAhead ? "faces" : "backs") \(id)",
                clause: $0.isAhead ? "the desk now faces \(id)" : "the desk now has \(id) behind it",
                isPlain: $0.angle < limit - room.constants.ignoredFindingAngleTolerance)
        }
    }

    /// The two things missing that are not a seat, which the finding names in its items: a ceiling light, and any lamp
    /// at all.
    private static func lightingLayers(_ finding: RuleFinding, _ layout: Layout) -> [FindingProblem] {
        var problems: [FindingProblem] = []
        if !LightingLayersRule.hasCeilingLight(layout) {
            problems.append(FindingProblem("noCeilingLight", clause: "the room now has no ceiling light"))
        }
        if !finding.itemIDs.isEmpty && finding.measurements.isEmpty {
            problems.append(FindingProblem("noLamp", clause: "the room now has no lamp"))
        }
        return problems
    }
}
