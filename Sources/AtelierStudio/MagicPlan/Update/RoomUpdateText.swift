import AtelierCore
import Foundation

/// A room update's review in words, shared by the studio's sheet and `atelier capture magicplan --update` (decision
/// 1048). Lengths in feet and inches; scores as Core computed them.
public enum RoomUpdateText {
    /// One section of the review: "Walls", and its parts.
    public struct Section: Sendable, Equatable, Identifiable {
        public var label: String
        public var parts: [String]

        public var id: String { label }
    }

    /// The label of the section on the plan's fixed objects.
    public static let featuresLabel = "Fixed objects"

    /// Under a found room's name while its plan is previewed: "14 fixed objects, such as cabinets. Choose which to bring
    /// in under Add as New Room… or Update." `nil` with none (decision 1841).
    public static func foundFeatures(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return "\(count) fixed \(count == 1 ? "object" : "objects"), such as cabinets. "
            + "Choose which to bring in when you add or update the room."
    }

    /// Whether a found room is one the house holds, at the end of its row in the import list (decision 1855).
    public static func rowStatus(isInHouse: Bool) -> String { isInHouse ? "In the house" : "New" }

    /// What adding the selected found room does, when no house room matches it (decision 1855); `canChoose` when Update a
    /// Room… is offered beside it.
    public static func newRoomNote(canChoose: Bool) -> String {
        "Not in the house as far as Drawing Room can tell. Adding it makes a new room."
            + (canChoose ? " If you already have it, choose Update a Room… instead." : "")
    }

    /// The Add sheet's heading: "Add Made-up Hall as a new room".
    public static func addTitle(_ name: String) -> String { "Add \(name) as a new room" }

    /// In the Add sheet over a room the house holds already.
    public static func addsSecond(_ name: String) -> String {
        "\(name) is already in the house, and this adds it a second time. To change that one, cancel and choose "
            + "Update \(name)…."
    }

    /// "Update Made-up Living from the plan of Dec 18", or "Built-ins in Made-up Living's plan".
    public static func title(_ review: RoomUpdateReview) -> String {
        review.isRereading
            ? builtInsTitle(room: review.plan.before.name)
            : "Update \(review.plan.before.name) from the plan of \(date(of: review))"
    }

    public static func builtInsTitle(room name: String) -> String { "Built-ins in \(name)'s plan" }

    private static func date(of review: RoomUpdateReview) -> String {
        review.importedAt.formatted(
            Date.FormatStyle(locale: Locale(identifier: "en_US")).month(.abbreviated).day())
    }

    /// "Matched by MagicPlan's room ID · 2 openings agree · 1 removed", or "From the plan imported Dec 18".
    public static func match(_ review: RoomUpdateReview) -> String {
        if review.isRereading { return "From the plan imported \(date(of: review))" }
        let how =
            switch review.plan.match.how {
            case .sourceUID: "Matched by MagicPlan's room ID"
            case .importRecord: "Matched by name"
            case .chosen: "Chosen by you"
            }
        let agreement = review.plan.openingAgreement
        var parts = [how, "\(agreement.agree) opening\(agreement.agree == 1 ? " agrees" : "s agree")"]
        if agreement.disagree > 0 {
            parts.append("\(agreement.disagree) disagree\(agreement.disagree == 1 ? "s" : "")")
        }
        if agreement.removed > 0 { parts.append("\(agreement.removed) removed") }
        return parts.joined(separator: " · ")
    }

    /// What to check before updating a room matched only by the floor and name of an earlier import (decision 2090): how
    /// many of its openings agree, and its size in the house and in the plan, with no judgment of either; `nil` for any
    /// other match.
    public static func nameMatch(_ review: RoomUpdateReview) -> String? {
        guard !review.isRereading, review.plan.match.how == .importRecord else { return nil }
        let (old, new) = (review.plan.before, review.plan.room)
        var parts = [
            "Check that this is the right room.",
            "It was matched by its floor and name, not by MagicPlan's room ID.",
        ]
        let count = old.openings.filter { $0.sourceUID != nil }.count
        let agree = review.plan.openingAgreement.agree
        if count == 0 || !new.openings.contains(where: { $0.sourceUID != nil }) {
            parts.append("Its openings have no MagicPlan IDs to compare.")
        } else if agree == 0 {
            parts.append("None of its openings agrees with the plan, so it may be another room.")
        } else {
            parts.append("\(agree) of its \(count) opening\(count == 1 ? "" : "s") agree\(agree == 1 ? "s" : "").")
        }
        if let here = size(old), let there = size(new) {
            parts.append(
                here == there ? "It is \(here) here and in the plan." : "It is \(here) here and \(there) in the plan.")
        }
        return parts.joined(separator: " ")
    }

    /// The outline's bounding box, "14′ 0″ × 16′ 0″".
    private static func size(_ room: Room) -> String? {
        let (xs, zs) = (room.outline.map(\.x), room.outline.map(\.z))
        guard let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(), let maxZ = zs.max() else { return nil }
        return "\(Length.feetAndInches(maxX - minX)) × \(Length.feetAndInches(maxZ - minZ))"
    }

