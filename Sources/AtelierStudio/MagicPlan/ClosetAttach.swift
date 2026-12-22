import AtelierCore
import Foundation

/// Where a found room was attached as a closet (decision 1322): the house room and the closet's ID in it.
public struct ClosetAttachment: Codable, Sendable, Equatable {
    public var slug: String
    public var closetID: String
    /// The closet's ceiling is its floor's or the default, still to measure.
    public var ceilingUnconfirmed: Bool

    public init(slug: String, closetID: String, ceilingUnconfirmed: Bool) {
        self.slug = slug
        self.closetID = closetID
        self.ceilingUnconfirmed = ceilingUnconfirmed
    }
}

/// A room a found room can be attached to as a closet (decision 1322).
public struct ClosetAttachTarget: Sendable, Equatable {
    /// The found room whose door opens into it, in the same record.
    public var parentIndex: Int
    /// The house room's name, or the found room's while it is pending.
    public var parentName: String
    /// The house room; `nil` while the parent is pending, when attaching means adding the parent with this closet.
    public var slug: String?
    public var proposal: ClosetProposal

    public init(parentIndex: Int, parentName: String, slug: String?, proposal: ClosetProposal) {
        self.parentIndex = parentIndex
        self.parentName = parentName
        self.slug = slug
        self.proposal = proposal
    }
}

extension FoundRoom {
    /// The adjoining rooms MagicPlan calls closets, which adding this room attaches unless told otherwise.
    public var proposedClosets: [ClosetProposal] {
        (adjoining ?? []).filter(\.recognized)
    }

    /// The proposals at `indices` in `adjoining`, each once; every recognized one for `nil`.
    func closetProposals(_ indices: [Int]?) throws(ImportLibraryError) -> [ClosetProposal] {
        guard let indices else { return proposedClosets }
        let adjoining = adjoining ?? []
        var seen = Set<Int>()
        var chosen: [ClosetProposal] = []
        for index in indices where seen.insert(index).inserted {
            guard adjoining.indices.contains(index) else { throw .notAdjoining(index) }
            chosen.append(adjoining[index])
        }
        return chosen
    }

    /// Records `attachment` in place of any earlier one to the same house room.
    mutating func attach(_ attachment: ClosetAttachment) {
        attachments = (attachments ?? []).filter { $0.slug != attachment.slug } + [attachment]
    }
}

extension ImportRecord {
    /// The found room's name, for words about it.
    func name(ofRoom index: Int) -> String {
        rooms.indices.contains(index) ? rooms[index].name : "A closet"
    }
}

extension ImportLibrary {
    /// Whether adding the found room with `closets` (as `add` takes them) leaves it without the door or passage it has:
    /// every way in would lead into a closet. A warning, never a refusal.
    public func leavesNoWayIn(_ index: Int, of id: String, closets: [Int]?) throws(ImportLibraryError) -> Bool {
        let record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        let found = record.rooms[index]
        let proposals = try found.closetProposals(closets)
        guard !found.room.waysIn().isEmpty else { return false }
        return Self.attaching(proposals, to: found.room).room.waysIn().isEmpty
    }

    /// The rooms the found room `index` can be attached to as a closet: each found room of the record one of whose
    /// doors opens into it, whether or not MagicPlan calls it a closet, in the record's order. A parent's house room is
    /// the one it was added as or updated, else the one `RoomUpdateMatcher` matches it to, by its MagicPlan uid and
    /// then by import record.
    public func attachTargets(for index: Int, of id: String) throws(ImportLibraryError) -> [ClosetAttachTarget] {
        let record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        var parents: [(index: Int, proposal: ClosetProposal)] = []
        for (parentIndex, parent) in record.rooms.enumerated() {
            guard let proposal = parent.adjoining?.first(where: { $0.foundIndex == index }) else { continue }
            parents.append((parentIndex, proposal))
        }
        guard !parents.isEmpty else { return [] }
        let listed: [HouseRoom]
        do throws(HouseError) {
            listed = try house.rooms()
        } catch {
            throw .house(error)
        }
        let records = records().records
        let matches = RoomUpdateMatcher.matches(
            record: record, rooms: RoomUpdateMatcher.updatableRooms(house: house, records: records), records: records)
        return parents.map { parent in
            let found = record.rooms[parent.index]
            let slug = found.status.slug ?? matches.first { $0.foundIndex == parent.index }?.slug
            let houseRoom = listed.first { $0.slug == slug }
            return ClosetAttachTarget(
                parentIndex: parent.index, parentName: houseRoom?.name ?? found.name, slug: houseRoom?.slug,
                proposal: parent.proposal)
        }
    }

