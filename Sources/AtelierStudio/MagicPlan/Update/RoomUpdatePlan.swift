import AtelierCore
import Foundation

/// What the owner decides on a room update's review (decision 1043): which of their values to keep where MagicPlan's
/// changed, and which proposed features to bring in. Empty means every default: MagicPlan's values, and the features
/// the table names exactly.
public struct RoomUpdateChoices: Sendable, Equatable {
    /// The values, by the updated room's IDs, whose old value the owner keeps over MagicPlan's new one.
    public var keepOldValues: Set<UnconfirmedValue>
    /// A feature proposal's ID to whether it is brought in, where the owner changed its box.
    public var features: [String: Bool]

    public init(keepOldValues: Set<UnconfirmedValue> = [], features: [String: Bool] = [:]) {
        self.keepOldValues = keepOldValues
        self.features = features
    }

    public static let defaults = RoomUpdateChoices()
}

/// Something of the owner's an update cannot carry, and why: always named, never dropped silently.
public struct DroppedAnswer: Sendable, Equatable {
    /// "window-2's covering".
    public var what: String
    /// "the window is gone".
    public var why: String
}

/// A value the owner may have measured that MagicPlan now gives another number for (decision 1043).
public struct ValueConflict: Sendable, Equatable, Identifiable {
    public var value: UnconfirmedValue
    public var old: Double
    public var new: Double
    /// Whether the owner chose to keep the old value.
    public var keepsOld: Bool

    public var id: UnconfirmedValue { value }
}

/// A room update, planned: the updated room and what changed, for the review and for applying (decisions 1042 to
/// 1045). Pure: built from the house room, the found room and the owner's choices, with no file read.
public struct RoomUpdatePlan: Sendable {
    public enum WallChange: Sendable, Equatable {
        case moved(wallID: String, by: Double)
        case split(wallID: String, into: [String])
        case merged(wallIDs: [String], into: String)
        case added(wallID: String)
        case removed(wallID: String)
    }

    public enum OpeningChange: Sendable, Equatable {
        case moved(openingID: String, by: Double)
        case resized(openingID: String, from: Double, to: Double)
        case added(openingID: String, kind: Opening.Kind, needsSwing: Bool)
        case removed(openingID: String, kind: Opening.Kind)
        case kindChanged(openingID: String, from: Opening.Kind, to: Opening.Kind)
    }

    /// What happens to a feature: a proposal brought in as a new feature, an old feature moved to MagicPlan's place, a
    /// proposal left out, or an old feature MagicPlan lacks.
    public enum FeatureOutcome: Sendable, Equatable {
        case added(featureID: String, proposal: String)
        case moved(featureID: String, proposal: String, by: Double)
        case notBroughtIn(proposal: String)
        case onlyInDrawingRoom(featureID: String)
    }

    /// The first rule that matched the rooms.
    public var match: RoomUpdateMatch
    public var correspondence: RoomCorrespondence
    /// The house room before the update.
    public var before: Room
    /// The updated room, normalized: validated when `issues` is empty.
    public var room: Room
    /// Why the updated room does not validate; Update is off until it does.
    public var issues: [ValidationIssue]
    public var walls: [WallChange]
    /// The old and new ceiling, when they differ by more than a millimeter.
    public var ceiling: (old: Double, new: Double)?
    public var openings: [OpeningChange]
    /// Every proposal MagicPlan places, in its order, and whether it is brought in.
    public var proposals: [FeatureProposal]
    public var accepted: Set<String>
    public var features: [FeatureOutcome]
    /// Wall- and ceiling-mounted objects not brought over.
    public var wallMounted: Int
    /// Placed symbols the table does not name, counted and not brought over.
    public var otherObjects: Int
    public var conflicts: [ValueConflict]
    /// The owner's answers carried: "door-1's swing", "the room's type".
    public var carried: [String]
    public var dropped: [DroppedAnswer]
    public var finishesCarried: [String]
    public var finishesDropped: [DroppedAnswer]
    /// The values still to measure on the updated room, by its IDs.
    public var unconfirmed: [UnconfirmedValue]
    /// MagicPlan's proposals for the updated room, by its IDs: swings for doors still without one, and the type.
    public var magicPlanProposals: MagicPlanProposals
    /// How the old room's openings compare with the new room's (decision 1041, as amended).
    public var openingAgreement: OpeningAgreement