    /// Whether the match line wants the owner's eye: a kept opening's uid disagrees, or the match came from the import
    /// record or the owner's choice rather than MagicPlan's room ID.
    public static func matchNeedsAttention(_ review: RoomUpdateReview) -> Bool {
        !review.isRereading
            && (review.plan.openingAgreement.disagree > 0 || review.plan.match.how != .sourceUID)
    }

    /// Every section, in the design's order; Problems first when the updated room does not validate. A rereading has the
    /// fixed objects, and the layouts once something is chosen.
    public static func sections(_ review: RoomUpdateReview, layoutsChecked: Bool = true) -> [Section] {
        let plan = review.plan
        var sections: [Section] = []
        // A layout lost to the update is named here too, since Layouts is at the end of a long review (decision 1955).
        let problems =
            plan.issues.map { ProblemText.inFeet($0.description) }
            + (layoutsChecked ? layoutsThatWillNotOpen(review) : [])
        if !problems.isEmpty { sections.append(Section(label: "Problems", parts: problems)) }
        let layouts = Section(
            label: "Layouts",
            parts: layoutsChecked
                ? review.layouts.map { layout($0, in: plan, titles: review.variantTitles) } : ["checking…"])
        if plan.isRereading {
            sections.append(Section(label: featuresLabel, parts: builtIns(plan)))
            return plan.room == plan.before ? sections : sections + [layouts]
        }
        sections.append(Section(label: "Walls", parts: walls(plan)))
        sections.append(
            Section(
                label: "Ceiling",
                parts: [
                    plan.ceiling.map { "\(Length.feetAndInches($0.old)) → \(Length.feetAndInches($0.new))" }
                        ?? "unchanged"
                ]))
        sections.append(Section(label: "Openings", parts: openings(plan)))
        sections.append(Section(label: closetsLabel, parts: closets(review)))
        sections.append(Section(label: featuresLabel, parts: features(plan)))
        sections.append(Section(label: "Pieces", parts: pieces(review.furniture)))
        sections.append(Section(label: "Answers", parts: answers(plan)))
        sections.append(Section(label: "Finishes", parts: finishes(plan)))
        return sections + [layouts]
    }

    /// A line for each built-in a rereading offers, with whether it will be added, then `builtInNotes(_:)`.
    static func builtIns(_ plan: RoomUpdatePlan) -> [String] {
        let offered = plan.offered.map { proposal -> String in
            guard proposal.placement == .placed else { return label(proposal, in: plan) }
            for outcome in plan.features {
                switch outcome {
                case .added(let id, proposal.id): return "\(label(proposal, in: plan)): will be added as \(id)"
                case .moved(_, proposal.id, _): return "\(label(proposal, in: plan)): will be changed"
                default: continue
                }
            }
            return "\(label(proposal, in: plan)): not chosen"
        }
        // A closet's boxes have the closet's name over them on the sheet, and its notes are among `builtInNotes`.
        return offered
            + inClosets(plan) { part in
                Array(builtIns(part).dropLast(builtInNotes(part).count))
            } + builtInNotes(plan)
    }

    /// The lines `lines` gives for each closet's part, each saying which: "In Made-up Closet: baseCabinet-2 only in
    /// Drawing Room, kept".
    private static func inClosets(_ plan: RoomUpdatePlan, _ lines: (RoomUpdatePlan) -> [String]) -> [String] {
        plan.closetFeatures.flatMap { closet in
            lines(closet.plan).map { "\(ClosetText.inside(closet.title)): \($0)" }
        }
    }

    /// The proposals to choose from, in groups: what a rereading offers, or every one of an update but those with nothing
    /// to choose. Each that starts unchecked for a reason of its own is alone, last, so a run's box never brings it in.
    public static func featureGroups(_ plan: RoomUpdatePlan) -> [FeatureProposalGroup] {
        let offered = (plan.isRereading ? plan.offered : plan.proposals).filter {
            !plan.settledFeatures.contains($0.id)
        }
        let isAlone = { (proposal: FeatureProposal) in plan.uncheckedFeatures[proposal.id] != nil }
        return FeatureProposalGroups.groups(of: offered.filter { !isAlone($0) }, in: plan.room)
            + offered.filter(isAlone).map {
                FeatureProposalGroup(id: $0.id, title: $0.words, proposalIDs: [$0.id])
            }
    }

    /// Why a proposal starts unchecked: "you removed this one", "overlaps baseCabinet-9, which you added". `nil` for one
    /// with no reason of its own.
    public static func whyUnchecked(_ proposalID: String, in plan: RoomUpdatePlan) -> String? {
        guard let reason = plan.uncheckedFeatures[proposalID] else { return nil }
        switch reason {
        case .removedByHand: return "you removed this one"
        case .historyUnread:
            return "you may have removed this one: part of the room's history cannot be read"
        case .overlaps(let id): return "overlaps \(id), which you added"
        case .yoursAndMoved: return "you set this one yourself, and MagicPlan has changed it since"
        case .yoursWithNoEarlierPlan:
            return "you set this one yourself, and no earlier plan says whether MagicPlan changed it"
        case .sharedID: return "another object of the plan has the same ID in MagicPlan"
        case .yourKind:
            let kind = plan.proposals.first { $0.id == proposalID }?.feature.kind ?? .builtIn
            return "you made this one a built-in, and MagicPlan has \(FeatureProposalGroups.aWords(for: kind))"
        }
    }

