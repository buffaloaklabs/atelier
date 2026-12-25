import AtelierCore
import Foundation

/// The fixed objects a plan has in one closet, to choose from (decision 1815): read from the closet's own room of the
/// plan, and in the frame of the room it is a closet of.
public struct ClosetFeatures: Sendable, Equatable, Identifiable {
    /// The closet's room among the import's.
    public var foundIndex: Int
    /// What the closet is called.
    public var title: String
    /// The closet's outline as a room, whose walls the objects' lines name.
    public var room: Room
    /// Placed in that closet and under its ceiling (`FeatureReading.fitted(to:)`).
    public var reading: FeatureReading

    public var id: Int { foundIndex }

    /// `reading`, of the found room `other` that `proposal` makes a closet of `parent`, placed in that closet. A uid
    /// that `parentReading`, the parent's own, has too is on neither (decision 1817). `nil` when the plan does not say
    /// where the two stand.
    public init?(
        _ reading: FeatureReading, of other: Room, as proposal: ClosetProposal, of parent: Room,
        parentReading: FeatureReading
    ) {
        guard let moved = reading.inCloset(proposal.foundIndex, from: other, of: parent) else { return nil }
        var readings = [proposal.foundIndex: moved]
        _ = FeatureReading.settingApart(parentReading, &readings)
        self.init(
            foundIndex: proposal.foundIndex, title: proposal.closet.name ?? other.name,
            room: proposal.closet.space(in: parent),
            reading: (readings[proposal.foundIndex] ?? .none).fitted(to: proposal.closet, in: parent))
    }

    init(foundIndex: Int, title: String, room: Room, reading: FeatureReading) {
        self.foundIndex = foundIndex
        self.title = title
        self.room = room
        self.reading = reading
    }

    /// The IDs of the objects `--accept-features` brings in.
    public var recommendedIDs: Set<String> { Set(reading.proposals.filter(\.isRecommended).map(\.id)) }
}

/// A closet's proposals in an update or a rereading, as a plan of the closet alone (decision 1815): `plan.before` and
/// `plan.room` are the closet as a room of its outline, and only the plan's features say anything.
public struct ClosetFeaturePlan: Sendable, Identifiable {
    public var closetID: String
    public var title: String
    public var plan: RoomUpdatePlan

    public var id: String { closetID }
}

extension Closet {
    /// The closet as a room of its outline alone, without its doors, for placing what is built into it. Its walls are
    /// `closet-1-wall-1` and on, as `asRoom(in:)` has them, which `RoomUpdateText` calls "the closet's wall 1".
    func space(in room: Room) -> Room {
        let polygon = self.polygon.normalized()
        let walls = polygon.edges.enumerated().map { index, edge in
            Wall(id: "\(id)-wall-\(index + 1)", start: edge.a, end: edge.b, height: ceilingHeight)
        }
        return Room(
            id: id, name: ClosetText.title(self), roomType: .other, outline: polygon.vertices,
            ceilingHeight: ceilingHeight, walls: walls, openings: [], fixedFeatures: fixedFeatures ?? [],
            provenance: room.provenance)
    }
}

extension FeatureReading {
    /// The reading of a closet's own room `other` as one of the closet of `parent`, which is on the same floor: its
    /// objects in the parent's frame, their IDs led by `foundIndex`, since an object with no uid is named by its place in
    /// its room. `nil` when either room does not say where it stands.
    func inCloset(_ foundIndex: Int, from other: Room, of parent: Room) -> FeatureReading? {
        guard let shift = ClosetAdjacency.shift(from: other, to: parent) else { return nil }
        var reading = moved(by: shift)
        for index in reading.proposals.indices {
            reading.proposals[index].id = "\(foundIndex)/\(reading.proposals[index].id)"
        }
        return reading
    }

    func moved(by shift: Vec2) -> FeatureReading {
        var reading = self
        for index in reading.proposals.indices {
            reading.proposals[index].feature.footprint.center =
                MagicPlanImporter.round(reading.proposals[index].feature.footprint.center + shift)
        }
        return reading
    }