    /// A center or wall moved less than this is unchanged on the review: half a centimeter.
    public static let unchanged = 0.005
    /// Values within a millimeter are the same (decision 1043).
    public static let sameValue = 0.001
    /// An old feature of the same kind whose center is this close to a proposal's is the same feature (decision 1045).
    public static let sameFeature = 0.30

    /// The update of `old`, the validated house room, from `found`, the room a newer plan found for it, with
    /// `oldUnconfirmed`, the values the old room's import record still lists as unmeasured, `reading`, the found room's
    /// fixed objects, and the owner's `choices`.
    public static func make(
        old: Room, oldUnconfirmed: [UnconfirmedValue], found: FoundRoom, reading: FeatureReading,
        match: RoomUpdateMatch, choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        let correspondence = RoomCorrespondence.make(old: old, new: found.room)
        var room = correspondence.aligned
        room.id = old.id
        room.name = old.name
        room.roomType = old.roomType
        room.sourceUID = found.room.sourceUID ?? old.sourceUID
        var carried: [String] = []
        var dropped: [DroppedAnswer] = []
        if old.roomType != .unspecified { carried.append("the room's type") }
        func final(_ value: UnconfirmedValue) -> UnconfirmedValue? {
            switch value {
            case .ceiling: .ceiling
            case .sill(let id): correspondence.openingIDs[id].map { .sill(openingID: $0) }
            case .height(let id): correspondence.openingIDs[id].map { .height(openingID: $0) }
            }
        }
        var unconfirmed = found.unconfirmed.compactMap(final)
        var conflicts: [ValueConflict] = []
        let oldUnmeasured = Set(oldUnconfirmed)
        /// The value to use for `key`: the old one when they agree (and then it is no longer unconfirmed unless it was),
        /// MagicPlan's when the old one was never measured, else the owner's choice, MagicPlan's by default.
        func settle(_ key: UnconfirmedValue, old oldValue: Double, new newValue: Double) -> Double {
            if abs(oldValue - newValue) <= sameValue {
                if !oldUnmeasured.contains(key) { unconfirmed.removeAll { $0 == key } }
                return oldValue
            }
            if oldUnmeasured.contains(key) { return newValue }
            let keepsOld = choices.keepOldValues.contains(key)
            conflicts.append(ValueConflict(value: key, old: oldValue, new: newValue, keepsOld: keepsOld))
            if keepsOld {
                unconfirmed.removeAll { $0 == key }
                return oldValue
            }
            return newValue
        }

        // The ceiling.
        let newCeiling = room.ceilingHeight
        let ceilingValue = settle(.ceiling, old: old.ceilingHeight, new: newCeiling)
        room.ceilingHeight = ceilingValue
        for index in room.walls.indices { room.walls[index].height = ceilingValue }
        let ceiling = abs(old.ceilingHeight - newCeiling) > sameValue ? (old.ceilingHeight, newCeiling) : nil

        // Openings.
        var openingChanges: [OpeningChange] = []
        for index in room.openings.indices {
            let id = room.openings[index].id
            guard let previous = old.opening(id) else { continue }
            var opening = room.openings[index]
            let sameClass = (previous.kind == .window) == (opening.kind == .window)
            if sameClass {
                opening.kind = previous.kind
                opening.swing = previous.isDoor ? previous.swing : nil
                if previous.swing != nil { carried.append("\(id)'s swing") }
                if previous.kind == .closetDoor { carried.append("\(id) as a closet door") }
                if previous.kind == .passage && opening.kind == .passage
                    && found.room.opening(rawID(id, correspondence))?.kind == .door
                {
                    carried.append("\(id) as a passage")
                }
                opening.glazed = opening.isDoor ? previous.glazed : nil
                if previous.glazed != nil, opening.isDoor { carried.append("\(id)'s glass") }
            } else {
                openingChanges.append(.kindChanged(openingID: id, from: previous.kind, to: opening.kind))
                if previous.swing != nil {
                    dropped.append(
                        DroppedAnswer(what: "\(id)'s swing", why: "MagicPlan made it a \(opening.kind.rawValue)"))
                }
            }
            if previous.origin != .inferred { opening.origin = previous.origin ?? opening.origin }
            opening.sillHeight = settle(.sill(openingID: id), old: previous.sillHeight, new: opening.sillHeight)
            opening.height = settle(.height(openingID: id), old: previous.height, new: opening.height)
            if let before = previous.segment(in: old), let after = opening.segment(in: room) {
                let distance = before.midpoint.distance(to: after.midpoint)
                if distance > unchanged { openingChanges.append(.moved(openingID: id, by: distance)) }
            }
            if abs(previous.width - opening.width) > unchanged {
                openingChanges.append(.resized(openingID: id, from: previous.width, to: opening.width))
            }
            room.openings[index] = opening
        }
        for id in correspondence.addedOpenings {
            guard let opening = room.opening(id) else { continue }
            openingChanges.append(.added(openingID: id, kind: opening.kind, needsSwing: opening.isDoor))
        }
        for id in correspondence.removedOpenings {
            guard let opening = old.opening(id) else { continue }
            openingChanges.append(.removed(openingID: id, kind: opening.kind))
        }
        let removed = Set(correspondence.removedOpenings)
        let gone = { (id: String) -> String in
            "the \(old.opening(id).map { Self.noun($0.kind) } ?? "opening") is gone"
        }

        // The main entry.
        if let entry = old.mainEntryID {
            if let opening = room.opening(entry), opening.kind == .door || opening.kind == .passage {
                room.mainEntryID = entry
                carried.append("the main entry")
            } else {
                dropped.append(
                    DroppedAnswer(
                        what: "the main entry, \(entry)",
                        why: removed.contains(entry) ? gone(entry) : "it is no longer a way in"))
            }
        }

        // Coverings.
        var coverings: [OpeningCovering] = []
        for covering in old.coverings ?? [] {
            if let opening = room.opening(covering.openingID), opening.canTakeCovering {
                coverings.append(covering)
                carried.append("\(covering.openingID)'s covering")
            } else {
                dropped.append(
                    DroppedAnswer(
                        what: "\(covering.openingID)'s covering",
                        why: removed.contains(covering.openingID)
                            ? gone(covering.openingID) : "it can no longer take a covering"))
            }
        }
        room.coverings = coverings.isEmpty ? nil : coverings

        // The peak.
        if let peak = old.ceilingPeakHeight {
            let highest = room.openings.map { $0.sillHeight + $0.height }.max() ?? 0
            if peak >= room.ceilingHeight - 1e-9 && peak >= highest - 1e-9 {
                room.ceilingPeakHeight = peak
                carried.append("the ceiling's highest point")
            } else {
                dropped.append(
                    DroppedAnswer(what: "the ceiling's highest point", why: "it is below the new ceiling or an opening")
                )
            }
        }

        // Finishes (decision 1044, amending 769).
        var finishesCarried: [String] = []
        var finishesDropped: [DroppedAnswer] = []
        if let surfaces = old.surfaces {
            var kept = RoomSurfaces(floor: surfaces.floor, walls: surfaces.walls)
            if surfaces.floor != nil { finishesCarried.append("floor") }
            if surfaces.walls != nil { finishesCarried.append("walls") }
            for entry in surfaces.wallFinishes {
                if correspondence.isOneToOne(entry.wallID) {
                    kept.wallFinishes.append(entry)
                    finishesCarried.append(entry.wallID)
                } else {
                    finishesDropped.append(
                        DroppedAnswer(what: "\(entry.wallID)'s finish", why: wallFate(entry.wallID, correspondence)))
                }
            }
            room.surfaces = kept.isEmpty ? nil : kept
        }

        // Fixed features (decision 1045).
        var features = old.fixedFeatures
        var outcomes: [FeatureOutcome] = []
        var accepted = Set<String>()
        var claimed = Set<String>()
        var proposals = reading.proposals
        var featureNumbers: [FixedFeature.Kind: Int] = [:]
        for kind in FixedFeature.Kind.allCases {
            featureNumbers[kind] =
                old.fixedFeatures.compactMap { RoomCorrespondence.number(in: $0.id, kind: kind.rawValue) }.max() ?? 0
        }
        for index in proposals.indices {
            proposals[index].feature.footprint.center = proposals[index].feature.footprint.center + correspondence.shift
            let proposal = proposals[index]
            let isIn = proposal.placement == .placed && (choices.features[proposal.id] ?? proposal.isCheckedByDefault)
            let twin = features.indices.filter { !claimed.contains(features[$0].id) }.filter {
                features[$0].kind == proposal.feature.kind
                    && features[$0].footprint.center.distance(to: proposal.feature.footprint.center) <= sameFeature
            }.min {
                features[$0].footprint.center.distance(to: proposal.feature.footprint.center)
                    < features[$1].footprint.center.distance(to: proposal.feature.footprint.center)
            }
            if let twin { claimed.insert(features[twin].id) }
            guard isIn else {
                outcomes.append(.notBroughtIn(proposal: proposal.id))
                continue
            }
            accepted.insert(proposal.id)
            if let twin {
                let distance = features[twin].footprint.center.distance(to: proposal.feature.footprint.center)
                features[twin].footprint = proposal.feature.footprint
                if features[twin].origin != .annotated {
                    features[twin].height = proposal.feature.height
                    features[twin].origin = proposal.feature.origin
                }
                outcomes.append(.moved(featureID: features[twin].id, proposal: proposal.id, by: distance))
            } else {
                let kind = proposal.feature.kind
                let n = (featureNumbers[kind] ?? 0) + 1
                featureNumbers[kind] = n
                var feature = proposal.feature
                feature.id = "\(kind.rawValue)-\(n)"
                features.append(feature)
                outcomes.append(.added(featureID: feature.id, proposal: proposal.id))
            }
        }
        for feature in old.fixedFeatures where !claimed.contains(feature.id) {
            outcomes.append(.onlyInDrawingRoom(featureID: feature.id))
        }
        let outline = room.outlinePolygon
        room.fixedFeatures = features.filter { feature in
            guard outline.contains(feature.footprint.shape, tolerance: 0.01) else {
                dropped.append(DroppedAnswer(what: feature.id, why: "the new outline no longer holds it"))
                outcomes.removeAll {
                    switch $0 {
                    case .onlyInDrawingRoom(let id), .added(let id, _), .moved(let id, _, _): id == feature.id
                    case .notBroughtIn: false
                    }
                }
                return false
            }
            return true
        }

        // MagicPlan's proposals, by the updated room's IDs, for doors still without a swing.
        var magicPlanProposals = MagicPlanProposals(roomType: found.proposals.roomType, swings: [:])
        for (rawID, swing) in found.proposals.swings {
            guard let id = correspondence.openingIDs[rawID], let opening = room.opening(id), opening.isDoor,
                opening.swing == nil
            else { continue }
            magicPlanProposals.swings[id] = swing
        }

        let (normalized, issues) = room.normalized()
        var seen = Set<UnconfirmedValue>()
        unconfirmed = unconfirmed.filter { seen.insert($0).inserted }
        return RoomUpdatePlan(
            match: match, correspondence: correspondence, before: old, room: normalized, issues: issues,
            walls: wallChanges(old: old, correspondence: correspondence), ceiling: ceiling, openings: openingChanges,
            proposals: proposals, accepted: accepted, features: outcomes, wallMounted: reading.wallMounted,
            otherObjects: reading.others,
            conflicts: conflicts, carried: carried, dropped: dropped, finishesCarried: finishesCarried,
            finishesDropped: finishesDropped, unconfirmed: unconfirmed, magicPlanProposals: magicPlanProposals,
            openingAgreement: OpeningAgreement.of(old: old, correspondence: correspondence))
    }