    /// The features kept as the owner has them where MagicPlan has something else: "baseCabinet-1 and island-1". `nil`
    /// when none.
    public static func keptOverMagicPlans(_ plan: RoomUpdatePlan) -> String? {
        let kept = plan.parts.flatMap { part in
            part.proposals.filter {
                part.uncheckedFeatures[$0.id]?.isYours == true && !part.accepted.contains($0.id)
            }.compactMap { part.matchedFeatures[$0.id] }
        }
        return kept.isEmpty ? nil : list(kept)
    }

    /// What a rereading says beside its boxes: what the room has already, that there is nothing else, what was lowered,
    /// and the same of its closets, for those the plan has something in.
    public static func builtInNotes(_ plan: RoomUpdatePlan) -> [String] {
        let offered = plan.offered
        let closets =
            inClosets(plan) { part in part.proposals.isEmpty ? [] : builtInNotes(part) } + plan.closetNotes
        guard !plan.proposals.isEmpty else {
            return ["The plan has no built-ins in this \(plan.isCloset ? "closet" : "room")."] + closets
        }
        let isOffered = Set(offered.map(\.id))
        var known = Set(plan.matchedFeatures.filter { !isOffered.contains($0.key) }.values)
        let uids = Set(plan.proposals.filter { !isOffered.contains($0.id) }.compactMap(\.feature.sourceUID))
        known.formUnion(plan.before.fixedFeatures.filter { $0.sourceUID.map(uids.contains) ?? false }.map(\.id))
        let ids = plan.before.fixedFeatures.map(\.id).filter(known.contains)
        var notes = ids.isEmpty ? [] : ["Already in the \(plan.isCloset ? "closet" : "room"): \(list(ids))"]
        if offered.isEmpty { notes.append("The plan has no others.") }
        return notes + lowered(plan) + closets
    }

    /// A proposal's box: "Base cabinet, 2′ 0″ × 2′ 0″ · against wall-2, 4′ 2″ along it", then how it was
    /// matched, what it is in the room already, the finish it takes, and what is assumed or keeps it out.
    public static func label(_ proposal: FeatureProposal, in plan: RoomUpdatePlan) -> String {
        let footprint = proposal.feature.footprint
        var label =
            "\(proposal.words), \(Length.feetAndInches(footprint.width)) × \(Length.feetAndInches(footprint.depth))"
        if let note = matchNote(proposal) { label += " · \(note)" }
        if proposal.placement == .placed { label += " · " + place(of: proposal.feature, in: plan.room) }
        if let inRoom = alreadyInRoom(proposal, in: plan) {
            label += " · \(inRoom)"
            if plan.isRereading {
                let isConfirmed =
                    plan.matchedFeatures[proposal.id].flatMap { plan.before.fixedFeature($0) }?.origin == .annotated
                label +=
                    ", which becomes \(FeatureProposalGroups.aWords(for: proposal.feature.kind)) and "
                    + (isConfirmed
                        ? "keeps the place, size and height you confirmed" : "takes the plan's place, size and height")
            }
        }
        for case .added(let id, proposal.id) in plan.features {
            if let finish = finishTaken(by: id, in: plan) { label += " · \(finish)" }
        }
        if let why = whyUnchecked(proposal.id, in: plan) { label += " · \(why)" }
        switch proposal.placement {
        case .placed:
            for assumed in FeatureProposalGroups.assumed(proposal) { label += " · \(assumed)" }
        case .outsideRoom, .noPosition, .outsideCloset, .aboveCeiling, .notInClosets:
            label += " · \(whyNotPlaced(proposal.placement))"
        }
        return label
    }

    static func walls(_ plan: RoomUpdatePlan) -> [String] {
        var parts: [String] = []
        if plan.correspondence.alignment == .openings {
            parts.append("aligned by its openings: the room moved on its floor in MagicPlan")
        }
        parts += plan.walls.map { change -> String in
            switch change {
            case .moved(let id, let by): "\(named(wall: id, in: plan.room)): moved \(Length.feetAndInches(by))"
            case .split(let id, let into): "\(named(wall: id, in: plan.before)): split into \(list(into))"
            case .merged(let ids, let into): "\(list(ids)): merged into \(named(wall: into, in: plan.room))"
            case .added(let id): "\(named(wall: id, in: plan.room)): added"
            case .removed(let id): "\(named(wall: id, in: plan.before)): removed"
            }
        }
        return parts.isEmpty ? ["unchanged"] : parts
    }

