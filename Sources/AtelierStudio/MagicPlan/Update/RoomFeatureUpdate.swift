import AtelierCore
import Foundation

/// The fixed features of a room and of each of its closets updated from a plan, each part as `FeatureUpdate` does a room
/// (decisions 1815 to 1817): a closet is a room of its own outline and ceiling, and the plan's object belongs to the part
/// whose found room lists it.
struct RoomFeatureUpdate {
    struct Part {
        var closetID: String
        /// The closet before and after as a room (`Closet.space(in:)`).
        var before: Room
        var after: Room
        var reading: FeatureReading
        var update: FeatureUpdate
    }

    /// The updated room with every part's features.
    var room: Room
    /// The room's own part.
    var own: FeatureUpdate
    /// Each closet the plan has, in the room's order.
    var closets: [Part]

    /// `room`, the updated room with everything but its features settled, with the features of `old` updated: the room's
    /// from `reading`, and each closet's that `found` names, by its ID, from `closetReading.features` at that index. A
    /// closet the plan does not have keeps what `room` has in it. The rest is as for `FeatureUpdate.make`.
    static func make(
        old: Room, room: Room, reading: FeatureReading, closets found: [String: Int], closetReading: ClosetReading,
        shift: Vec2, usedIDs: Set<String>, facing: [String: [String]] = [:], unread: [String] = [],
        moved: [String: MovedFinish] = [:], earlier: [String: FeatureProposal]? = nil,
        history: FeatureHistory = .none, rereading: Bool = false, choices: RoomUpdateChoices
    ) -> RoomFeatureUpdate {
        let theRoom = "the room"
        let readings = closetReading.features
        /// Each closet of the updated room that the plan has, with its objects placed in it.
        let known = (room.closets ?? []).compactMap { closet -> (closet: Closet, index: Int, placed: FeatureReading)? in
            guard let index = found[closet.id], let reading = readings[index] else { return nil }
            return (closet, index, reading.moved(by: shift).fitted(to: closet, in: room))
        }
        /// Whether each object of a part is chosen, which its default never does while it is new to that part.
        func isChosen(_ proposal: FeatureProposal) -> Bool {
            proposal.placement == .placed && (choices.features[proposal.id] ?? proposal.isCheckedByDefault)
        }
        var places: [String: (part: Int?, elsewhere: FeatureElsewhere)] = [:]
        for proposal in reading.proposals {
            guard let uid = proposal.feature.sourceUID else { continue }
            places[uid] = (nil, FeatureElsewhere(place: theRoom, isBroughtIn: isChosen(proposal)))
        }
        for (index, reading) in readings {
            let part = known.first { $0.index == index }
            let title =
                part.map { ClosetText.title($0.closet) }
                ?? closetReading.proposals.first { $0.foundIndex == index }?.closet.name ?? "a closet of the plan"
            for proposal in part?.placed.proposals ?? reading.proposals {
                guard let uid = proposal.feature.sourceUID else { continue }
                places[uid] = (
                    index, FeatureElsewhere(place: title, isBroughtIn: part != nil && isChosen(proposal))
                )
            }
        }
        /// What the other parts have, seen from the part `index`, `nil` for the room's own.
        func elsewhere(from index: Int?) -> [String: FeatureElsewhere] {
            places.filter { $0.value.part != index }.mapValues(\.elsewhere)
        }
        /// `moved` with the finishes of the objects the other parts of the old room have.
        func finishes(from closetID: String?) -> [String: MovedFinish] {
            var finishes = moved
            let parts =
                [(id: String?.none, name: theRoom, features: old.fixedFeatures)]
                + (old.closets ?? []).map { ($0.id, ClosetText.title($0), $0.fixedFeatures ?? []) }
            for part in parts where part.id != closetID {
                for feature in part.features where feature.bodyFinish != nil || feature.counterFinish != nil {
                    guard let uid = feature.sourceUID else { continue }
                    finishes[uid] = MovedFinish(
                        kind: feature.kind, body: feature.bodyFinish, counter: feature.counterFinish, room: part.name)
                }
            }
            return finishes
        }

        var used = usedIDs.union(old.allFixedFeatures.map(\.id)).union(room.allFixedFeatures.map(\.id))
            .union(room.openings.map(\.id)).union((room.closets ?? []).map(\.id))
        let own = FeatureUpdate.make(
            old: old, room: room, reading: reading, shift: shift, usedIDs: used, facing: facing, unread: unread,
            moved: finishes(from: nil), earlier: earlier, history: history, rereading: rereading,
            elsewhere: elsewhere(from: nil), choices: choices)
        var result = RoomFeatureUpdate(room: room, own: own, closets: [])
        result.room.fixedFeatures = own.features
        used.formUnion(own.features.map(\.id))
        for (closet, index, _) in known {
            guard let reading = readings[index],
                let position = result.room.closets?.firstIndex(where: { $0.id == closet.id })
            else { continue }
            var bare = closet
            bare.fixedFeatures = nil
            // A closet new to the room has nothing in it yet.
            let before = (old.closet(closet.id) ?? bare).space(in: old)
            var after = bare.space(in: room)
            let update = FeatureUpdate.make(
                old: before, room: after, reading: reading, shift: shift, usedIDs: used, facing: facing,
                unread: unread, moved: finishes(from: closet.id), earlier: earlier, history: history,
                rereading: rereading, elsewhere: elsewhere(from: index),
                placing: { $0.fitted(to: closet, in: room) }, choices: choices)
            after.fixedFeatures = update.features
            used.formUnion(update.features.map(\.id))
            result.room.closets?[position].fixedFeatures = update.features.isEmpty ? nil : update.features
            result.closets.append(
                Part(closetID: closet.id, before: before, after: after, reading: reading, update: update))
        }
        result.dropRepeatedUIDs(of: reading)
        return result
    }

