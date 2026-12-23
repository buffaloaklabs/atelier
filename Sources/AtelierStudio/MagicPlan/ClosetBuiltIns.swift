import AtelierCore
import Foundation

/// The fixed objects a plan has in its closets, which are left behind when a room becomes a closet of another, since a
/// `Closet` holds none (decision 1380).
extension ImportLibrary {
    /// What `ClosetText.builtInsLeft` says of each found room of `record` at `indices` whose plan has any, by its index.
    public func builtInsLeft(in record: ImportRecord, at indices: [Int]) -> [Int: String] {
        let indices = indices.filter(record.rooms.indices.contains)
        guard !indices.isEmpty, let data = planXML(of: record.id) else { return [:] }
        return Self.builtInsLeft(in: record, at: indices, planXML: data, names: SymbolNames(house: house))
    }

    /// The same from the plan already read.
    static func builtInsLeft(
        in record: ImportRecord, at indices: [Int], planXML: Data, names: SymbolNames
    ) -> [Int: String] {
        var words: [Int: String] = [:]
        for index in indices where words[index] == nil {
            let found = record.rooms[index]
            let reading = FeatureReading.read(
                planXML: planXML, floor: found.floor ?? "", room: found.name, found: found.room, names: names)
            words[index] = ClosetText.builtInsLeft(found.name, reading)
        }
        return words
    }

    /// The same for the closets `room` holds, in their order: the found rooms of `record` of the same source IDs.
    static func builtInsLeft(
        byClosetsOf room: Room, in record: ImportRecord, planXML: Data, names: SymbolNames
    ) -> [String] {
        let indices = (room.closets ?? []).compactMap { closet in
            closet.sourceUID.flatMap { uid in record.rooms.firstIndex { $0.room.sourceUID == uid } }
        }
        let words = builtInsLeft(in: record, at: indices, planXML: planXML, names: names)
        return indices.compactMap { words[$0] }
    }
}

extension FoundRoom {
    /// Says `words` in the room's log, once however often it is attached.
    mutating func note(builtInsLeft words: String) {
        let entry = ExtractionLog.Entry.warning("closet", words)
        if !log.entries.contains(entry) { log.entries.append(entry) }
    }
}
