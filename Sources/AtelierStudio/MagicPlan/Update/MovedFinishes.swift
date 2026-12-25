import AtelierCore
import Foundation

/// The finishes a fixed object had in another room of the house, for an update that finds it here (decision 1475).
struct MovedFinish: Equatable {
    var kind: FixedFeature.Kind
    var body: SurfaceFinish?
    var counter: SurfaceFinish?
    /// The name of the room it came from.
    var room: String

    /// The finishes of the placed objects of `readings`, a room's and its closets', that `old`, the room `slug`, has in
    /// no part, by uid. An object is the same one when its uid is, and only one object of the plan has that uid. The
    /// rooms as they are now, their closets included, are asked first, then for a uid none of them has the room each of
    /// their updates replaced, the newest that has it. An object the rooms do not agree on, or that has no finish, is
    /// left out.
    static func find(for readings: [FeatureReading], old: Room, slug: String, house: House) -> [String: MovedFinish] {
        let known = Set(old.allFixedFeatures.compactMap(\.sourceUID)).union(readings.flatMap(\.repeatedUIDs))
        let wanted = Set(
            readings.flatMap(\.proposals).filter { $0.placement == .placed }.compactMap(\.feature.sourceUID)
        ).subtracting(known)
        guard !wanted.isEmpty, let rooms = try? house.rooms() else { return [:] }
        let others = rooms.filter { $0.slug != slug && $0.problem == nil }.compactMap { room in
            (try? house.store(forRoom: room.slug)).map { (name: room.name, store: $0) }
        }
        func finishes(in room: Room, named name: String, of uids: Set<String>) -> [(uid: String, finish: MovedFinish)] {
            room.allFixedFeatures.compactMap { feature in
                guard let uid = feature.sourceUID, uids.contains(uid) else { return nil }
                return (
                    uid,
                    MovedFinish(
                        kind: feature.kind, body: feature.bodyFinish, counter: feature.counterFinish, room: name)
                )
            }
        }
        var found: [String: [MovedFinish]] = [:]
        for (name, store) in others {
            guard let room = try? store.room() else { continue }
            for (uid, finish) in finishes(in: room, named: name, of: wanted) { found[uid, default: []].append(finish) }
        }
        let gone = wanted.subtracting(found.keys)
        for (name, store) in others where !gone.isEmpty {
            var left = gone
            for room in store.replacedRooms() where !left.isEmpty {
                for (uid, finish) in finishes(in: room, named: name, of: left) {
                    found[uid, default: []].append(finish)
                }
                left.subtract(room.allFixedFeatures.compactMap(\.sourceUID))
            }
        }
        return found.compactMapValues { finishes in
            guard let first = finishes.first, first.body != nil || first.counter != nil,
                finishes.allSatisfy({
                    $0.kind == first.kind && $0.body == first.body && $0.counter == first.counter
                })
            else { return nil }
            return first
        }
    }
}

extension ProjectStore {
    /// The rooms this room's updates replaced, the newest first, read without validation. A line of the history that
    /// cannot be read is passed over, so one hides no other room (decision 1729).
    fileprivate func replacedRooms() -> [Room] {
        var files: [String] = []
        try? visitHistoryFromNewest { _, line in
            if case .entry(let entry) = line, let file = entry.roomUpdate?.beforeFile { files.append(file) }
            return true
        }
        return files.compactMap { file in
            guard file.hasPrefix("room-before-"), !file.contains("/"),
                let data = try? SourceFile.read(url.appending(path: file)).data
            else { return nil }
            return try? ContractCoding.decoder.decode(Room.self, from: data)
        }
    }
}
