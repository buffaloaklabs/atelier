import AtelierCore
import Foundation

extension FixedFeature.Kind {
    /// The kinds of old feature a proposal of this kind may be (decision 1375): a built-in and the cabinet kinds are one
    /// family, since cabinets came in as `builtIn` before they had kinds; any other kind is alone.
    var updateFamily: Set<FixedFeature.Kind> {
        self == .builtIn || isCabinetry ? Set(Self.allCases.filter { $0 == .builtIn || $0.isCabinetry }) : [self]
    }
}

/// Where else in the room the plan has an object, "Made-up Closet" or "the room", and whether it is brought in there.
struct FeatureElsewhere: Equatable {
    var place: String
    var isBroughtIn: Bool
}

/// What a room update does with the room's fixed features (decisions 1045, 1055 and 1375).
struct FeatureUpdate {
    /// The updated room's features: the old ones kept, in their order, then those added.
    var features: [FixedFeature]
    /// The proposals in the updated room's frame and under its ceiling.
    var proposals: [FeatureProposal]
    var accepted = Set<String>()
    var outcomes: [RoomUpdatePlan.FeatureOutcome] = []
    /// What each removal's box shows with no choice made of it, by the feature's ID.
    var removalDefaults: [String: Bool] = [:]
    /// Why a proposal's box starts unchecked and `--accept-features` leaves it out, by the proposal's ID.
    var unchecked: [String: RoomUpdatePlan.FeatureOutcome.UncheckedReason] = [:]
    /// The proposals that ask nothing: each is a feature of the owner's that MagicPlan has not changed.
    var settled = Set<String>()
    /// A proposal's ID to the ID of the old feature it is.
    var matches: [String: String] = [:]
    var finishesTaken: [String: String] = [:]
    /// An added feature's ID to the room it came from and the finish it had there, in words.
    var finishesKept: [String: String] = [:]
    var movedWithWall: [String: Double] = [:]
    var slidIn: [String: Double] = [:]
    var lowered: [String] = []
    var dropped: [DroppedAnswer] = []
    /// An old feature's ID to where the plan now has it, another part of the same room, in words (decision 1817).
    var nowIn: [String: String] = [:]