    static func openings(_ plan: RoomUpdatePlan) -> [String] {
        let parts = plan.openings.map { change -> String in
            func named(_ id: String) -> String { self.named(opening: id, in: plan.room) }
            return switch change {
            case .moved(let id, let by): "\(named(id)): moved \(Length.feetAndInches(by))"
            case .resized(let id, let from, let to):
                "\(named(id)): \(Length.feetAndInches(from)) → \(Length.feetAndInches(to)) wide"
            case .added(let id, _, let needsSwing): "\(named(id)): added" + (needsSwing ? " (needs its swing)" : "")
            case .cut(let id, let from, let to):
                "\(named(id)): \(Length.feetAndInches(to)) tall, since MagicPlan's \(Length.feetAndInches(from)) is cut "
                    + "to fit under the ceiling"
            case .removed(let id, _, let why):
                "\(self.named(opening: id, in: plan.before)): removed" + (why.map { " (\($0))" } ?? "")
            case .kindChanged(let id, let from, let to):
                "\(named(id)): now a \(RoomUpdatePlan.noun(to)), not a \(RoomUpdatePlan.noun(from))"
            }
        }
        return parts.isEmpty ? ["unchanged"] : parts
    }

    public static func features(_ plan: RoomUpdatePlan) -> [String] {
        let parts = featureLines(plan)
        return parts.isEmpty ? ["none"] : parts
    }

    private static func featureLines(_ plan: RoomUpdatePlan) -> [String] {
        plan.features.compactMap { feature($0, in: plan) } + slidIn(plan) + lowered(plan)
            + notBroughtOver(wallMounted: plan.wallMounted, others: plan.otherObjects)
            + inClosets(plan, featureLines) + plan.closetNotes
    }

    /// The lines of `features(_:)` the sheet shows beside its boxes: what is about neither a proposal nor a removal the
    /// owner may uncheck.
    public static func featuresWithoutBoxes(_ plan: RoomUpdatePlan) -> [String] {
        let kept = plan.features.filter { outcome in
            switch outcome {
            case .added, .moved, .notBroughtIn, .removed, .perhapsRedrawn, .goneButYours: false
            case .keptThoughGone(_, let variants): !variants.isEmpty
            case .onlyInDrawingRoom, .keptUnplaced, .keptUnread, .leftThoughGone, .keptAsYours, .keptAmbiguous: true
            }
        }
        return kept.compactMap { feature($0, in: plan) } + slidIn(plan) + lowered(plan)
            + notBroughtOver(wallMounted: plan.wallMounted, others: plan.otherObjects)
            + inClosets(plan, featuresWithoutBoxes) + plan.closetNotes
    }

    /// Whether the sheet's section on fixed objects has a box: a proposal's, or a removal's, which a plan that proposes
    /// nothing any more may still have (decision 1576), in the room or in a closet of it.
    public static func hasFeatureChoices(_ plan: RoomUpdatePlan) -> Bool {
        plan.parts.contains { !$0.proposals.isEmpty || !removals($0).isEmpty }
    }

    /// The features gone from the plan that the owner may take out or keep, in the room's order, each with whether it is
    /// taken out: those of one part of the room, a closet's being its own plan's.
    public static func removals(_ plan: RoomUpdatePlan) -> [(featureID: String, isRemoved: Bool)] {
        plan.features.compactMap { outcome in
            switch outcome {
            case .removed(let id): (id, true)
            case .keptThoughGone(let id, let variants) where variants.isEmpty: (id, false)
            case .perhapsRedrawn(let id), .goneButYours(let id): (id, false)
            default: nil
            }
        }
    }

    /// "Remove baseCabinet-3, finished in Hale Navy: no longer in the plan", a removal's box, with why it is not checked
    /// when a new object left out may be it or the owner set it themselves.
    public static func removal(of featureID: String, in plan: RoomUpdatePlan) -> String {
        "Remove \(named(featureID, in: plan)): \(whereNow(featureID, in: plan))"
            + (plan.features.contains(.perhapsRedrawn(featureID: featureID)) && plan.nowIn[featureID] == nil
                ? ". MagicPlan may have redrawn it: see the new ones above" : "")
            + (plan.features.contains(.goneButYours(featureID: featureID)) ? ". You set this one yourself" : "")
    }

    /// Whether the owner said to keep `featureID`, gone from the plan, or has yet to say: the row's Keep button (decision
    /// 1727). `nil` for one with no such button.
    public static func isKept(_ featureID: String, in plan: RoomUpdatePlan) -> Bool? {
        guard plan.before.fixedFeature(featureID)?.origin == .annotated else { return nil }
        if plan.features.contains(.keptThoughGone(featureID: featureID, namedBy: [])) { return true }
        return plan.features.contains(.goneButYours(featureID: featureID)) ? false : nil
    }

    /// What applying the update would take out of the room, for a dry run: "Would remove baseCabinet-3, finished in Hale
    /// Navy". `nil` when nothing.
    public static func wouldRemove(_ plan: RoomUpdatePlan) -> String? {
        let removed = plan.parts.flatMap { part in
            removals(part).filter(\.isRemoved).map { named($0.featureID, in: part) }
        }
        return removed.isEmpty ? nil : "Would remove " + removed.joined(separator: "; ")
    }

