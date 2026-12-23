import AtelierCore
import Foundation

/// Why a room's own plan cannot be read for its built-ins.
public enum BuiltInsFinderError: Error, Sendable, Equatable, CustomStringConvertible {
    case notFromMagicPlan(slug: String)
    /// Nothing in the house says which plan it was, or the import that should holds no such room.
    case noImportNamesRoom(slug: String)
    /// The room's history, which says which plan it was last updated from, cannot be read.
    case historyUnreadable(slug: String)
    case planMissing(importID: String)
    /// `importID` is empty when an import record cannot be read and no other names the room.
    case planUnreadable(importID: String)
    /// The plan, or the record of an import that may be the room's (`importID` is then empty), is in iCloud with no copy
    /// on this Mac.
    case planNotDownloaded(importID: String)
    case update(RoomUpdateError)

    public var description: String {
        switch self {
        case .notFromMagicPlan: "This room did not come from a MagicPlan plan."
        case .noImportNamesRoom: "None of the house's imports says which plan this room came from."
        case .historyUnreadable:
            "The room's history cannot be read, so which plan the room came from is not known."
        case .planMissing: "The plan this room came from is not in the house's imports folder."
        case .planUnreadable: "The plan this room came from cannot be read."
        case .planNotDownloaded:
            "The plan this room came from is in iCloud and not on this Mac. Go online, then try again."
        case .update(let error): error.description
        }
    }
}

/// Finds the built-ins of a house room in the plan it came from, for a room added before Drawing Room read them
/// (decision 1376): a room update from the room's own plan that offers what is not in the room yet and removes nothing.
public enum BuiltInsFinder {
    /// The import whose plan the room `slug` came from, and the room's index in it: the one the newest `roomUpdate` line
    /// of the room's history names, or, with none, the one that added the room. No other plan is taken in its place when
    /// that one is missing or cannot be read. A line whose update did not stand (`wasUndone`) names nothing.
    public static func source(
        of slug: String, house: House
    ) throws(BuiltInsFinderError) -> (record: ImportRecord, foundIndex: Int) {
        try source(of: slug, house: house, isPending: SystemCloudFiles.isPending)
    }

    static func source(
        of slug: String, house: House, isPending: (URL) -> Bool
    ) throws(BuiltInsFinderError) -> (record: ImportRecord, foundIndex: Int) {
        let library = ImportLibrary(house: house)
        let store: ProjectStore
        let room: Room
        do {
            store = try house.store(forRoom: slug)
            room = try store.room()
        } catch let error as HouseError {
            throw .update(.house(error))
        } catch let error as ProjectStoreError {
            throw .update(.store(error))
        } catch {
            throw .noImportNamesRoom(slug: slug)
        }
        guard room.provenance.source == .magicPlan else { throw .notFromMagicPlan(slug: slug) }
        let history: [HistoryEntry]
        do throws(ProjectStoreError) {
            history = try store.history()
        } catch .missingFile {
            history = []
        } catch {
            throw .historyUnreadable(slug: slug)
        }
        for index in history.indices.reversed() {
            guard let update = history[index].roomUpdate else { continue }
            if wasUndone(
                update, before: history[(index + 1)...], after: history[..<index], room: room, slug: slug, store: store,
                library: library)
            {
                continue
            }
            let record = try record(update.importID, in: library, isPending: isPending)
            guard let found = foundIndex(of: update, slug: slug, in: record) else {
                throw .noImportNamesRoom(slug: slug)
            }
            return (record, found)
        }
        return try adding(slug, room: room, library: library, isPending: isPending)
    }

    /// Whether the update `line` records was undone when it failed, its line left behind (decisions 1051 and 1081): its
    /// import is not marked as updating the room, or a line of `earlier` may have marked it, and the room is the one the
    /// update kept as the room before it, with the answers of `later`, the lines after it, given to that. Undecided, it
    /// stands.
    private static func wasUndone(
        _ line: RoomUpdateRecord, before later: ArraySlice<HistoryEntry>, after earlier: ArraySlice<HistoryEntry>,
        room: Room, slug: String, store: ProjectStore, library: ImportLibrary
    ) -> Bool {
        guard let record = try? library.record(line.importID),
            !record.rooms.contains(where: { $0.status == .updated(slug: slug) })
                || earlier.contains(where: { $0.roomUpdate?.importID == line.importID }),
            line.beforeFile.hasPrefix("room-before-"), !line.beforeFile.contains("/"),
            let data = try? SourceFile.read(store.url.appending(path: line.beforeFile)).data,
            let kept = try? ContractCoding.decoder.decode(Room.self, from: data).validated()
        else { return false }
        return replays(later, on: kept, giving: room)
    }