    /// The features of `old` updated from `reading`, whose proposals `shift` moves into the old frame, for `room`, the
    /// updated room with its outline, walls and ceiling settled. `facing` holds the variants with a focal point on each
    /// feature, `unread` the variants whose layout cannot be read, and `moved` the finishes that objects new to the
    /// room had in another room, by uid. `earlier` holds the proposals of the plan the room last came from, by uid and in
    /// the old frame, `nil` when there is none to read, and `history` what the room's history says of its features.
    ///
    /// When `rereading` the room's own plan (decision 1376) a proposal comes in only when `choices` names it, a feature
    /// already matched changes only when it is a `builtIn` that becomes the cabinet it is, which then takes the plan's
    /// place, size and height too, and nothing is taken out.
    ///
    /// `placing` fits the proposals, in the old frame, to a closet, whose features are updated as a room's are (decision
    /// 1816), and `elsewhere` holds the uids the plan has in another part of the room: what that part is called, and
    /// whether the object is brought in there.
    static func make(
        old: Room, room: Room, reading: FeatureReading, shift: Vec2, usedIDs: Set<String>,
        facing: [String: [String]], unread: [String], moved: [String: MovedFinish] = [:],
        earlier: [String: FeatureProposal]? = nil, history: FeatureHistory = .none, rereading: Bool = false,
        elsewhere: [String: FeatureElsewhere] = [:], placing: (FeatureReading) -> FeatureReading = { $0 },
        choices: RoomUpdateChoices
    ) -> FeatureUpdate {
        let shifted = reading.moved(by: shift)
        let read = shifted.proposals
        var update = FeatureUpdate(features: old.fixedFeatures, proposals: placing(shifted).proposals)
        var fitted = Set<String>()
        for index in update.proposals.indices {
            hang(&update.proposals[index].feature, under: room.ceilingHeight)
            if fit(&update.proposals[index].feature, under: room.ceilingHeight) {
                fitted.insert(update.proposals[index].id)
            }
        }
        let twins = twins(of: update.proposals, among: old.fixedFeatures, inPlan: reading.furnitureUIDs)
        for (index, proposal) in update.proposals.enumerated() where proposal.placement == .placed {
            guard let twin = twins[index].map({ old.fixedFeatures[$0] }) else {
                update.unchecked[proposal.id] =
                    whyUnchecked(proposal.feature, newTo: old, history: history)
                    ?? (reading.sharedProposals.contains(proposal.id) ? .sharedID : nil)
                continue
            }
            let isKept = history.builtInByHand.contains(twin.id) && becomes(proposal.feature, twin)
            guard !rereading, twin.origin == .annotated, let uid = twin.sourceUID, uid == proposal.feature.sourceUID
            else {
                if isKept { update.unchecked[proposal.id] = .yourKind }
                continue
            }
            let was = earlier?[uid]
            if isSame(proposal.feature, twin) || was.map({ isUnchanged(read[index], since: $0) }) == true {
                if isKept {
                    update.unchecked[proposal.id] = .yourKind
                } else if !becomes(proposal.feature, twin) {
                    update.settled.insert(proposal.id)
                }
            } else {
                update.unchecked[proposal.id] = was == nil ? .yoursWithNoEarlierPlan : .yoursAndMoved
            }
        }
        update.bringIn(
            twins: twins, numbers: FeatureNumbers(room: old, usedIDs: usedIDs.union(room.openings.map(\.id))),
            inPlan: reading.furnitureUIDs, rereading: rereading, choices: choices)
        if rereading {
            for (index, feature) in old.fixedFeatures.enumerated() where !twins.values.contains(index) {
                update.outcomes.append(.onlyInDrawingRoom(featureID: feature.id))
            }
        } else {
            update.settleUnmatched(
                of: old, claimed: Set(twins.values), reading: reading, facing: facing, unread: unread,
                removedUIDs: history.removedUIDs, elsewhere: elsewhere, choices: choices)
            update.keepInside(room, old: old)
        }
        update.keepMovedFinishes(moved)
        update.takeRunFinishes(walls: room.walls)
        for index in update.features.indices { _ = fit(&update.features[index], under: room.openingLimit) }
        update.noteLowered(old: old, ceiling: room.ceilingHeight, fitted: fitted)
        return update
    }

    // MARK: Matching

    /// The old feature each placed proposal is, both by index: the one with its uid; then, of the pairs left, the
    /// nearest first, an old feature of the proposal's `updateFamily` within `RoomUpdatePlan.sameFeature` whose own uid,
    /// if any, is gone from the plan. A cabinet that hangs is never one that stands: the one is over the other.
    private static func twins(
        of proposals: [FeatureProposal], among old: [FixedFeature], inPlan uids: Set<String>
    ) -> [Int: Int] {
        // Only a placed proposal can be an old feature (decision 1055).
        let placed = proposals.indices.filter { proposals[$0].placement == .placed }
        var twins: [Int: Int] = [:]
        for index in placed {
            guard let uid = proposals[index].feature.sourceUID else { continue }
            if let twin = old.firstIndex(where: { $0.sourceUID == uid }) { twins[index] = twin }
        }
        var claimed = Set(twins.values)
        var pairs: [(distance: Double, proposal: Int, feature: Int)] = []
        for index in placed where twins[index] == nil {
            let proposal = proposals[index].feature
            for (candidate, feature) in old.enumerated() where !claimed.contains(candidate) {
                guard proposal.kind.updateFamily.contains(feature.kind), sharesLevel(proposal, feature),
                    feature.sourceUID.map({ !uids.contains($0) }) ?? true
                else { continue }
                let distance = feature.footprint.center.distance(to: proposal.footprint.center)
                if distance <= RoomUpdatePlan.sameFeature { pairs.append((distance, index, candidate)) }
            }
        }
        for pair in pairs.sorted(by: { ($0.distance, $0.proposal, $0.feature) < ($1.distance, $1.proposal, $1.feature) }
        )
        where twins[pair.proposal] == nil && !claimed.contains(pair.feature) {
            twins[pair.proposal] = pair.feature
            claimed.insert(pair.feature)
        }
        return twins
    }