    /// The walls' changes, old walls first in the old room's order, then the walls added.
    static func wallChanges(old: Room, correspondence: RoomCorrespondence) -> [WallChange] {
        var changes: [WallChange] = []
        var mergedInto = Set<String>()
        for wall in old.walls {
            let sources = correspondence.wallSources[wall.id] ?? []
            if sources.isEmpty {
                changes.append(.removed(wallID: wall.id))
            } else if sources.count > 1 {
                changes.append(.split(wallID: wall.id, into: sources.sorted()))
            } else if let target = correspondence.wallTargets[sources[0]], target.count > 1 {
                guard mergedInto.insert(sources[0]).inserted else { continue }
                changes.append(.merged(wallIDs: target.sorted(), into: sources[0]))
            } else if let new = correspondence.aligned.wall(sources[0]) {
                let line = wall.segment
                let offset =
                    [new.start, new.end].map { point -> Double in
                        let along = (point - line.a).dot(line.direction)
                        return (line.a + line.direction * along).distance(to: point)
                    }.max() ?? 0
                if offset > unchanged { changes.append(.moved(wallID: wall.id, by: offset)) }
            }
        }
        for wall in correspondence.aligned.walls where correspondence.wallTargets[wall.id] == nil {
            changes.append(.added(wallID: wall.id))
        }
        return changes
    }