    /// Whether the answers and type changes of `lines`, given to `kept` in order, make `room`. An `addCloset` line does
    /// not hold the ID the room gave the closet, which skips those the layouts' ignored findings named that day (decision
    /// 1432), so the lines are read first with the lowest free IDs, and then with each ID a closet may have: that one,
    /// and those `room` or a later line names.
    private static func replays(_ lines: ArraySlice<HistoryEntry>, on kept: Room, giving room: Room) -> Bool {
        var named = Set((room.closets ?? []).map(\.id))
        for line in lines {
            switch line.roomAnswer {
            case .setCloset(let closet): named.insert(closet.id)
            case .removeCloset(let closetID): named.insert(closetID)
            default: break
            }
        }
        return replays(lines, on: kept, giving: room, named: [])
            || replays(lines, on: kept, giving: room, named: named)
    }

    /// `replays`, a new closet taking the lowest free ID or one of `named`. A closet no later line removes is in `room`,
    /// which lists its closets in the order they were added, so a reading that says otherwise is dropped. An answer is not
    /// asked again what was not asked when it was given, as a closet's ceiling was not before decision 1430.
    private static func replays(
        _ lines: ArraySlice<HistoryEntry>, on kept: Room, giving room: Room, named: Set<String>
    ) -> Bool {
        // More readings than this leave the line undecided: closets added and removed again and again.
        let most = 100
        let closetIDs = (room.closets ?? []).map(\.id)
        var possible = [kept]
        for (index, line) in zip(lines.indices, lines) {
            if let answer = line.roomAnswer {
                let removedLater = Set(
                    lines[(index + 1)...].compactMap { later -> String? in
                        if case .removeCloset(let closetID) = later.roomAnswer { closetID } else { nil }
                    })
                var answered: [Room] = []
                for before in possible {
                    for reserved in reservations(for: answer, in: before, named: named) {
                        guard let after = try? before.applying(answer, reservingClosetIDs: reserved).validated(),
                            closetIDs.starts(
                                with: (after.closets ?? []).map(\.id).filter { !removedLater.contains($0) }),
                            !answered.contains(after)
                        else { continue }
                        answered.append(after)
                    }
                    guard answered.count <= most else { return false }
                }
                possible = answered
            } else if let change = line.roomTypeChange {
                for index in possible.indices { possible[index].roomType = change.to }
            }
        }
        return possible.contains(room)
    }

    /// The IDs to reserve so that a closet `answer` adds takes, in turn, the lowest free ID and each one of `named` that
    /// is free; none to reserve for any other answer.
    private static func reservations(for answer: RoomAnswer, in room: Room, named: Set<String>) -> [Set<String>] {
        guard case .addCloset = answer else { return [[]] }
        let lowest = room.nextClosetID
        var reservations: [Set<String>] = [[]]
        for id in named.subtracting([lowest]).sorted() {
            guard let number = Int(id.dropFirst("closet-".count)), (2...999).contains(number) else { continue }
            let below = Set((1..<number).map { "closet-\($0)" })
            if room.nextClosetID(reserving: below) == id { reservations.append(below) }
        }
        return reservations
    }

    /// The record `id`, or why it cannot be read.
    private static func record(
        _ id: String, in library: ImportLibrary, isPending: (URL) -> Bool
    ) throws(BuiltInsFinderError) -> ImportRecord {
        do throws(ImportLibraryError) {
            return try library.record(id)
        } catch .unknownRecord {
            throw .planMissing(importID: id)
        } catch {
            throw isPending(recordFile(id, in: library))
                ? .planNotDownloaded(importID: id) : .planUnreadable(importID: id)
        }
    }

    private static func recordFile(_ id: String, in library: ImportLibrary) -> URL {
        library.url.appending(path: id).appending(path: ImportLibrary.recordFile)
    }