    /// Attaches the found room `index` to the house room `slug`, one of its `attachTargets`, as one `addCloset` answer
    /// recorded on the room's active variant, then records the attachment. When the house room is no longer the
    /// parent's found room as it stands, the closet is moved into its frame and its doors matched to the house room's,
    /// as an update matches them; a door with no match refuses. The found room keeps its status.
    @discardableResult
    public func attach(
        _ index: Int, of id: String, toRoom slug: String, at date: Date = Date()
    ) throws(ImportLibraryError) -> ClosetAttachment {
        guard let target = try attachTargets(for: index, of: id).first(where: { $0.slug == slug }) else {
            throw .notAdjoining(index)
        }
        var record = try record(id)
        let (store, room) = try house.closetParent(slug)
        // Refused by name whatever has become of the room's doors since.
        if let uid = target.proposal.closet.sourceUID,
            let existing = room.closets?.first(where: { $0.sourceUID == uid })
        {
            throw .answer(.closetAlreadyAttached(sourceUID: uid, closetID: existing.id))
        }
        let closet = try Self.closet(of: target.proposal, from: record.rooms[target.parentIndex].room, in: room)
        let attachment = ClosetAttachment(
            slug: slug, closetID: try Self.addCloset(closet, to: room, in: store, at: date),
            ceilingUnconfirmed: target.proposal.ceilingUnconfirmed)
        record.rooms[index].attach(attachment)
        try save(record)
        return attachment
    }

    /// `proposal`'s closet in the frame and by the opening IDs of `houseRoom`, where `parent` is the found room it was
    /// proposed under.
    static func closet(
        of proposal: ClosetProposal, from parent: Room, in houseRoom: Room
    ) throws(ImportLibraryError) -> Closet {
        var closet = proposal.closet
        let doorsStand = closet.openingIDs.allSatisfy { id in
            guard let found = parent.opening(id), let own = houseRoom.opening(id) else { return false }
            return found.wallID == own.wallID && found.offset == own.offset && found.width == own.width
                && found.sourceUID == own.sourceUID
        }
        if parent.outline == houseRoom.outline && doorsStand { return closet }
        let correspondence = RoomCorrespondence.make(old: houseRoom, new: parent, usedIDs: [])
        var openingIDs: [String] = []
        for id in closet.openingIDs {
            guard correspondence.alignment != .none, let own = correspondence.openingIDs[id],
                correspondence.matchedOpenings.contains(own)
            else { throw .closetDoorNotInHouseRoom(id, room: houseRoom.name) }
            openingIDs.append(own)
        }
        closet.openingIDs = openingIDs
        closet.outline = closet.outline.map { MagicPlanImporter.round($0 + correspondence.shift) }
        return closet
    }

    /// `room` with each proposal attached in turn, the closets' IDs in it, and why any was left out.
    static func attaching(_ proposals: [ClosetProposal], to room: Room) -> (
        room: Room, attached: [(proposal: ClosetProposal, closetID: String)],
        refused: [(proposal: ClosetProposal, reason: String)]
    ) {
        var room = room
        var attached: [(proposal: ClosetProposal, closetID: String)] = []
        var refused: [(proposal: ClosetProposal, reason: String)] = []
        for proposal in proposals {
            let closetID = room.nextClosetID
            do throws(RoomAnswerError) {
                room = try room.answering(.addCloset(proposal.closet, door: nil))
                attached.append((proposal, closetID))
            } catch {
                refused.append((proposal, error.description))
            }
        }
        return (room, attached, refused)
    }

    /// Adds `closet` to `room`, as `store` holds it, and returns the ID it was given: one `addCloset` line on the
    /// active variant.
    static func addCloset(
        _ closet: Closet, to room: Room, in store: ProjectStore, at date: Date
    ) throws(ImportLibraryError) -> String {
        let answer = RoomAnswer.addCloset(closet, door: nil)
        let answered: Room
        do throws(RoomAnswerError) {
            answered = try room.answering(answer)
        } catch {
            throw .answer(error)
        }
        do throws(ProjectStoreError) {
            let variant = try store.manifest().activeVariant
            try store.replaceRoom(
                with: answered, expecting: room,
                recording: HistoryEntry(timestamp: date, variant: variant, roomAnswer: answer, actor: .user))
        } catch {
            throw .house(.store(error))
        }
        return room.nextClosetID
    }

    /// The ceilings still to measure of the closets attached to the house room `slug`, in any record.
    func closetCeilings(forRoom slug: String) -> [UnconfirmedValue] {
        records().records.flatMap(\.rooms).flatMap { $0.attachments ?? [] }
            .filter { $0.slug == slug && $0.ceilingUnconfirmed }
            .map { .closetCeiling(closetID: $0.closetID) }
    }

    /// Marks the ceiling of the closet `closetID` of the house room `slug` measured, in whichever record holds it.
    func confirmClosetCeiling(_ closetID: String, forRoom slug: String) throws(ImportLibraryError) {
        for var record in records().records {
            var changed = false
            for index in record.rooms.indices {
                for position in (record.rooms[index].attachments ?? []).indices {
                    guard let attachment = record.rooms[index].attachments?[position], attachment.slug == slug,
                        attachment.closetID == closetID, attachment.ceilingUnconfirmed
                    else { continue }
                    record.rooms[index].attachments?[position].ceilingUnconfirmed = false
                    changed = true
                }
            }
            if changed { try save(record) }
        }
    }
}

extension House {
    /// The store and the validated room of the house room `slug`.
    func closetParent(_ slug: String) throws(ImportLibraryError) -> (store: ProjectStore, room: Room) {
        let store: ProjectStore
        do throws(HouseError) {
            store = try self.store(forRoom: slug)
        } catch {
            throw .house(error)
        }
        do throws(ProjectStoreError) {
            return (store, try store.room())
        } catch {
            throw .house(.store(error))
        }
    }
}