    /// The features gone from the plan that the update leaves undecided: "baseCabinet-3, finished in Hale Navy; island-1".
    /// `nil` when none.
    public static func leftThoughGone(_ plan: RoomUpdatePlan) -> String? {
        let ids = plan.features.compactMap { outcome in
            if case .leftThoughGone(let id) = outcome { id } else { nil }
        }
        let parts =
            [ids.isEmpty ? nil : ids.map { named($0, in: plan) }.joined(separator: "; ")]
            + plan.closetFeatures.map { leftThoughGone($0.plan) }
        let left = parts.compactMap(\.self)
        return left.isEmpty ? nil : left.joined(separator: "; ")
    }

    /// "in the room as baseCabinet-1", or with how far the plan has it from there when it is more than half a centimeter,
    /// or with how far it moved when its wall did; `nil` for a proposal that is no feature of the updated room.
    public static func alreadyInRoom(_ proposal: FeatureProposal, in plan: RoomUpdatePlan) -> String? {
        guard let id = plan.matchedFeatures[proposal.id], let after = plan.room.fixedFeature(id),
            let before = plan.before.fixedFeature(id)
        else { return nil }
        let feature = plan.slidIn[id] == nil ? before : after
        let space = plan.isCloset ? "closet" : "room"
        if let moved = movedWithWall(id, in: plan) { return "in the \(space) as \(id), \(moved)" }
        let distance = feature.footprint.center.distance(to: proposal.feature.footprint.center)
        return "in the \(space) as \(id)"
            + (distance > RoomUpdatePlan.unchanged ? ", \(Length.feetAndInches(distance)) from the plan's place" : "")
    }

    /// "takes its run's finish, Hale Navy", or "keeps its finish from Kitchen, Hale Navy" for one moved from another
    /// room, for an added feature that does.
    public static func finishTaken(by featureID: String, in plan: RoomUpdatePlan) -> String? {
        if let kept = plan.finishesKept[featureID] { return "keeps its finish from \(kept)" }
        return plan.finishesTaken[featureID].map { "takes its run's finish, \($0)" }
    }

    private static func feature(_ outcome: RoomUpdatePlan.FeatureOutcome, in plan: RoomUpdatePlan) -> String? {
        let found = { (id: String) in plan.proposals.first { $0.id == id } }
        let here = plan.isCloset ? "closet" : "room"
        switch outcome {
        case .added(let id, let proposal):
            let place = found(proposal).map { " \(self.place(of: $0.feature, in: plan.room))" } ?? ""
            return "+ \(found(proposal)?.words ?? id) as \(id)\(place)"
                + (finishTaken(by: id, in: plan).map { "; \($0)" } ?? "")
        case .moved(let id, let proposal, let by):
            let subject = "\(id) (\(found(proposal)?.words ?? "feature"))"
            if let moved = movedWithWall(id, in: plan) { return "\(subject) \(moved)" }
            if plan.before.fixedFeature(id)?.origin == .annotated, plan.room.fixedFeature(id)?.origin == .annotated {
                return "\(subject) kept where you confirmed it"
            }
            return by <= RoomUpdatePlan.unchanged
                ? "\(subject) is where MagicPlan has it"
                : "\(subject) moved \(Length.feetAndInches(by)) to MagicPlan's place"
        case .notBroughtIn(let id):
            guard let proposal = found(id) else { return nil }
            let why = whyUnchecked(id, in: plan).map { "; \($0)" } ?? ""
            if let place = alreadyInRoom(proposal, in: plan) {
                let hasMoved =
                    plan.matchedFeatures[id].flatMap { plan.movedWithWall[$0] ?? plan.slidIn[$0] } != nil
                return "\(proposal.words): \(place)" + (hasMoved ? "" : ", left as it is") + why
            }
            let place = proposal.placement == .placed ? " \(self.place(of: proposal.feature, in: plan.room))" : ""
            return "\(proposal.words)\(matchNote(proposal).map { " (\($0))" } ?? "")\(place): "
                + whyNotBroughtIn(proposal.placement) + why
        case .onlyInDrawingRoom(let id):
            return "\(id) only in Drawing Room, kept"
        case .keptAmbiguous(let id):
            return "\(id) kept as it is: two objects of the plan have its ID in MagicPlan"
        case .removed(let id):
            return "\(named(id, in: plan)): \(whereNow(id, in: plan)), removed"
        case .keptThoughGone(let id, let variants):
            let why = variants.isEmpty ? "" : " because \(list(variants)) \(variants.count == 1 ? "faces" : "face") it"
            return "\(id): \(whereNow(id, in: plan)), kept\(why)"
        case .keptUnread(let id, let variants):
            return "\(id): \(whereNow(id, in: plan)), kept because \(list(variants)) cannot be read and may face it"
        case .leftThoughGone(let id):
            return "\(named(id, in: plan)): \(whereNow(id, in: plan)), left in the \(here)"
        case .perhapsRedrawn(let id):
            return "\(named(id, in: plan)): \(whereNow(id, in: plan)), left in the \(here)"
                + (plan.nowIn[id] == nil ? "; MagicPlan may have redrawn it" : "")
        case .keptUnplaced(let id, let placement):
            let why =
                switch placement {
                case .outsideRoom: "the plan now has it outside the room"
                case .noPosition: "the plan gives no position for it"
                case .outsideCloset: "the plan now has it outside the closet"
                case .aboveCeiling: "the plan now has it taller than the closet's ceiling"
                case .notInClosets, .placed, nil:
                    "the plan still has it, but not as a fixed object Drawing Room can place"
                }
            return "\(id) kept as it is: \(why)"
        case .keptAsYours(let id):
            return "\(id) kept as you set it"
        case .goneButYours(let id):
            return "\(named(id, in: plan)): \(whereNow(id, in: plan)), left in the \(here); you set it yourself"
        }
    }