    /// The found room of `record` the update `line` read: the one marked with the room's slug among those of its name and
    /// floor, else the one with its uid, else the only one.
    private static func foundIndex(of line: RoomUpdateRecord, slug: String, in record: ImportRecord) -> Int? {
        let named = record.rooms.indices.filter {
            record.rooms[$0].name == line.foundRoom && record.rooms[$0].floor == line.floor
        }
        return named.first { record.rooms[$0].status.slug == slug }
            ?? named.first { line.sourceUID != nil && record.rooms[$0].room.sourceUID == line.sourceUID }
            ?? (named.count == 1 ? named[0] : nil)
    }

    /// The record that added the room. A room deleted and added again under one name leaves two that say so: the one the
    /// room's own date names, else the newest.
    private static func adding(
        _ slug: String, room: Room, library: ImportLibrary, isPending: (URL) -> Bool
    ) throws(BuiltInsFinderError) -> (record: ImportRecord, foundIndex: Int) {
        let (records, unreadable) = library.readRecords()
        let adding = records.filter { $0.kind == .magicPlan }.compactMap { record in
            record.rooms.firstIndex { $0.status == .added(slug: slug) }.map { (record: record, foundIndex: $0) }
        }
        let dated = adding.first {
            abs($0.record.importedAt.timeIntervalSince(room.provenance.capturedAt)) < 1
        }
        if let dated { return dated }
        // The one that cannot be read may be the one that added the room.
        guard unreadable.isEmpty else {
            throw unreadable.contains { isPending(recordFile($0.id, in: library)) }
                ? .planNotDownloaded(importID: "") : .planUnreadable(importID: "")
        }
        guard let newest = adding.first else { throw .noImportNamesRoom(slug: slug) }
        return newest
    }

    /// Why the room `slug` has no stored plan to read, `nil` when it has one; the plan itself is not read.
    public static func problem(forRoom slug: String, house: House) -> BuiltInsFinderError? {
        do throws(BuiltInsFinderError) {
            let id = try source(of: slug, house: house).record.id
            return hasPlan(id, house: house) ? nil : .planMissing(importID: id)
        } catch {
            return error
        }
    }

    /// The same for a room already read, among `records`, for a menu: `nil` without reading the room's history when one
    /// of them names it and holds its plan, since `review` settles which plan it is.
    public static func problem(
        forRoom slug: String, isMagicPlan: Bool, records: [ImportRecord], house: House
    ) -> BuiltInsFinderError? {
        guard isMagicPlan else { return .notFromMagicPlan(slug: slug) }
        let hasOne = records.contains { record in
            record.kind == .magicPlan && record.rooms.contains { $0.status.slug == slug }
                && hasPlan(record.id, house: house)
        }
        return hasOne ? nil : problem(forRoom: slug, house: house)
    }

    private static func plan(_ id: String, house: House) -> URL {
        ImportLibrary(house: house).url.appending(path: id).appending(path: "plan.xml")
    }

    private static func hasPlan(_ id: String, house: House) -> Bool {
        FileManager.default.fileExists(atPath: plan(id, house: house).path)
    }

    /// The review of bringing the built-ins `choices` names into the room `slug` from its stored plan. Writes nothing;
    /// `RoomUpdater.apply` applies it.
    public static func review(
        forRoom slug: String, house: House, choices: RoomUpdateChoices = .defaults
    ) throws(BuiltInsFinderError) -> RoomUpdateReview {
        try review(forRoom: slug, house: house, choices: choices, isPending: SystemCloudFiles.isPending)
    }

    /// `isPending` says whether iCloud holds a file this Mac has no copy of.
    static func review(
        forRoom slug: String, house: House, choices: RoomUpdateChoices = .defaults, isPending: (URL) -> Bool
    ) throws(BuiltInsFinderError) -> RoomUpdateReview {
        let (record, index) = try source(of: slug, house: house, isPending: isPending)
        guard hasPlan(record.id, house: house) else { throw .planMissing(importID: record.id) }
        guard let data = ImportLibrary(house: house).planXML(of: record.id), (try? MagicPlanPlanFile(data: data)) != nil
        else {
            // Reading a file in iCloud fetches it, so one still not here could not be fetched.
            throw isPending(plan(record.id, house: house))
                ? .planNotDownloaded(importID: record.id) : .planUnreadable(importID: record.id)
        }
        do throws(RoomUpdateError) {
            return try RoomUpdater.review(
                record: record, match: RoomUpdateMatch(foundIndex: index, slug: slug, how: .importRecord), house: house,
                choices: choices, planXML: data, rereading: true)
        } catch {
            throw .update(error)
        }
    }
}