    /// Whether both hang or both stand, for a proposal of the cabinet family; true when the old one does not say, and
    /// for every other kind.
    private static func sharesLevel(_ proposal: FixedFeature, _ old: FixedFeature) -> Bool {
        guard proposal.kind.updateFamily.count > 1 else { return true }
        // A wall cabinet by kind too: one the owner said blocks the floor is still the one the plan hangs.
        func hangs(_ feature: FixedFeature) -> Bool { feature.kind == .wallCabinet || feature.hangs }
        if old.kind == .builtIn, !old.blocksFloor, old.elevation == nil { return true }
        return hangs(proposal) == hangs(old)
    }

    // MARK: The owner's changes (decisions 1726 and 1727)

    /// Why `proposal`, an object the room does not have, starts unchecked: the owner took it out, or may have, or it
    /// stands where one they added does.
    private static func whyUnchecked(
        _ proposal: FixedFeature, newTo old: Room, history: FeatureHistory
    ) -> RoomUpdatePlan.FeatureOutcome.UncheckedReason? {
        if proposal.sourceUID.map(history.removedUIDs.contains) == true { return .removedByHand }
        let added = old.fixedFeatures.first { feature in
            feature.origin == .annotated && feature.sourceUID == nil
                && min(feature.top, proposal.top) - max(feature.bottom, proposal.bottom) > 0.01
                && feature.footprint.shape.overlaps(proposal.footprint.shape, tolerance: 0.01)
        }
        if let added { return .overlaps(featureID: added.id) }
        return history.hasUnreadLines ? .historyUnread : nil
    }

    /// Whether `proposal` and `feature` have the same place and size, within `RoomUpdatePlan.unchanged`.
    private static func isSame(_ proposal: FixedFeature, _ feature: FixedFeature) -> Bool {
        hasSameFootprint(proposal, feature) && abs(proposal.height - feature.height) <= RoomUpdatePlan.unchanged
            && abs(proposal.bottom - feature.bottom) <= RoomUpdatePlan.unchanged
    }

    /// Whether MagicPlan has `proposal` where the earlier plan had it and as large. A height the plan does not give is
    /// Drawing Room's own and says nothing.
    private static func isUnchanged(_ proposal: FeatureProposal, since earlier: FeatureProposal) -> Bool {
        earlier.placement != .noPosition && hasSameFootprint(proposal.feature, earlier.feature)
            && (!proposal.heightFromFile || !earlier.heightFromFile
                || abs(proposal.feature.height - earlier.feature.height) <= RoomUpdatePlan.unchanged)
    }

    private static func hasSameFootprint(_ a: FixedFeature, _ b: FixedFeature) -> Bool {
        let (a, b) = (a.footprint, b.footprint)
        let turn = abs(Angle.normalized(a.yawDegrees - b.yawDegrees))
        return a.center.distance(to: b.center) <= RoomUpdatePlan.unchanged
            && abs(a.width - b.width) <= RoomUpdatePlan.unchanged
            && abs(a.depth - b.depth) <= RoomUpdatePlan.unchanged && min(turn, 360 - turn) <= 1
    }

    // MARK: Outcomes

    /// Adds each accepted proposal or gives its place to the old feature it is.
    private mutating func bringIn(
        twins: [Int: Int], numbers: FeatureNumbers, inPlan uids: Set<String>, rereading: Bool,
        choices: RoomUpdateChoices
    ) {
        var numbers = numbers
        for (index, proposal) in proposals.enumerated() {
            let twin = twins[index]
            if let twin { matches[proposal.id] = features[twin].id }
            if settled.contains(proposal.id), let twin {
                outcomes.append(.keptAsYours(featureID: features[twin].id))
                continue
            }
            let isOffered = !rereading || twin.map { Self.becomes(proposal.feature, features[$0]) } ?? true
            guard proposal.placement == .placed, isOffered,
                choices.features[proposal.id]
                    ?? (!rereading && proposal.isCheckedByDefault && unchecked[proposal.id] == nil)
            else {
                outcomes.append(.notBroughtIn(proposal: proposal.id))
                continue
            }
            accepted.insert(proposal.id)
            if let twin {
                let distance = features[twin].footprint.center.distance(to: proposal.feature.footprint.center)
                let why = unchecked[proposal.id]
                features[twin] = Self.updated(
                    features[twin], from: proposal.feature, inPlan: uids,
                    takingPlace: why == .yoursAndMoved || why == .yoursWithNoEarlierPlan)
                outcomes.append(.moved(featureID: features[twin].id, proposal: proposal.id, by: distance))
            } else {
                let feature = numbers.named(proposal.feature)
                features.append(feature)
                outcomes.append(.added(featureID: feature.id, proposal: proposal.id))
            }
        }
    }