    /// Why an old wall's reference cannot stay: it split, merged with another, or has no match.
    static func wallFate(_ wallID: String, _ correspondence: RoomCorrespondence) -> String {
        let sources = correspondence.wallSources[wallID] ?? []
        if sources.isEmpty { return "the wall is gone" }
        if sources.count > 1 { return "the wall split" }
        return "the wall merged with another"
    }

    static func noun(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "door"
        case .window: "window"
        case .passage: "passage"
        case .closetDoor: "closet door"
        }
    }

    /// The importer's ID of the opening named `id` in the updated room.
    private static func rawID(_ id: String, _ correspondence: RoomCorrespondence) -> String {
        correspondence.openingIDs.first { $0.value == id }?.key ?? id
    }
}

/// How the house room's openings compare with the found room's, shown beside the match (decision 1041, as amended): an
/// opening whose `sourceUID` the new room has agrees; one gone from the new room is removed and counts against nothing;
/// one whose place the new room holds with an opening of another uid disagrees, which is what suggests a wrong match.
public struct OpeningAgreement: Sendable, Equatable {
    public var agree: Int
    public var removed: Int
    public var disagree: Int

    public init(agree: Int, removed: Int, disagree: Int) {
        self.agree = agree
        self.removed = removed
        self.disagree = disagree
    }