    /// An object brought into one part of the room and kept in another is two of the room's features, and only the one
    /// the plan has there keeps its uid.
    private mutating func dropRepeatedUIDs(of reading: FeatureReading) {
        let uids = Dictionary(grouping: room.allFixedFeatures.compactMap(\.sourceUID), by: { $0 })
        let repeated = Set(uids.filter { $0.value.count > 1 }.keys)
        guard !repeated.isEmpty else { return }
        func drop(_ features: inout [FixedFeature], knowing own: Set<String>) {
            for index in features.indices {
                guard let uid = features[index].sourceUID, repeated.contains(uid), !own.contains(uid) else { continue }
                features[index].sourceUID = nil
            }
        }
        drop(&room.fixedFeatures, knowing: reading.furnitureUIDs)
        own.features = room.fixedFeatures
        for position in (room.closets ?? []).indices {
            guard var features = room.closets?[position].fixedFeatures else { continue }
            let part = closets.firstIndex { $0.closetID == room.closets?[position].id }
            drop(&features, knowing: part.map { closets[$0].reading.furnitureUIDs } ?? [])
            room.closets?[position].fixedFeatures = features
            if let part {
                closets[part].update.features = features
                closets[part].after.fixedFeatures = features
            }
        }
    }

    /// Each closet's part as a plan of its own, for those with anything to say.
    func plans(match: RoomUpdateMatch, isRereading: Bool) -> [ClosetFeaturePlan] {
        closets.compactMap { part in
            guard
                !part.reading.proposals.isEmpty || !part.before.fixedFeatures.isEmpty || part.reading.wallMounted > 0
                    || part.reading.others > 0
            else { return nil }
            let same = RoomCorrespondence.identity(of: part.before)
            let update = part.update
            var plan = RoomUpdatePlan(
                match: match, correspondence: same, before: part.before, room: part.after, issues: [], walls: [],
                ceiling: nil, openings: [], proposals: update.proposals, accepted: update.accepted,
                features: update.outcomes, featureRemovalDefaults: update.removalDefaults,
                uncheckedFeatures: update.unchecked, settledFeatures: update.settled, matchedFeatures: update.matches,
                finishesTaken: update.finishesTaken, finishesKept: update.finishesKept,
                movedWithWall: update.movedWithWall, slidIn: update.slidIn, lowered: update.lowered,
                wallMounted: part.reading.wallMounted, otherObjects: part.reading.others, conflicts: [], carried: [],
                dropped: update.dropped, finishesCarried: [], finishesDropped: [], unconfirmed: [],
                magicPlanProposals: .none, openingAgreement: OpeningAgreement(agree: 0, removed: 0, disagree: 0),
                isRereading: isRereading)
            plan.nowIn = update.nowIn
            plan.isCloset = true
            let title = room.closet(part.closetID).map(ClosetText.title) ?? part.closetID
            return ClosetFeaturePlan(closetID: part.closetID, title: title, plan: plan)
        }
    }
}

extension FeatureReading {
    /// `own`, a room's reading, and `closets`, its closets' by index, with each uid that two of them have taken off
    /// their proposals: it matches nothing in either (decision 1817).
    static func settingApart(_ own: FeatureReading, _ closets: inout [Int: FeatureReading]) -> FeatureReading {
        var seen = Set<String>()
        var shared = Set<String>()
        for reading in [own] + closets.values {
            for uid in reading.furnitureUIDs where !seen.insert(uid).inserted { shared.insert(uid) }
        }
        guard !shared.isEmpty else { return own }
        for index in closets.keys { closets[index] = closets[index]?.settingApart(shared) }
        return own.settingApart(shared)
    }

    private func settingApart(_ shared: Set<String>) -> FeatureReading {
        var reading = self
        reading.sharedUIDs = shared.intersection(furnitureUIDs)
        for index in reading.proposals.indices {
            guard let uid = reading.proposals[index].feature.sourceUID, shared.contains(uid) else { continue }
            reading.proposals[index].feature.sourceUID = nil
            reading.sharedProposals.insert(reading.proposals[index].id)
        }
        return reading
    }
}