    /// Whether `old`, a built-in from before cabinets had kinds, becomes the cabinet `proposal` is. `updated` then gives
    /// it the proposal's kind and, unless the owner confirmed it, its place, size and height as well.
    static func becomes(_ proposal: FixedFeature, _ old: FixedFeature) -> Bool {
        old.kind == .builtIn && proposal.kind.isCabinetry && (old.counterFinish == nil || proposal.kind.takesCounter)
    }

    /// `old` as `proposal` gives it, in an update and a rereading alike: the plan's footprint, height, level and origin,
    /// with the old ID and finishes. One the owner confirmed or changed keeps all of those and takes only a kind and a
    /// uid (decision 1055), unless they chose MagicPlan's (`takesPlace`), which gives it MagicPlan's kind too where its
    /// finishes allow (decision 1726).
    private static func updated(
        _ old: FixedFeature, from proposal: FixedFeature, inPlan uids: Set<String>, takingPlace takesPlace: Bool
    ) -> FixedFeature {
        var feature = old
        if becomes(proposal, feature)
            || takesPlace && proposal.kind.updateFamily.contains(feature.kind)
                && (feature.counterFinish == nil || proposal.kind.takesCounter)
        {
            feature.kind = proposal.kind
        }
        // A uid gone from the plan names nothing any more.
        if feature.sourceUID.map({ !uids.contains($0) }) ?? true {
            feature.sourceUID = proposal.sourceUID ?? feature.sourceUID
        }
        guard feature.origin != .annotated || takesPlace else { return feature }
        feature.footprint = proposal.footprint
        feature.height = proposal.height
        feature.blocksFloor = proposal.blocksFloor
        feature.elevation = proposal.elevation
        feature.origin = proposal.origin
        return feature
    }

    /// Takes out each old feature no proposal is and whose uid no furniture of the found room has, unless the owner
    /// keeps it, a layout faces it, a layout that cannot be read may, or `choices.gone` leaves it; the others stay, each
    /// with why. One the owner keeps is theirs from then on: it loses its uid, so the next update does not ask again. One
    /// they confirmed or changed stays, uid and all, until they choose (decision 1727). `removedUIDs` are the objects
    /// they took out by hand, which are no other's redrawing. A plan that was not read takes out nothing
    /// (`FeatureReading.isRead`). One the plan now has in another part of the room, as `elsewhere` says, goes only when
    /// it is brought in there, and one whose uid two parts of the room have stays.
    private mutating func settleUnmatched(
        of old: Room, claimed: Set<Int>, reading: FeatureReading, facing: [String: [String]], unread: [String],
        removedUIDs: Set<String>, elsewhere: [String: FeatureElsewhere], choices: RoomUpdateChoices
    ) {
        var removed = Set<String>()
        let uids = Set(old.fixedFeatures.compactMap(\.sourceUID)).union(removedUIDs)
        for (index, feature) in old.fixedFeatures.enumerated() where !claimed.contains(index) {
            guard let uid = feature.sourceUID, reading.isRead else {
                outcomes.append(.onlyInDrawingRoom(featureID: feature.id))
                continue
            }
            nowIn[feature.id] = elsewhere[uid]?.place
            if reading.sharedUIDs.contains(uid) {
                nowIn[feature.id] = nil
                outcomes.append(.keptAmbiguous(featureID: feature.id))
            } else if reading.furnitureUIDs.contains(uid) {
                let proposal = proposals.first { $0.feature.sourceUID == uid }
                outcomes.append(.keptUnplaced(featureID: feature.id, placement: proposal?.placement))
            } else if let variants = facing[feature.id], !variants.isEmpty {
                outcomes.append(.keptThoughGone(featureID: feature.id, namedBy: variants))
            } else if !unread.isEmpty {
                outcomes.append(.keptUnread(featureID: feature.id, unread: unread))
            } else {
                let isYours = feature.origin == .annotated
                let isRedrawn =
                    elsewhere[uid].map { !$0.isBroughtIn }
                    ?? (choices.gone == .removeUnlessRedrawn && mayBeRedrawn(feature, knownUIDs: uids))
                // With `.leave` there is no box to have a default, but for one the owner changed.
                if isYours || choices.gone != .leave { removalDefaults[feature.id] = !isYours && !isRedrawn }
                if choices.removals[feature.id] == false {
                    outcomes.append(.keptThoughGone(featureID: feature.id, namedBy: []))
                    features[index].sourceUID = nil
                } else if choices.removals[feature.id] == nil, isYours {
                    outcomes.append(.goneButYours(featureID: feature.id))
                } else if choices.removals[feature.id] == nil, choices.gone == .leave {
                    outcomes.append(.leftThoughGone(featureID: feature.id))
                } else if choices.removals[feature.id] == nil, isRedrawn {
                    outcomes.append(.perhapsRedrawn(featureID: feature.id))
                } else {
                    outcomes.append(.removed(featureID: feature.id))
                    removed.insert(feature.id)
                }
            }
        }
        features.removeAll { removed.contains($0.id) }
    }