    /// The reading placed in `closet`, whose shape and ceiling may be the owner's and not the plan's (decision 1816). A
    /// footprint just past the outline is slid in, a height nobody gave is the kind's own under this ceiling, and what
    /// hangs hangs under it. What does not fit says why in its `placement`.
    func fitted(to closet: Closet, in room: Room) -> FeatureReading {
        let space = closet.space(in: room)
        let ceiling = closet.ceilingHeight
        var reading = self
        for index in reading.proposals.indices where reading.proposals[index].placement != .noPosition {
            var proposal = reading.proposals[index]
            defer { reading.proposals[index] = proposal }
            guard proposal.feature.kind.isAllowedInClosets else {
                proposal.placement = .notInClosets
                continue
            }
            let isOverhead = proposal.feature.elevation != nil
            if !proposal.heightFromFile {
                proposal.feature.height = FeatureDefaults.height(
                    of: proposal.feature.kind, ceiling: ceiling, overhead: isOverhead)
            }
            guard proposal.feature.height <= ceiling + 0.01 else {
                proposal.placement = .aboveCeiling
                continue
            }
            if isOverhead {
                proposal.feature.elevation = max(
                    0, min(FeatureDefaults.wallCabinetElevation, ceiling - proposal.feature.height))
            }
            guard
                let by = Self.slide(proposal.feature.footprint, into: space, upTo: FeatureDefaults.slideLimit)
            else {
                proposal.placement = .outsideCloset
                continue
            }
            proposal.placement = .placed
            proposal.feature.footprint.center = proposal.feature.footprint.center + by
            if by != .zero { proposal.slid = (proposal.slid ?? 0) + by.length }
        }
        return reading
    }

    /// The placed proposals `chosen` names as features, numbered by `numbers`. One whose uid is among `uids`, those the
    /// room and its closets have, goes without it, since one object of a room holds a uid.
    func features(
        _ chosen: Set<String>, numbers: inout FeatureNumbers, uids: inout Set<String>
    ) -> [(proposal: FeatureProposal, feature: FixedFeature)] {
        proposals.filter { $0.placement == .placed && chosen.contains($0.id) }.map { proposal in
            var feature = numbers.named(proposal.feature)
            if let uid = feature.sourceUID, !uids.insert(uid).inserted { feature.sourceUID = nil }
            return (proposal, feature)
        }
    }
}

extension Closet {
    /// The closet with the proposals of `features` that `chosen` names built in, their IDs free in `room`. Refuses one
    /// that is not there or does not fit.
    public func holding(
        _ chosen: Set<String>, of features: ClosetFeatures?, in room: Room
    ) throws(ImportLibraryError) -> Closet {
        guard !chosen.isEmpty else { return self }
        let reading = features?.reading ?? .none
        if let missing = chosen.subtracting(reading.proposals.filter { $0.placement == .placed }.map(\.id)).min() {
            throw .unknownFeature(missing)
        }
        var with = room
        with.closets = (room.closets ?? []) + [self]
        var numbers = FeatureNumbers(room: with)
        var uids = Set(with.allFixedFeatures.compactMap(\.sourceUID))
        var closet = self
        closet.fixedFeatures =
            (fixedFeatures ?? []) + reading.features(chosen, numbers: &numbers, uids: &uids).map(\.feature)
        return closet
    }
}

extension FixedFeature.Kind {
    /// Whether a closet can hold one: anything but a fireplace, as `Room.validated()` says (decision 1810).
    var isAllowedInClosets: Bool { self != .fireplace }
}

extension FixedFeature {
    /// Whether `other` is this object: the same uid, or one of its family in the same place, to a centimeter.
    func isSameObject(as other: FixedFeature) -> Bool {
        if let uid = sourceUID, uid == other.sourceUID { return true }
        return kind.updateFamily.contains(other.kind) && footprint.center.distance(to: other.footprint.center) <= 0.01
            && abs(bottom - other.bottom) <= 0.01
    }
}

extension ImportLibrary {
    /// The fixed objects of the found rooms `closets` of `record`, each as a closet of `parent`, by index and not yet
    /// placed in any closet; `nil` when the plan cannot be read.
    static func closetReadings(
        _ closets: [Int], in record: ImportRecord, of parent: Room, planXML: Data?, names: SymbolNames
    ) -> [Int: FeatureReading]? {
        guard let planXML, (try? MagicPlanPlanFile(data: planXML)) != nil else { return nil }
        var readings: [Int: FeatureReading] = [:]
        for index in Set(closets) where record.rooms.indices.contains(index) {
            let found = record.rooms[index]
            readings[index] = FeatureReading.read(
                planXML: planXML, floor: found.floor ?? "", room: found.name, found: found.room, names: names
            ).inCloset(index, from: found.room, of: parent)
        }
        return readings
    }

    /// The fixed objects in each room the found room `index` of record `id` opens into, as closets of it, for the Add
    /// sheet (decision 1815): in the order of its `adjoining`, those with none left out. Empty for a capture and for a
    /// plan that cannot be read, which `unreadBuiltIns` says.
    public func closetFeatures(of index: Int, in id: String) -> [ClosetFeatures] {
        guard let record = try? record(id), record.kind == .magicPlan, record.rooms.indices.contains(index) else {
            return []
        }
        let found = record.rooms[index]
        let adjoining = found.adjoining ?? []
        let readings = Self.closetReadings(
            adjoining.map(\.foundIndex), in: record, of: found.room, planXML: planXML(of: id),
            names: SymbolNames(house: house))
        return adjoining.compactMap { proposal in
            guard let reading = readings?[proposal.foundIndex], !reading.proposals.isEmpty else { return nil }
            return ClosetFeatures(
                foundIndex: proposal.foundIndex,
                title: proposal.closet.name ?? record.name(ofRoom: proposal.foundIndex),
                room: proposal.closet.space(in: found.room),
                reading: reading.fitted(to: proposal.closet, in: found.room))
        }
    }