    /// "no longer in the plan", or "the plan now has it in Made-up Closet" for one another part of the room has.
    private static func whereNow(_ featureID: String, in plan: RoomUpdatePlan) -> String {
        plan.nowIn[featureID].map { "the plan now has it in \($0)" } ?? "no longer in the plan"
    }

    /// "moved 0′ 1½″ with its wall", for a feature the updated outline no longer held where it was.
    private static func movedWithWall(_ featureID: String, in plan: RoomUpdatePlan) -> String? {
        plan.movedWithWall[featureID].map { "moved \(Length.feetAndInches($0)) with its wall" }
    }

    /// "baseCabinet-1 slid 0′ 1½″ back inside the room".
    private static func slidIn(_ plan: RoomUpdatePlan) -> [String] {
        plan.room.fixedFeatures.compactMap { feature in
            plan.slidIn[feature.id].map {
                "\(feature.id) slid \(Length.feetAndInches($0)) back inside the \(plan.isCloset ? "closet" : "room")"
            }
        }
    }

    /// "wallCabinet-1 lowered to fit under the ceiling: its bottom at 4′ 4″, 3′ 6″ tall", or "is lower or
    /// shorter in the plan" for one that is clear of the ceiling; "shelving-1 stands on the floor in the plan: it hung at
    /// 4′ 6″" for one that no longer hangs.
    private static func lowered(_ plan: RoomUpdatePlan) -> [String] {
        plan.lowered.compactMap { plan.room.fixedFeature($0) }.map { feature in
            if feature.elevation == nil, let hung = plan.before.fixedFeature(feature.id)?.elevation {
                return "\(feature.id) stands on the floor in the plan: it hung at \(Length.feetAndInches(hung))"
            }
            let isAtCeiling = feature.top > plan.room.ceilingHeight - 0.01
            return
                "\(feature.id) \(isAtCeiling ? "lowered to fit under the ceiling" : "is lower or shorter in the plan"): "
                + "its bottom at \(Length.feetAndInches(feature.bottom)), \(Length.feetAndInches(feature.height)) tall"
        }
    }

    /// An old feature's ID, with its finish when it has one: "baseCabinet-3, finished in Hale Navy".
    private static func named(_ featureID: String, in plan: RoomUpdatePlan) -> String {
        let finish = plan.before.fixedFeature(featureID).flatMap(FinishText.finish(of:))
        return featureID + (finish.map { ", finished in \($0)" } ?? "")
    }

    /// Why a proposal is not in the room: "outside the room, so not brought in".
    public static func whyNotBroughtIn(_ placement: FeatureProposal.Placement) -> String {
        switch placement {
        case .placed: "not brought in"
        case .outsideRoom, .noPosition, .outsideCloset, .aboveCeiling, .notInClosets:
            "\(whyNotPlaced(placement)), so not brought in"
        }
    }

    private static func whyNotPlaced(_ placement: FeatureProposal.Placement) -> String {
        switch placement {
        case .placed: ""
        case .outsideRoom: "outside the room"
        case .noPosition: "no position in the plan"
        case .outsideCloset: "outside the closet"
        case .aboveCeiling: "taller than the closet's ceiling"
        case .notInClosets: "a closet can't hold a fireplace"
        }
    }

    /// "matched by name" for a proposal known by its catalog name, or by its symbol's stem alone; `nil` for one the table
    /// names exactly, and for a cabinet matched by its stem, since MagicPlan numbers its cabinets by size (decision
    /// 1374).
    public static func matchNote(_ proposal: FeatureProposal) -> String? {
        let isStemMatch = !proposal.isExact && !proposal.feature.kind.isCabinetry
        return proposal.matchedByName || isStemMatch ? "matched by name" : nil
    }