    /// Whether a proposal left out may be `feature`, gone from the plan, drawn again: one new to the room, whose
    /// `updateFamily` has its kind, placed by the plan or not. One the plan cannot place has no match, so its uid, among
    /// `uids`, those of the room's features before the update and of those taken out by hand, says whether it is known.
    private func mayBeRedrawn(_ feature: FixedFeature, knownUIDs uids: Set<String>) -> Bool {
        proposals.contains { proposal in
            matches[proposal.id] == nil && !accepted.contains(proposal.id)
                && !(proposal.feature.sourceUID.map(uids.contains) ?? false)
                && proposal.feature.kind.updateFamily.contains(feature.kind)
        }
    }

    /// Brings each feature the new outline no longer holds back inside: one the plan places takes the plan's footprint,
    /// brought in or not, since its wall moved; any other is slid in when it is at most `FeatureDefaults.wallSnap`
    /// outside; and one farther out is dropped and named. One the owner confirmed or changed is slid first and takes the
    /// plan's footprint only when no slide will do, so a wall that comes in a little does not undo their move (decision
    /// 1727).
    private mutating func keepInside(_ room: Room, old: Room) {
        func isInside(_ box: OrientedBox) -> Bool { FeatureReading.slide(box, into: room, upTo: 0) != nil }
        let placed = Dictionary(
            proposals.compactMap { proposal in matches[proposal.id].map { ($0, proposal.feature.footprint) } },
            uniquingKeysWith: { first, _ in first })
        for index in features.indices {
            let id = features[index].id
            guard let before = old.fixedFeature(id), !isInside(before.footprint) else { continue }
            let plans = placed[id].flatMap { isInside($0) ? $0 : nil }
            let isYours = features[index].origin == .annotated
            let slide =
                plans == nil || isYours
                ? FeatureReading.slide(before.footprint, into: room, upTo: FeatureDefaults.wallSnap) : nil
            if let slide {
                features[index].footprint = before.footprint
                features[index].footprint.center = before.footprint.center + slide
                slidIn[id] = slide.length
            } else if let plans {
                features[index].footprint = plans
                movedWithWall[id] = before.footprint.center.distance(to: plans.center)
            }
        }
        let outside = features.filter { !isInside($0.footprint) }
        guard !outside.isEmpty else { return }
        for feature in outside {
            let finish = FinishText.finish(of: feature).map { ", finished in \($0)" } ?? ""
            dropped.append(DroppedAnswer(what: feature.id + finish, why: "the new outline no longer holds it"))
        }
        let ids = Set(outside.map(\.id))
        features.removeAll { ids.contains($0.id) }
        outcomes.removeAll { $0.featureID.map(ids.contains) ?? false }
        matches = matches.filter { !ids.contains($0.value) }
    }

