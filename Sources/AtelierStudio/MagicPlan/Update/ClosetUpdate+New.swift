import AtelierCore
import Foundation

// MARK: - Closets new in the plan (decision 1460)

extension ClosetUpdate {
    /// Lists each of `sources.newClosets`, in the plan's order, after the room's own closets are settled: added, offered
    /// when it is not chosen, or refused when `Room.applying(.addCloset)` or a check of it says no. Each takes an ID that
    /// `usedIDs` and the old room's closets, openings and fixed features, its closets' included, do not have.
    mutating func addNewClosets(from sources: Sources, usedIDs: Set<String>) {
        var reserved = usedIDs.union((sources.old.closets ?? []).map(\.id))
        // A closet door may be called `closet-1` (decision 1311), and a layout may name one the plan no longer has.
        reserved.formUnion(sources.old.openings.map(\.id))
        reserved.formUnion(sources.old.allFixedFeatures.map(\.id))
        for proposal in sources.newClosets {
            let index = proposal.foundIndex
            proposals[index] = proposal.closet
            switch adding(new: proposal.closet, sources: sources, reserving: reserved) {
            case .failure(let refusal):
                outcomes.append(.refused(foundIndex: index, why: refusal.why))
            case .success(let added):
                let reason = sources.whyUnchecked(proposal.closet)
                guard sources.choices.closets[index] ?? sources.isBroughtIn(reason),
                    let id = added.closets?.last?.id
                else {
                    outcomes.append(.offered(foundIndex: index, reason: reason))
                    continue
                }
                room = added
                outcomes.append(.added(closetID: id, foundIndex: index))
                attachments.append(
                    PlannedAttachment(
                        foundIndex: index, closetID: id, ceilingUnconfirmed: proposal.ceilingUnconfirmed))
            }
        }
    }

    private struct Refusal: Error { var why: String }

    /// The room with the new `closet` added as the owner's own answer would add it, or why it cannot be.
    private func adding(
        new closet: Closet, sources: Sources, reserving reserved: Set<String>
    ) -> Result<Room, Refusal> {
        if sources.isShared(closet) {
            return .failure(Refusal(why: "another room of the plan has the same ID in MagicPlan"))
        }
        // The updated room's main entry is settled after its closets, and keeps the old one's ID.
        if let entry = sources.old.mainEntryID, closet.openingIDs.contains(entry) {
            return .failure(Refusal(why: "it is behind \(entry), the room's main entry"))
        }
        if case .closet(let id) = room.closetConflict(of: closet.outline, replacing: nil), let other = room.closet(id) {
            let isDrawn = sources.old.closet(id).map(sources.isDrawn) ?? false
            return .failure(Refusal(why: "\(ClosetText.title(other))\(isDrawn ? ", which is yours," : "") is there"))
        }
        let added: Room
        do {
            added = try room.applying(.addCloset(closet, door: nil), reservingClosetIDs: reserved)
        } catch {
            let reason = error.description
            return .failure(Refusal(why: reason.hasSuffix(".") ? String(reason.dropLast()) : reason))
        }
        var issues = added.normalized().issues.filter { $0.path.hasPrefix("/closets") }
        if let id = added.closets?.last?.id, let issue = added.closetCeilingIssue(id) { issues.append(issue) }
        guard issues.isEmpty else {
            return .failure(Refusal(why: RoomUpdatePlan.closetReason(issues, isNew: true)))
        }
        return .success(added)
    }
}

extension ClosetUpdate.Sources {
    /// The closets the plan names behind the room's doors that the room does not have: recognized, matched to none of its
    /// closets, and with a uid that none of them holds.
    var newClosets: [ClosetProposal] {
        let matched = Set(matches.values.map(\.foundIndex))
        let held = Set((old.closets ?? []).compactMap(\.sourceUID))
        return proposals.filter { proposal in
            proposal.recognized && !matched.contains(proposal.foundIndex)
                && !(proposal.closet.sourceUID.map(held.contains) ?? false)
        }
    }

    /// Whether two rooms of the plan hold the closet's uid, so that a later update could not tell which it is.
    func isShared(_ closet: Closet) -> Bool {
        closet.sourceUID.map(reading.sharedUIDs.contains) ?? false
    }

    /// Whether the defaults add a new closet that starts unchecked for `reason`, or checked when it is `nil`.
    func isBroughtIn(_ reason: RoomUpdatePlan.ClosetOutcome.UncheckedReason?) -> Bool {
        guard choices.bringsClosets else { return false }
        return switch reason {
        case nil: true
        case .hadEarlier: choices.bringsClosetsLeftOut
        case .ownRoom: false
        }
    }

    /// Why a new closet starts unchecked: it is a room of its own in the house, or an earlier import offered it and the
    /// room does not have it. `nil` for one that starts checked.
    func whyUnchecked(_ closet: Closet) -> RoomUpdatePlan.ClosetOutcome.UncheckedReason? {
        guard let uid = closet.sourceUID else { return nil }
        if let name = reading.ownRooms[uid] { return .ownRoom(name: name) }
        return reading.offered.contains(uid) ? .hadEarlier : nil
    }
}

// MARK: - Closets gone from the plan (decision 1461)

extension ClosetUpdate.Sources {
    /// Whether the plan no longer has the room's `closet`, and did not draw it again.
    func isGone(_ closet: Closet) -> Bool {
        guard let uid = closet.sourceUID, reading.tellsGone, matches[closet.id] == nil else { return false }
        return !reading.uids.contains(uid)
    }

    /// Whether a closet gone from the plan is taken out: by the owner's choice, else when nothing stands in it and its
    /// shape is MagicPlan's. Never while a layout that may have furniture in it cannot be read.
    func isTakenOut(_ closet: Closet) -> Bool {
        guard isGone(closet), unread.isEmpty else { return false }
        return choices.closetRemovals[closet.id] ?? (choices.bringsClosets && isTakenOutByDefault(closet))
    }

    /// Whether the defaults take out a closet gone from the plan, when they take out any: every layout was read,
    /// nothing stands in it or is built into it, and its shape is MagicPlan's.
    func isTakenOutByDefault(_ closet: Closet) -> Bool {
        unread.isEmpty && closet.fixedFeatures == nil && (contents[closet.id] ?? [:]).values.allSatisfy(\.isEmpty)
            && !isOwnersShape(closet)
    }

    /// Whether the owner chose to keep a closet gone from the plan, which makes it theirs.
    func isMadeTheOwners(_ closet: Closet) -> Bool {
        isGone(closet) && unread.isEmpty && choices.closetRemovals[closet.id] == false
    }

    /// Whether the plan still has the room's `closet`, and not as a closet of this room.
    func isOutOfReach(_ closet: Closet) -> Bool {
        guard let uid = closet.sourceUID else { return false }
        return reading.uids.contains(uid) && !reading.sharedUIDs.contains(uid)
            && !proposals.contains { $0.closet.sourceUID == uid }
    }
}