    /// The comparison of `old`'s openings with the aligned room of `correspondence`: an old opening matched by its
    /// `sourceUID` agrees; an unmatched old opening with a uid disagrees when an opening of the same class (a window
    /// with a window, anything else with anything else) of another uid stands within `SourceUIDMatcher.centerTolerance`
    /// of its place and was matched to no old opening, else it is removed; an old opening without a uid, matched by
    /// position or not, neither agrees nor disagrees, and counts as removed when unmatched.
    public static func of(old: Room, correspondence: RoomCorrespondence) -> OpeningAgreement {
        let new = correspondence.aligned
        let matched = Set(correspondence.matchedOpenings)
        var agree = 0
        var removed = 0
        var disagree = 0
        for opening in old.openings {
            if matched.contains(opening.id) {
                if opening.sourceUID != nil && !correspondence.matchedByPosition.contains(opening.id) { agree += 1 }
                continue
            }
            guard let uid = opening.sourceUID, let span = opening.segment(in: old) else {
                removed += 1
                continue
            }
            let center = span.midpoint
            let rival = new.openings.contains { other in
                guard !matched.contains(other.id), (other.kind == .window) == (opening.kind == .window),
                    let otherUID = other.sourceUID, otherUID != uid, let otherSpan = other.segment(in: new)
                else { return false }
                return otherSpan.midpoint.distance(to: center) <= SourceUIDMatcher.centerTolerance
            }
            if rival { disagree += 1 } else { removed += 1 }
        }
        return OpeningAgreement(agree: agree, removed: removed, disagree: disagree)
    }
}