    /// The objects only counted: "2 wall- or ceiling-mounted objects not brought over", "1 other object not brought
    /// over".
    public static func notBroughtOver(wallMounted: Int, others: Int) -> [String] {
        [(wallMounted, "wall- or ceiling-mounted object"), (others, "other object")].filter { $0.0 > 0 }.map {
            "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s") not brought over"
        }
    }

    static func pieces(_ furniture: FurnitureImportPlan) -> [String] {
        var parts: [String] = []
        let count = furniture.additions.count
        if count > 0 {
            let words = furniture.additions.map { $0.name.components(separatedBy: " · ").first ?? $0.name }
            parts.append("\(count) new owned piece\(count == 1 ? "" : "s") for the catalog (\(list(words)))")
        }
        if furniture.alreadyInCatalog > 0 { parts.append("\(furniture.alreadyInCatalog) already in the catalog") }
        return parts.isEmpty ? ["none new"] : parts
    }

    static func answers(_ plan: RoomUpdatePlan) -> [String] {
        var parts = ["carried: \(plan.carried.count)"]
        if !plan.dropped.isEmpty {
            parts.append("dropped: " + plan.dropped.map { "\($0.what) (\($0.why))" }.joined(separator: ", "))
        }
        return parts + answerConflicts(plan).map { self.conflict($0, in: plan) }
    }

    /// "window-1's sill: yours 2′ 11½″, MagicPlan's 3′ 3½″ (MagicPlan's kept)".
    static func conflict(_ conflict: ValueConflict, in plan: RoomUpdatePlan) -> String {
        let line = numbers(of: conflict, in: plan)
        if case .closetCeiling(let id) = conflict.value, plan.blockedClosets.contains(id) { return line }
        return line + kept(owners: conflict.keepsOld)
    }

    private static func numbers(of conflict: ValueConflict, in plan: RoomUpdatePlan) -> String {
        "\(value(conflict.value, in: plan)): yours \(Length.feetAndInches(conflict.old)), MagicPlan's "
            + Length.feetAndInches(conflict.new)
    }

    /// Whose value stands of each that both sides changed, the floor and the closets' shapes after the numbers: "Kept
    /// yours for the ceiling: yours 8′ 0″, MagicPlan's 8′ 2″ (<hint>)", `hint` saying how to choose MagicPlan's
    /// instead. Nothing is said of a closet that is taken out, and "Kept neither for …" of one that stops the update,
    /// which the other answer may give a place.
    public static func whoseStands(_ plan: RoomUpdatePlan, otherwise hint: String) -> [String] {
        func line(_ what: String, keepsOld: Bool, closetID: String?) -> String? {
            if let closetID, !plan.hasLiveConflicts(closetID) { return nil }
            let whose =
                closetID.map(plan.blockedClosets.contains) == true ? "neither" : keepsOld ? "yours" : "MagicPlan's"
            return "Kept \(whose) for \(what)" + (keepsOld ? " (\(hint))" : "")
        }
        let values = plan.conflicts.compactMap { conflict in
            let closetID: String? = if case .closetCeiling(let id) = conflict.value { id } else { nil }
            return line(numbers(of: conflict, in: plan), keepsOld: conflict.keepsOld, closetID: closetID)
        }
        let floor = plan.floorConflict.flatMap {
            line("the \(floorConflict($0))", keepsOld: $0.keepsOld, closetID: nil)
        }
        return values + (floor.map { [$0] } ?? [])
            + plan.closetConflicts.compactMap {
                line(shape(of: $0, in: plan), keepsOld: $0.keepsOld, closetID: $0.closetID)
            }
    }

    static func kept(owners isOwners: Bool) -> String { " (\(isOwners ? "yours" : "MagicPlan's") kept)" }

    static func finishes(_ plan: RoomUpdatePlan) -> [String] {
        let floor = plan.floorConflict.map { floorConflict($0) + kept(owners: $0.keepsOld) }
        let parts = (floor.map { [$0] } ?? []) + finishesWithoutChoice(plan)
        return parts.isEmpty ? ["none"] : parts
    }

    /// The lines of `finishes(_:)` the sheet shows beside its choice of a floor: MagicPlan's floor taken without a
    /// question, then the finishes carried and dropped.
    public static func finishesWithoutChoice(_ plan: RoomUpdatePlan) -> [String] {
        var parts: [String] = []
        if let change = plan.floorChange, plan.floorConflict == nil { parts.append(floorChange(change)) }
        if !plan.finishesCarried.isEmpty { parts.append("carried: \(list(plan.finishesCarried))") }
        if !plan.finishesDropped.isEmpty {
            parts.append("dropped: " + plan.finishesDropped.map { "\($0.what) (\($0.why))" }.joined(separator: ", "))
        }
        return parts
    }

    /// "floor: wood, from MagicPlan's 'Hardwood' (it was not set)", or "floor: from tile, MagicPlan's 'Tile', to wood,
    /// MagicPlan's 'Hardwood'".
    static func floorChange(_ change: FloorChange) -> String {
        guard let old = change.old else {
            return "floor: \(FinishText.fromMagicPlan(change.new) ?? FinishText.inWords(change.new)) (it was not set)"
        }
        return "floor: from \(FinishText.inWords(old)), to \(FinishText.inWords(change.new))"
    }

    /// The two answers of a floor's choice: "MagicPlan's wood ('Hardwood')" and "Yours: tile, Made-up Slate".
    public static func floors(of conflict: FloorConflict) -> (magicPlans: String, yours: String) {
        (magicPlansFloor(conflict.new), "Yours: \(FinishText.inWords(conflict.old, color: "your color"))")
    }

    /// "floor: yours tile, Made-up Slate; MagicPlan's wood ('Hardwood')".
    private static func floorConflict(_ conflict: FloorConflict) -> String {
        "floor: yours \(FinishText.inWords(conflict.old, color: "your color")); \(magicPlansFloor(conflict.new))"
    }

    private static func magicPlansFloor(_ finish: SurfaceFinish) -> String {
        "MagicPlan's \(FinishText.kind(finish.kind).lowercased())"
            + (FinishText.magicPlanWord(finish).map { " ('\($0)')" } ?? "")
    }

    /// Where a proposed feature lands (decision 1056): "near wall-4, 0′ 2″ from it, 4′ 2″ along it", or
    /// "against wall-4, 4′ 2″ along it" when it is less than half a centimeter from it: the wall nearest
    /// its footprint, the gap between them and how far along the wall from its start the footprint's center is.
    public static func place(of feature: FixedFeature, in room: Room) -> String {
        let corners = feature.footprint.shape.vertices
        func gap(_ wall: Wall) -> Double { corners.map { wall.segment.distance(to: $0) }.min() ?? 0 }
        guard let wall = room.walls.min(by: { gap($0) < gap($1) }) else { return "" }
        let along = min(max((feature.footprint.center - wall.start).dot(wall.segment.direction), 0), wall.length)
        let distance = gap(wall)
        let to =
            distance < RoomUpdatePlan.unchanged
            ? "against \(walls([wall.id], of: room))"
            : "near \(walls([wall.id], of: room)), \(Length.feetAndInches(distance)) from it"
        return "\(to), \(Length.feetAndInches(along)) along it"
    }

    /// Walls by ID, "wall-2 and wall-3", or for a closet as a room (`Closet.space(in:)`), whose walls have no IDs in the
    /// room's file, "the closet's wall 2 and wall 3".
    static func walls(_ ids: [String], of room: Room) -> String {
        let prefix = "\(room.id)-wall-"
        guard !ids.isEmpty, ids.allSatisfy({ $0.hasPrefix(prefix) }) else { return list(ids) }
        return "the closet's " + list(ids.map { "wall \($0.dropFirst(prefix.count))" })
    }

    /// "good: still valid (0.91 → 0.89)", and for a layout that fails with an item left outside its closet, "…;
    /// dresser-1 stood in Made-up Walk-in".
    public static func layout(
        _ outcome: LayoutOutcome, in plan: RoomUpdatePlan, titles: [String: String] = [:]
    ) -> String {
        let stood = (plan.before.closets ?? []).compactMap { closet in
            outcome.stoodIn[closet.id].map { "; \(list($0)) stood in \(ClosetText.title(closet))" }
        }
        return layout(outcome, called: titles[outcome.variant] ?? outcome.variant) + stood.joined()
    }

    /// The lines of the Layouts section on the layouts that the update leaves with no copy that opens (decision 1955).
    public static func layoutsThatWillNotOpen(_ review: RoomUpdateReview) -> [String] {
        review.layouts.filter { if case .willNotOpen = $0.fate { true } else { false } }.map {
            layout($0, in: review.plan, titles: review.variantTitles)
        }
    }

    private static func layout(_ outcome: LayoutOutcome, called title: String) -> String {
        let scores =
            outcome.before.flatMap { before in
                outcome.after.map { " (\(score(before)) → \(score($0)))" }
            } ?? ""
        switch outcome.fate {
        case .kept:
            return "\(title): still valid\(scores)"
        case .saved(let name, _, let repaired):
            if repaired {
                let why = outcome.failures.isEmpty ? "" : " \(outcome.failures.joined(separator: "; "))"
                return "\(title):\(why) → repaired as \(name)\(scores)"
            }
            if !outcome.failures.isEmpty {
                return "\(title): would no longer open, so a copy that does is saved as \(name): "
                    + "\(list(outcome.changes)); not repaired, it fails \(outcome.failures.joined(separator: "; "))\(scores)"
            }
            return "\(title): \(list(outcome.changes)) → saved as \(name)\(scores)"
        case .rejected(let reason):
            return "\(title): stays as it is, invalid; repair could not clear it: "
                + ProblemText.namingRules(reason)
        case .willNotOpen(let reason):
            return "\(title): will not open after the update, and no copy of it would: "
                + ProblemText.inFeet(ProblemText.namingRules(reason))
        case .alreadyUnreadable:
            return "\(title): already unreadable; left alone"
        case .alreadyInvalid:
            return "\(title): already invalid before the update; left as it is"
        }
    }

    /// "window-1's sill".
    public static func value(_ value: UnconfirmedValue) -> String {
        switch value {
        case .ceiling: "the ceiling"
        case .sill(let id): "\(id)'s sill"
        case .height(let id): "\(id)'s height"
        case .closetCeiling(let id): "\(id)'s ceiling"
        }
    }

    /// `value(_:)` with a closet called by its name when it has one: "Made-up Walk-in's ceiling".
    public static func value(_ value: UnconfirmedValue, in plan: RoomUpdatePlan) -> String {
        if case .closetCeiling(let id) = value { "\(closetTitle(id, in: plan))'s ceiling" } else { self.value(value) }
    }

    static func score(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        guard let last = items.last else { return "" }
        let rest = items.dropLast()
        return rest.isEmpty ? last : "\(rest.joined(separator: ", ")) and \(last)"
    }
}
