import AtelierCore
import Foundation

/// The fixed objects a plan has in its closets, which are left behind when a room becomes a closet of another, since a
/// `Closet` holds none (decision 1380).
struct ClosetBuiltIns: Sendable, Equatable {
    /// How many there are; `nil` when the plan could not be read.
    var count: Int?
    /// `ClosetText.builtInsLeft`, or `builtInsNotChecked`.
    var words: String
}

extension ImportLibrary {
    /// What is said of each found room of `record` at `indices` that has any in its plan, or whose plan cannot be read,
    /// by its index.
    public func builtInsLeft(in record: ImportRecord, at indices: [Int]) -> [Int: String] {
        closetBuiltIns(in: record, at: indices).mapValues(\.words)
    }

    /// The same, with whether the plan could be read: one that could not may be read later, as when iCloud brings it.
    public func readBuiltInsLeft(
        in record: ImportRecord, at indices: [Int]
    ) -> (left: [Int: String], isPlanRead: Bool) {
        let found = closetBuiltIns(in: record, at: indices)
        return (found.mapValues(\.words), found.values.allSatisfy { $0.count != nil })
    }

    func closetBuiltIns(in record: ImportRecord, at indices: [Int]) -> [Int: ClosetBuiltIns] {
        let indices = indices.filter(record.rooms.indices.contains)
        guard record.kind == .magicPlan, !indices.isEmpty else { return [:] }
        guard let data = planXML(of: record.id), (try? MagicPlanPlanFile(data: data)) != nil else {
            return Dictionary(
                indices.map {
                    ($0, ClosetBuiltIns(count: nil, words: ClosetText.builtInsNotChecked(record.rooms[$0].name)))
                }, uniquingKeysWith: { first, _ in first })
        }
        return Self.closetBuiltIns(in: record, at: indices, planXML: data, names: SymbolNames(house: house))
    }

    /// The same from a plan that reads.
    private static func closetBuiltIns(
        in record: ImportRecord, at indices: [Int], planXML: Data, names: SymbolNames
    ) -> [Int: ClosetBuiltIns] {
        var builtIns: [Int: ClosetBuiltIns] = [:]
        for index in indices where builtIns[index] == nil {
            let found = record.rooms[index]
            let reading = FeatureReading.read(
                planXML: planXML, floor: found.floor ?? "", room: found.name, found: found.room, names: names)
            builtIns[index] = ClosetText.builtInsLeft(found.name, reading).map {
                ClosetBuiltIns(count: reading.proposals.count, words: $0)
            }
        }
        return builtIns
    }

    /// What is said of the closets `room` holds, in their order: the found rooms of `record` of the same source IDs.
    static func builtInsLeft(
        byClosetsOf room: Room, in record: ImportRecord, planXML: Data, names: SymbolNames
    ) -> [String] {
        let indices = (room.closets ?? []).compactMap { closet in
            closet.sourceUID.flatMap { uid in record.rooms.firstIndex { $0.room.sourceUID == uid } }
        }
        let builtIns = closetBuiltIns(in: record, at: indices, planXML: planXML, names: names)
        return indices.compactMap { builtIns[$0]?.words }
    }
}

extension FoundRoom {
    /// The log's subject for what the room leaves behind as a closet, so its one note is found again.
    private static let builtInsSubject = "closet built-ins"

    /// Says `words` in the room's log, in place of what an earlier attachment said.
    mutating func note(builtInsLeft words: String) {
        log.entries.removeAll { $0.subject == Self.builtInsSubject }
        log.entries.append(.warning(Self.builtInsSubject, words))
    }

    /// Drops the attachments `isGone` names, and with the last one the note of what the closet left behind; whether
    /// there were any.
    mutating func dropAttachments(where isGone: (ClosetAttachment) -> Bool) -> Bool {
        guard let attachments, attachments.contains(where: isGone) else { return false }
        let kept = attachments.filter { !isGone($0) }
        self.attachments = kept.isEmpty ? nil : kept
        if kept.isEmpty { log.entries.removeAll { $0.subject == Self.builtInsSubject } }
        return true
    }
}