    /// Gives each added feature the finishes it had in the room it was moved from, when it is still of that kind's
    /// family (decision 1475). A counter's only where the kind has one.
    private mutating func keepMovedFinishes(_ moved: [String: MovedFinish]) {
        for case .added(let id, _) in outcomes {
            guard let index = features.firstIndex(where: { $0.id == id }),
                let finish = features[index].sourceUID.flatMap({ moved[$0] }),
                features[index].kind.updateFamily.contains(finish.kind)
            else { continue }
            features[index].bodyFinish = finish.body
            features[index].counterFinish = features[index].kind.takesCounter ? finish.counter : nil
            finishesKept[id] = FinishText.finish(of: features[index]).map { "\(finish.room), \($0)" }
        }
    }

    /// Gives each other added feature the finishes that every other member of its kind in its run had before the
    /// update, when they all have the same.
    private mutating func takeRunFinishes(walls: [Wall]) {
        let added = Set(
            outcomes.compactMap { outcome -> String? in
                if case .added(let id, _) = outcome { id } else { nil }
            })
        guard !added.isEmpty else { return }
        let runs = CabinetRuns.find(among: features, walls: walls)
        for index in features.indices
        where added.contains(features[index].id) && finishesKept[features[index].id] == nil {
            let feature = features[index]
            guard let run = runs.first(where: { $0.memberIDs.contains(feature.id) }) else { continue }
            let others = features.filter {
                run.memberIDs.contains($0.id) && !added.contains($0.id) && $0.kind == feature.kind
            }
            guard let first = others.first,
                others.allSatisfy({ $0.bodyFinish == first.bodyFinish && $0.counterFinish == first.counterFinish })
            else { continue }
            features[index].bodyFinish = first.bodyFinish
            features[index].counterFinish = first.counterFinish
            finishesTaken[feature.id] = FinishText.finish(of: features[index])
        }
    }

    // MARK: The ceiling

    /// Raises what hangs lower than usual, because the plan's ceiling is lower than the room's, to its usual height
    /// (`FeatureDefaults.wallCabinetElevation`) or as near it as `ceiling` allows: the plan never gives that height.
    private static func hang(_ feature: inout FixedFeature, under ceiling: Double) {
        guard feature.isOverhead, let elevation = feature.elevation else { return }
        feature.elevation = max(elevation, min(FeatureDefaults.wallCabinetElevation, ceiling - feature.height))
    }

    /// Lists in `lowered` each hung feature that hangs lower or is shorter than it was, and each added one that the
    /// ceiling holds lower than usual or cut (`fitted`, the proposals cut or lowered to the owner's ceiling). One that
    /// hung and now stands is as low as it goes.
    private mutating func noteLowered(old: Room, ceiling: Double, fitted: Set<String>) {
        var added: [String: String] = [:]
        for case .added(let id, let proposal) in outcomes { added[id] = proposal }
        for feature in features {
            if let before = old.fixedFeature(feature.id) {
                guard before.elevation != nil else { continue }
                if feature.elevation == nil || feature.bottom < before.bottom - RoomUpdatePlan.sameValue
                    || feature.height < before.height - RoomUpdatePlan.sameValue
                {
                    lowered.append(feature.id)
                }
            } else if feature.elevation != nil, let proposal = added[feature.id],
                feature.isOverhead || fitted.contains(proposal)
            {
                let isLow = feature.bottom < FeatureDefaults.wallCabinetElevation - RoomUpdatePlan.sameValue
                if fitted.contains(proposal) || isLow && feature.top > ceiling - 0.01 { lowered.append(feature.id) }
            }
        }
    }

    /// Lowers `feature`, one with an elevation, until its top is at `ceiling`, and cuts it to the ceiling's height when
    /// it is taller than the room. False when it fits already, to the 1 cm `Room.validated()` allows.
    private static func fit(_ feature: inout FixedFeature, under ceiling: Double) -> Bool {
        guard feature.elevation != nil, feature.top > ceiling + 0.01 else { return false }
        feature.height = min(feature.height, ceiling)
        feature.elevation = ceiling - feature.height
        return true
    }
}
