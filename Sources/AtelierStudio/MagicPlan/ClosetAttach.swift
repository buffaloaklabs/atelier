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

/// A proposed closet its room refused: why, in the answer's own words for the log, and in words for a person.
struct RefusedCloset {
    var proposal: ClosetProposal
    var reason: String
    var words: String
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
        return try Self.leavesNoWayIn(record.rooms[index], closets: closets)
    }

    /// The same for a found room already read.
    public static func leavesNoWayIn(
        _ found: FoundRoom, closets: [Int]?
    ) throws(ImportLibraryError) -> Bool {
        let proposals = try found.closetProposals(closets)
        guard !found.room.waysIn().isEmpty else { return false }
        return attaching(proposals, to: found.room).room.waysIn().isEmpty
    }

    /// The rooms the found room `index` can be attached to as a closet: each found room of the record one of whose
    /// doors opens into it, whether or not MagicPlan calls it a closet, in the record's order. A parent's house room is
    /// the one it was added as or updated, else the one `RoomUpdateMatcher` matches it to, by its MagicPlan uid and
    /// then by import record.
    public func attachTargets(for index: Int, of id: String) throws(ImportLibraryError) -> [ClosetAttachTarget] {
        let record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        guard !Self.parents(of: index, in: record).isEmpty else { return [] }
        let listed: [HouseRoom]
        do throws(HouseError) {
            listed = try house.rooms()
        } catch {
            throw .house(error)
        }
        let records = records().records
        let matches = RoomUpdateMatcher.matches(
            record: record, rooms: RoomUpdateMatcher.updatableRooms(house: house, records: records), records: records)
        let names = Dictionary(listed.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        return Self.attachTargets(for: index, in: record, roomNames: names, matches: matches)
    }

    /// The same from what is already read, with nothing read from disk: `roomNames` is each house room's name by its
    /// slug, and `matches` what `RoomUpdateMatcher.matches` found for `record`.
    public static func attachTargets(
        for index: Int, in record: ImportRecord, roomNames: [String: String], matches: [RoomUpdateMatch]
    ) -> [ClosetAttachTarget] {
        parents(of: index, in: record).map { parent in
            let found = record.rooms[parent.index]
            let slug = (found.status.slug ?? matches.first { $0.foundIndex == parent.index }?.slug)
                .flatMap { roomNames[$0] == nil ? nil : $0 }
            return ClosetAttachTarget(
                parentIndex: parent.index, parentName: slug.flatMap { roomNames[$0] } ?? found.name, slug: slug,
                proposal: parent.proposal)
        }
    }

    /// The found rooms of `record` one of whose doors opens into the found room `index`, in the record's order.
    private static func parents(
        of index: Int, in record: ImportRecord
    ) -> [(index: Int, proposal: ClosetProposal)] {
        record.rooms.enumerated().compactMap { parentIndex, parent in
            parent.adjoining?.first { $0.foundIndex == index }.map { (parentIndex, $0) }
        }
    }

    /// Attaches the found room `index` to the house room `slug`, one of its `attachTargets`, as one `addCloset` answer
    /// recorded on the room's active variant, then records the attachment. When the house room is no longer the
    /// parent's found room as it stands, the closet is moved into its frame and its doors matched to the house room's,
    /// as an update matches them; a door with no match refuses. The found room keeps its status.
    ///
    /// A closet the room already holds is refused when any import's record says so. When none does, an earlier attach
    /// wrote the room and then failed to save the record, so the attachment is recorded and returned.
    ///
    /// The fixed objects `features` names, by their IDs in `closetFeatures(of:in:attachingTo:)`, are built into the
    /// closet by the same answer (decision 1815); none by default. A closet the room already has takes none: Find
    /// Built-Ins offers them.
    @discardableResult
    public func attach(
        _ index: Int, of id: String, toRoom slug: String, features: Set<String> = [], at date: Date = Date()
    ) throws(ImportLibraryError) -> ClosetAttachment {
        try attachReporting(index, of: id, toRoom: slug, features: features, at: date).attachment
    }

    /// `attach`, with what is said of the closet's built-ins: those chosen that a closet already there did not take, or
    /// that its plan could not be read.
    public func attachReporting(
        _ index: Int, of id: String, toRoom slug: String, features chosen: Set<String> = [], at date: Date = Date()
    ) throws(ImportLibraryError) -> (attachment: ClosetAttachment, note: String?) {
        guard let target = try attachTargets(for: index, of: id).first(where: { $0.slug == slug }) else {
            throw .notAdjoining(index)
        }
        var record = try record(id)
        let (store, room) = try house.closetParent(slug)
        let uid = target.proposal.closet.sourceUID
        let found = record.rooms[target.parentIndex]
        let parent = found.room
        let unread = unreadBuiltIns(in: record, at: [index])[index]
        // Settled by the source's ID whatever has become of the room's doors since; without one, by the outline.
        let existing: Closet?
        if let uid {
            existing = room.closets?.first { $0.sourceUID == uid }
        } else {
            let closet = try Self.closet(of: target.proposal, from: parent, in: room)
            existing = room.closets?.first { HouseClosetAttach.sameOutline($0, closet) }
        }
        if let existing {
            // Another import may have attached it, and its ceiling been confirmed there.
            guard !isRecorded(existing.id, ofRoom: slug) else {
                throw .answer(.closetAlreadyAttached(sourceUID: uid ?? "", closetID: existing.id))
            }
            let attachment = ClosetAttachment(
                slug: slug, closetID: existing.id, ceilingUnconfirmed: target.proposal.ceilingUnconfirmed)
            record.rooms[index].attach(attachment)
            record.rooms[index].note(unreadBuiltIns: unread)
            try save(record)
            let note = chosen.isEmpty ? unread : ClosetText.builtInsNotAdded(ClosetText.title(existing))
            return (attachment, note)
        }
        var closet = try Self.closet(of: target.proposal, from: parent, in: room)
        if !chosen.isEmpty {
            let features = Self.closetFeatures(
                of: index, in: record, as: closet, proposed: target.proposal, by: found, in: room,
                planXML: planXML(of: id), names: SymbolNames(house: house))
            closet = try closet.holding(chosen, of: features, in: room)
        }
        let attachment = ClosetAttachment(
            slug: slug, closetID: try Self.addCloset(closet, to: room, in: store, at: date),
            ceilingUnconfirmed: target.proposal.ceilingUnconfirmed)
        record.rooms[index].attach(attachment)
        record.rooms[index].note(unreadBuiltIns: unread)
        try save(record)
        return (attachment, unread)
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
        refused: [RefusedCloset]
    ) {
        var room = room
        var attached: [(proposal: ClosetProposal, closetID: String)] = []
        var refused: [RefusedCloset] = []
        for proposal in proposals {
            let closetID = room.nextClosetID
            do throws(RoomAnswerError) {
                room = try room.answering(.addCloset(proposal.closet, door: nil))
                attached.append((proposal, closetID))
            } catch {
                refused.append(
                    RefusedCloset(
                        proposal: proposal, reason: error.description,
                        words: ClosetText.refusal(
                            error, of: proposal.closet, in: room, otherwise: ClosetText.cannotBeAttached)))
            }
        }
        return (room, attached, refused)
    }

    /// Adds `closet` to `room`, as `store` holds it, and returns the ID it was given: one `addCloset` line on the
    /// active variant. The ID is none that an ignored finding of the room's layouts names (decision 1432).
    static func addCloset(
        _ closet: Closet, to room: Room, in store: ProjectStore, at date: Date
    ) throws(ImportLibraryError) -> String {
        let answer = RoomAnswer.addCloset(closet, door: nil)
        // A store that cannot be read reserves nothing, and refuses the write below.
        let reserved = (try? store.closetIDsNamedByIgnores()) ?? []
        let answered: Room
        do throws(RoomAnswerError) {
            answered = try room.answering(answer, reservingClosetIDs: reserved)
        } catch {
            guard case .invalid = error else { throw .answer(error) }
            throw .closetRefused(
                ClosetText.notAttached(
                    closet.name ?? "The closet",
                    reason: ClosetText.refusal(error, of: closet, in: room, otherwise: ClosetText.cannotBeAttached)))
        }
        do throws(ProjectStoreError) {
            let variant = try store.manifest().activeVariant
            try store.replaceRoom(
                with: answered, expecting: room,
                recording: HistoryEntry(timestamp: date, variant: variant, roomAnswer: answer, actor: .user))
        } catch {
            throw .house(.store(error))
        }
        return room.nextClosetID(reserving: reserved)
    }

    /// Whether any import's record says a found room is the closet `closetID` of the house room `slug`.
    func isRecorded(_ closetID: String, ofRoom slug: String) -> Bool {
        records().records.closetsAttached(toRoom: slug).contains(closetID)
    }

    /// The ceilings still to measure of the closets attached to the house room `slug`, in any record.
    func closetCeilings(forRoom slug: String) -> [UnconfirmedValue] {
        records().records.flatMap(\.rooms).flatMap { $0.attachments ?? [] }
            .filter { $0.slug == slug && $0.ceilingUnconfirmed }
            .map { .closetCeiling(closetID: $0.closetID) }
    }

    /// Drops every record's attachments to the closets `closetIDs` of the house room `slug`, which it no longer has.
    public func detach(_ closetIDs: Set<String>, fromRoom slug: String) throws(ImportLibraryError) {
        for var record in records().records {
            var changed = false
            for index in record.rooms.indices
            where record.rooms[index].dropAttachments(where: { $0.slug == slug && closetIDs.contains($0.closetID) }) {
                changed = true
            }
            if changed { try save(record) }
        }
    }

    /// Marks the ceiling of the closet `closetID` of the house room `slug` measured, in whichever records hold it but
    /// `recordID`, the one that goes on asking for it (decision 1463).
    func confirmClosetCeiling(
        _ closetID: String, forRoom slug: String, except recordID: String? = nil
    ) throws(ImportLibraryError) {
        for var record in records().records where record.id != recordID {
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

extension [ImportRecord] {
    /// The IDs of the closets of the house room `slug` that any of the records attaches to a found room.
    func closetsAttached(toRoom slug: String) -> Set<String> {
        Set(flatMap(\.rooms).flatMap { $0.attachments ?? [] }.filter { $0.slug == slug }.map(\.closetID))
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

/// Attaching a room already in the house to its neighbor as a closet (decision 1323).
public enum HouseClosetAttach {
    /// A house room the closet can be attached to, and the closet in that room's frame.
    public struct Candidate: Sendable, Equatable {
        /// The house room the closet was read from.
        public var slug: String
        public var parentSlug: String
        public var parentName: String
        public var closet: Closet
        /// The measured thickness of the wall between them, in meters.
        public var gap: Double

        public init(slug: String, parentSlug: String, parentName: String, closet: Closet, gap: Double) {
            self.slug = slug
            self.parentSlug = parentSlug
            self.parentName = parentName
            self.closet = closet
            self.gap = gap
        }
    }

    /// What a room holds, for deciding whether to remove it.
    public struct Contents: Sendable, Equatable {
        public var layouts: Int
        /// In all its layouts together.
        public var items: Int
        /// The layouts that could not be read, whose items are not counted; 1 when the room itself could not be.
        public var unreadable: Int
        /// The closets the room has of its own, which go with it: a closet has none.
        public var closets: Int
        /// The room's fixed features, which come with it but for those `builtIns(of:)` says the closet cannot take
        /// (decision 1818).
        public var builtIns: Int
        /// The finishes a person set, which a closet does not keep (decision 1389): the room's without a floor that is
        /// MagicPlan's.
        public var finishes: RoomSurfaces

        public init(
            layouts: Int, items: Int, unreadable: Int = 0, closets: Int = 0, builtIns: Int = 0,
            finishes: RoomSurfaces = RoomSurfaces()
        ) {
            self.layouts = layouts
            self.items = items
            self.unreadable = unreadable
            self.closets = closets
            self.builtIns = builtIns
            self.finishes = finishes
        }
    }

    /// A built-in of the room that its closet cannot take, and why: "a closet can't hold a fireplace".
    public struct LeftBehind: Sendable, Equatable {
        public var featureID: String
        public var why: String
    }

    /// What becomes of the built-ins of a room attached to one candidate (decision 1818).
    public struct BuiltIns: Sendable, Equatable {
        /// The room's own that its closet takes, in the parent's frame and with IDs free there.
        public var carried: [FixedFeature] = []
        /// The room's own that it cannot.
        public var left: [LeftBehind] = []
        /// What its plan has and the room does not, to choose from; `nil` with none.
        public var offered: ClosetFeatures?
        /// That its plan could not be read, in words.
        public var unread: String?

        public init() {}
    }

    public struct Outcome: Sendable, Equatable {
        public var closetID: String
        /// The closet's own room is no longer in the house.
        public var removed: Bool
        /// What followed the attaching and failed, which did not undo it.
        public var warnings: [String]
        /// The room's built-ins that the closet could not take, and that its plan could not be read, in words
        /// (decisions 1380 and 1818).
        public var builtInsLeft: String?

        public init(closetID: String, removed: Bool, warnings: [String], builtInsLeft: String? = nil) {
            self.closetID = closetID
            self.removed = removed
            self.warnings = warnings
            self.builtInsLeft = builtInsLeft
        }
    }

    /// The house rooms `slug` could be a closet of: MagicPlan rooms that one import record placed on the same floor,
    /// found by `ClosetAdjacency` with the reach from that import's stored `plan.xml`, else
    /// `ClosetAdjacency.fallbackReach`. A room that already holds it is still listed, so an attach that stopped part
    /// way can be finished, and so is one lower than its door, so attaching it says why it is refused (decision 1430).
    /// Newest import first, then in the plan's order.
    public static func candidates(for slug: String, house: House, imports: ImportLibrary) -> [Candidate] {
        guard let room = magicPlanRoom(slug, in: house), let listed = try? house.rooms() else { return [] }
        var candidates: [Candidate] = []
        for record in imports.records().records where record.kind == .magicPlan {
            guard let index = record.rooms.firstIndex(where: { $0.status.slug == slug }) else { continue }
            let plan = imports.planXML(of: record.id)
            let reach = plan.flatMap { MagicPlanImporter.wallReach(planXML: $0) } ?? ClosetAdjacency.fallbackReach
            for other in record.rooms where other.floor == record.rooms[index].floor {
                guard let parentSlug = other.status.slug, parentSlug != slug,
                    !candidates.contains(where: { $0.parentSlug == parentSlug }),
                    let houseRoom = listed.first(where: { $0.slug == parentSlug }),
                    var parent = magicPlanRoom(parentSlug, in: house)
                else { continue }
                // The parent without the closet this room already is: by the source's ID, else by the outline. Any
                // other closet stands in the way.
                if let uid = room.sourceUID {
                    parent.closets?.removeAll { $0.sourceUID == uid }
                } else if parent.closets?.isEmpty == false {
                    var bare = parent
                    bare.closets = nil
                    if let closet = ClosetAdjacency.closet(
                        of: room, behind: bare, reach: reach, checksCeiling: false
                    ).closet {
                        parent.closets?.removeAll { sameOutline($0, closet) }
                    }
                }
                let found = ClosetAdjacency.closet(of: room, behind: parent, reach: reach, checksCeiling: false)
                guard var closet = found.closet else { continue }
                if isTypeAlone(room.name, type: sourceType(ofRoom: index, planXML: plan)) { closet.name = nil }
                candidates.append(
                    Candidate(
                        slug: slug, parentSlug: parentSlug, parentName: houseRoom.name, closet: closet, gap: found.gap))
            }
        }
        return candidates
    }

    /// The room's layouts, the items in them, and the room's own closets, built-ins and finishes a person set.
    public static func contents(of slug: String, house: House) -> Contents {
        guard let store = try? house.store(forRoom: slug), let variants = try? store.manifest().variants,
            let room = try? store.room()
        else {
            return Contents(layouts: 0, items: 0, unreadable: 1)
        }
        // Read without validation: a layout that no longer validates still holds its items.
        let layouts = store.rawLayouts()
        var finishes = room.surfaces ?? RoomSurfaces()
        if finishes.floor.flatMap(FinishText.magicPlanWord) != nil { finishes.floor = nil }
        return Contents(
            layouts: variants.count, items: layouts.map(\.items.count).reduce(0, +),
            unreadable: variants.count - layouts.count, closets: room.closets?.count ?? 0,
            builtIns: room.fixedFeatures.count, finishes: finishes)
    }

    /// What becomes of the built-ins of `candidate`'s room when it is attached (decision 1818). Its own come with it,
    /// whoever entered them, with their finishes, in the place and at the size they have; one the closet cannot hold is
    /// left with the reason, and so is one a closet already there does not have. What the plan it was added from has
    /// besides is offered, unless the closet is there already, when Find Built-Ins offers it.
    public static func builtIns(of candidate: Candidate, house: House, imports: ImportLibrary) -> BuiltIns {
        guard let room = try? house.store(forRoom: candidate.slug).room(),
            let parent = try? house.closetParent(candidate.parentSlug).room
        else { return BuiltIns() }
        let origin = imports.adding(candidate.slug)
        var builtIns = carried(from: room, as: candidate.closet, in: parent)
        builtIns.unread = origin.flatMap { imports.unreadBuiltIns(in: $0.record, at: [$0.index])[$0.index] }
        guard let origin, attached(candidate.closet, in: parent) == nil,
            let reading = ImportLibrary.closetReadings(
                [origin.index], in: origin.record, of: parent, planXML: imports.planXML(of: origin.record.id),
                names: SymbolNames(house: house))?[origin.index]
        else { return builtIns }
        var offered = reading.fitted(to: candidate.closet, in: parent)
        // Those left behind are the room's own too, so the plan's are not offered in their place.
        let shift = ClosetAdjacency.shift(from: room, to: parent) ?? .zero
        let own = room.fixedFeatures.map { feature in
            var feature = feature
            feature.footprint.center = feature.footprint.center + shift
            return feature
        }
        offered.proposals.removeAll { proposal in own.contains { $0.isSameObject(as: proposal.feature) } }
        guard !offered.proposals.isEmpty else { return builtIns }
        builtIns.offered = ClosetFeatures(
            foundIndex: origin.index, title: candidate.closet.name ?? origin.record.name(ofRoom: origin.index),
            room: candidate.closet.space(in: parent), reading: offered)
        return builtIns
    }

    /// The built-ins of `room` as those of `closet`, which it becomes in `parent`.
    private static func carried(from room: Room, as closet: Closet, in parent: Room) -> BuiltIns {
        var builtIns = BuiltIns()
        guard !room.fixedFeatures.isEmpty else { return builtIns }
        guard let shift = ClosetAdjacency.shift(from: room, to: parent) else {
            builtIns.left = room.fixedFeatures.map {
                LeftBehind(featureID: $0.id, why: "where it stands in \(parent.name) is not known")
            }
            return builtIns
        }
        let space = closet.space(in: parent)
        let existing = attached(closet, in: parent)
        var numbers = FeatureNumbers(room: parent)
        var uids = Set(parent.allFixedFeatures.compactMap(\.sourceUID))
        for feature in room.fixedFeatures {
            var moved = feature
            moved.footprint.center = MagicPlanImporter.round(feature.footprint.center + shift)
            func leave(_ why: String) { builtIns.left.append(LeftBehind(featureID: feature.id, why: why)) }
            if let existing {
                if !(existing.fixedFeatures ?? []).contains(where: { $0.isSameObject(as: moved) }) {
                    leave("\(parent.name) already has this closet, without it")
                }
                continue
            }
            guard feature.kind.isAllowedInClosets else {
                leave("a closet can't hold a fireplace")
                continue
            }
            guard moved.bottom + moved.height <= closet.ceilingHeight + 0.01 else {
                leave("it reaches above the closet's ceiling")
                continue
            }
            guard FeatureReading.slide(moved.footprint, into: space, upTo: 0) != nil else {
                leave("it is outside the closet")
                continue
            }
            // The room's own ID may be another built-in's in the parent.
            moved = numbers.named(moved)
            if let uid = moved.sourceUID, !uids.insert(uid).inserted { moved.sourceUID = nil }
            builtIns.carried.append(moved)
        }
        return builtIns
    }

    /// Whether the room is removed unless the owner says otherwise: no layout holds an item, every one was read, and the
    /// room has no closet of its own, no built-in that stays behind (`left`) and no finish a person set.
    public static func removesByDefault(_ contents: Contents, left: [LeftBehind] = []) -> Bool {
        contents.items == 0 && contents.unreadable == 0 && contents.closets == 0 && left.isEmpty
            && contents.finishes.isEmpty
    }

    /// Attaches the house room `slug` to `candidate`'s room: (1) one `addCloset` answer on the parent, skipped when it
    /// already holds this closet; (2) the attachment on the found room that added `slug`, when it lacks it; (3) with
    /// `removingRoom`, the room to the Trash and its found room offered again, as Delete Room does (decision 725). Only
    /// the first can fail the call: a failure after it is a warning, and calling again finishes the rest. When the second
    /// fails the room is kept, since its found room is what the next call records on. The room's built-ins come as
    /// `builtIns(of:)` says, with those of its `offered` that `features` names; its layouts, items, finishes, coverings,
    /// closets and answers are not carried. A candidate read from another room is refused before anything is written.
    public static func attach(
        _ slug: String, to candidate: Candidate, removingRoom: Bool, features: Set<String> = [], house: House,
        imports: ImportLibrary, trash: any Trashing, at date: Date = Date()
    ) throws(ImportLibraryError) -> Outcome {
        guard candidate.slug == slug else { throw .closetOfAnotherRoom(candidate.slug) }
        let (store, parent) = try house.closetParent(candidate.parentSlug)
        let origin = imports.adding(slug)
        // Read before the room may go.
        let builtIns = builtIns(of: candidate, house: house, imports: imports)
        let name = (try? house.rooms())?.first { $0.slug == slug }?.name ?? candidate.closet.name ?? slug
        func outcome(_ closetID: String, removed: Bool, warnings: [String]) -> Outcome {
            let stayed = ClosetText.builtInsStayed(name, builtIns.left, removed: removed)
            let words = [stayed, builtIns.unread].compactMap(\.self)
            return Outcome(
                closetID: closetID, removed: removed, warnings: warnings,
                builtInsLeft: words.isEmpty ? nil : words.joined(separator: " "))
        }
        let recorded = origin.flatMap { origin in
            origin.record.rooms[origin.index].attachments?.first { $0.slug == candidate.parentSlug }
        }
        let closetID: String
        let existing = attached(candidate.closet, in: parent)
        if let existing {
            closetID = existing.id
        } else {
            var closet = candidate.closet
            closet.fixedFeatures = builtIns.carried
            closet = try closet.holding(features, of: builtIns.offered, in: parent)
            if closet.fixedFeatures?.isEmpty == true { closet.fixedFeatures = nil }
            closetID = try ImportLibrary.addCloset(closet, to: parent, in: store, at: date)
        }
        // A closet just added is recorded even under an ID already there, which was another closet's.
        if let origin, existing == nil || recorded?.closetID != closetID {
            var record = origin.record
            let index = origin.index
            let unconfirmed = ImportLibrary.pending(of: record.rooms[index]).unconfirmed.contains(.ceiling)
            record.rooms[index].attach(
                ClosetAttachment(slug: candidate.parentSlug, closetID: closetID, ceilingUnconfirmed: unconfirmed))
            record.rooms[index].note(unreadBuiltIns: builtIns.unread)
            do throws(ImportLibraryError) {
                try imports.save(record)
            } catch {
                return outcome(
                    closetID, removed: false,
                    warnings: ["The import record could not be marked: \(error.description)"])
            }
        }
        guard removingRoom else { return outcome(closetID, removed: false, warnings: []) }
        do throws(HouseError) {
            // Already gone when an earlier attach removed it.
            if try house.manifest().rooms.contains(slug) { try house.removeRoom(slug, trash: trash) }
        } catch {
            return outcome(closetID, removed: false, warnings: [error.description])
        }
        var warnings: [String] = []
        do throws(ImportLibraryError) {
            try imports.release(slug)
        } catch {
            warnings.append("The import record could not be marked: \(error.description)")
        }
        return outcome(closetID, removed: true, warnings: warnings)
    }

    /// The closet of `parent` that `closet` already is: by the source's ID, or for a room without one by its outline
    /// alone, recorded or not, so an attach whose record failed can be finished. Its ID does not say, since an ID is
    /// taken again after its closet is removed.
    private static func attached(_ closet: Closet, in parent: Room) -> Closet? {
        if let uid = closet.sourceUID { return parent.closets?.first { $0.sourceUID == uid } }
        return parent.closets?.first { sameOutline($0, closet) }
    }

    /// How far apart, in meters, the corners of one closet read twice may be. An outline is stored to 0.1 mm, and two
    /// closets of one room never share one, since they may not overlap.
    static let sameOutlineTolerance = 0.01

    /// Whether the two outlines have the same corners within `tolerance`, in meters, wherever each starts.
    static func sameOutline(
        _ one: Closet, _ other: Closet, within tolerance: Double = sameOutlineTolerance
    ) -> Bool {
        func holds(_ outline: [Vec2], _ corners: [Vec2]) -> Bool {
            corners.allSatisfy { corner in outline.contains { $0.distance(to: corner) <= tolerance } }
        }
        return one.outline.count == other.outline.count && holds(one.outline, other.outline)
            && holds(other.outline, one.outline)
    }

    private static func magicPlanRoom(_ slug: String, in house: House) -> Room? {
        guard let room = try? house.store(forRoom: slug).room(), room.provenance.source == .magicPlan else {
            return nil
        }
        return room
    }

    /// MagicPlan's type of the found room `index`, as the importer names rooms by it; `nil` without the plan.
    private static func sourceType(ofRoom index: Int, planXML: Data?) -> String? {
        guard let planXML, let file = try? MagicPlanPlanFile(data: planXML) else { return nil }
        let rooms = file.floors.flatMap(\.rooms)
        guard rooms.indices.contains(index) else { return nil }
        return rooms[index].type.isEmpty ? "Room" : MagicPlanImporter.capped(rooms[index].type)
    }

    /// Whether `name` is only what the importer called a room without a label: its MagicPlan type, numbered or not
    /// ("Closet", "Closet 2"). Without a type to read, any of `MagicPlanClosetTypes.types`.
    static func isTypeAlone(_ name: String, type: String?) -> Bool {
        (type.map { Set([$0]) } ?? MagicPlanClosetTypes.types).contains { type in
            guard name.hasPrefix(type) else { return false }
            let rest = name.dropFirst(type.count)
            return rest.isEmpty || rest.first == " " && Int(rest.dropFirst()) != nil
        }
    }
}