    /// The fixed objects the found room `index` of `record` would have as `closet`, the closet `proposal` makes of it in
    /// the house room `room` beside the found room `parent`; `nil` when the plan cannot be read.
    static func closetFeatures(
        of index: Int, in record: ImportRecord, as closet: Closet, proposed proposal: ClosetProposal,
        by parent: FoundRoom,
        in room: Room, planXML: Data?, names: SymbolNames
    ) -> ClosetFeatures? {
        guard
            var readings = closetReadings([index], in: record, of: parent.room, planXML: planXML, names: names),
            let planXML
        else { return nil }
        // A uid the parent's own objects have too names neither (decision 1817).
        _ = FeatureReading.settingApart(
            FeatureReading.read(
                planXML: planXML, floor: parent.floor ?? "", room: parent.name, found: parent.room, names: names),
            &readings)
        let shift =
            closet.outline.first.flatMap { own in proposal.closet.outline.first.map { own - $0 } } ?? .zero
        return ClosetFeatures(
            foundIndex: index, title: closet.name ?? record.name(ofRoom: index), room: closet.space(in: room),
            reading: (readings[index] ?? .none).moved(by: shift).fitted(to: closet, in: room))
    }

    /// The fixed objects the found room `index` of record `id` would bring as a closet of the house room `slug`, for
    /// Attach as a Closet to… (decision 1815); `nil` when there are none, the plan cannot be read, which `unreadBuiltIns` says, or
    /// the room has the closet already.
    public func closetFeatures(of index: Int, in id: String, attachingTo slug: String) -> ClosetFeatures? {
        guard let record = try? record(id), record.rooms.indices.contains(index),
            let target = try? attachTargets(for: index, of: id).first(where: { $0.slug == slug }),
            let room = try? house.closetParent(slug).room
        else { return nil }
        let parent = record.rooms[target.parentIndex]
        guard let closet = try? Self.closet(of: target.proposal, from: parent.room, in: room),
            !(room.closets ?? []).contains(where: {
                closet.sourceUID == nil ? HouseClosetAttach.sameOutline($0, closet) : $0.sourceUID == closet.sourceUID
            }),
            let features = Self.closetFeatures(
                of: index, in: record, as: closet, proposed: target.proposal, by: parent, in: room,
                planXML: planXML(of: id), names: SymbolNames(house: house)),
            !features.reading.proposals.isEmpty
        else { return nil }
        return features
    }

    /// What is said of each found room of `record` at `indices` that may have fixed objects nobody can offer, since its
    /// plan cannot be read, as when iCloud has not brought it (decision 1380).
    public func unreadBuiltIns(in record: ImportRecord, at indices: [Int]) -> [Int: String] {
        let indices = indices.filter(record.rooms.indices.contains)
        guard record.kind == .magicPlan, !indices.isEmpty,
            planXML(of: record.id).flatMap({ try? MagicPlanPlanFile(data: $0) }) == nil
        else { return [:] }
        return Dictionary(
            indices.map { ($0, ClosetText.builtInsNotChecked(record.rooms[$0].name)) },
            uniquingKeysWith: { first, _ in first })
    }
}

extension FoundRoom {
    /// The log's subject for what could not be read of the room as a closet, so its one note is found again.
    private static let builtInsSubject = "closet built-ins"

    /// Says `words` in the room's log, in place of what an earlier attachment said; `nil` says nothing.
    mutating func note(unreadBuiltIns words: String?) {
        log.entries.removeAll { $0.subject == Self.builtInsSubject }
        if let words { log.entries.append(.warning(Self.builtInsSubject, words)) }
    }

    /// Takes out what a build from before a closet held built-ins said it could not hold (decision 1815).
    mutating func dropOutdatedBuiltInsNote() {
        log.entries.removeAll {
            $0.subject == Self.builtInsSubject && $0.message.contains("A closet can't hold built-ins")
        }
    }

    /// Drops the attachments `isGone` names, and with the last one the note of what could not be read; whether there
    /// were any.
    mutating func dropAttachments(where isGone: (ClosetAttachment) -> Bool) -> Bool {
        guard let attachments, attachments.contains(where: isGone) else { return false }
        let kept = attachments.filter { !isGone($0) }
        self.attachments = kept.isEmpty ? nil : kept
        if kept.isEmpty { log.entries.removeAll { $0.subject == Self.builtInsSubject } }
        return true
    }
}
