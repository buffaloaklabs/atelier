import AtelierCore
import Foundation

/// One import: the file read and the rooms found in it, `<house>/imports/<id>/import.json` (decision 360). The studio's
/// own file, like the style photo library's index, with no schema in `schemas/`: written at version 1, 2 when a found
/// room updated a house room (`FoundRoom.Status.updated`, decision 1041), or 3 when one is attached to a house room as a
/// closet (`FoundRoom.attachments`, decision 1322), so an older build refuses that record as newer rather than reading
/// it as malformed or dropping what it does not know.
public struct ImportRecord: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 3

    /// The lowest version that holds `rooms`.
    public static func schemaVersion(for rooms: [FoundRoom]) -> Int {
        if rooms.contains(where: { $0.attachments?.isEmpty == false }) { return 3 }
        return rooms.contains { if case .updated = $0.status { true } else { false } } ? 2 : 1
    }

    public var schemaVersion: Int
    /// `<yyyyMMdd-HHmmss>` in UTC, numbered `-2`, `-3`, … when taken; never the source's name.
    public var id: String
    public var kind: ImportSourceKind
    /// The path the person chose, kept only in the house's own folder.
    public var sourcePath: String
    public var importedAt: Date
    /// The plan-wide log; empty for a capture.
    public var log: ExtractionLog
    public var rooms: [FoundRoom]

    public init(
        schemaVersion: Int = 1, id: String, kind: ImportSourceKind,
        sourcePath: String, importedAt: Date, log: ExtractionLog, rooms: [FoundRoom]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.kind = kind
        self.sourcePath = sourcePath
        self.importedAt = importedAt
        self.log = log
        self.rooms = rooms
    }

    /// The source's name for a person: the file's, or for a MagicPlan plan the folder holding `plan.xml`.
    public var sourceName: String {
        let url = URL(fileURLWithPath: sourcePath)
        return url.lastPathComponent == "plan.xml"
            ? url.deletingLastPathComponent().lastPathComponent : url.lastPathComponent
    }

    /// "2 of 3 added".
    public var progress: String {
        "\(rooms.filter(\.isAdded).count) of \(rooms.count) added"
    }
}

/// `<house>/imports/`: one folder per import, holding `import.json` and a copy of the file read (`plan.xml` for
/// MagicPlan, the capture JSON for a capture), so a record still describes what was read when the source moves
/// (decision 360). Records are written whole through an atomic replace; only the studio writes them.
public struct ImportLibrary: Sendable {
    static let recordFile = "import.json"

    public let house: House
    /// The `imports/` folder.
    public let url: URL

    public init(house: House) {
        self.house = house
        url = house.url.appending(path: "imports")
    }

    /// Every record, newest first, and a line in plain words for each that could not be read (decision 1853).
    public func records() -> (records: [ImportRecord], problems: [HouseFileProblem]) {
        let read = readRecords()
        let problems = read.unreadable.map { unread in
            let problem = HouseFileProblem(unread.error)
            return HouseFileProblem(words: "\(unread.id): \(problem.words)", detail: problem.detail)
        }
        return (read.records, problems)
    }

    /// The same, with the ID of each import whose record cannot be read.
    func readRecords() -> (records: [ImportRecord], unreadable: [(id: String, error: ImportLibraryError)]) {
        guard PieceCatalog.FileKind.of(url) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        else { return ([], []) }
        var records: [ImportRecord] = []
        var unreadable: [(id: String, error: ImportLibraryError)] = []
        // The names file stands beside the imports, and so does iCloud's copy of it (decision 752).
        let copies = ConflictCopies.find(in: url, listed: [], subfolders: []).map(\.lastPathComponent)
            .filter { ConflictCopies.originalName(of: $0) == SymbolNames.fileName }
        let skipped = Set(copies + [SymbolNames.fileName])
        for name in names.sorted() where !name.hasPrefix(".") && !skipped.contains(name) {
            do throws(ImportLibraryError) {
                records.append(try record(name))
            } catch {
                unreadable.append((name, error))
            }
        }
        records.sort { ($0.importedAt, $0.id) > ($1.importedAt, $1.id) }
        return (records, unreadable)
    }

    /// The record `id`.
    public func record(_ id: String) throws(ImportLibraryError) -> ImportRecord {
        guard Self.isSafeID(id) else { throw .unknownRecord(id) }
        let file = url.appending(path: id).appending(path: Self.recordFile)
        guard PieceCatalog.FileKind.of(url.appending(path: id)) == .directory else { throw .unknownRecord(id) }
        guard PieceCatalog.FileKind.of(file) == .regular else {
            throw .unreadable("\(Self.recordFile) is missing or not a regular file")
        }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion {
            if version > ImportRecord.currentSchemaVersion {
                throw .house(
                    .store(
                        .newerSchemaVersion(
                            file: Self.recordFile, found: version, supported: ImportRecord.currentSchemaVersion)))
            }
            if version < 1 { throw .unreadable("schemaVersion is \(version); it must be at least 1") }
        }
        do {
            return try ContractCoding.decoder.decode(ImportRecord.self, from: data)
        } catch {
            throw .unreadable(String(describing: error))
        }
    }

    /// The copy of `plan.xml` kept with the MagicPlan record `id`, read through `SourceFile`; `nil` for a capture's
    /// record or a copy that cannot be read (decision 577).
    public func planXML(of id: String) -> Data? {
        guard let record = try? record(id), record.kind == .magicPlan else { return nil }
        return try? SourceFile.read(url.appending(path: id).appending(path: "plan.xml")).data
    }

    /// Reads `source` (`RoomImport.read`) into a new record, copying the file read beside it.
    @discardableResult
    public func create(from source: URL, at date: Date = Date()) throws(ImportLibraryError) -> ImportRecord {
        let result: RoomImport.Result
        do {
            result = try RoomImport.read(source, at: date)
        } catch {
            throw .read(error)
        }
        let id = newID(at: date)
        let folder = url.appending(path: id)
        try createFolder(of: id)
        do {
            for file in result.files {
                try file.data.write(to: folder.appending(path: file.name), options: [.withoutOverwriting])
            }
        } catch {
            throw .unwritable(error.localizedDescription)
        }
        let record = ImportRecord(
            id: id, kind: result.kind, sourcePath: source.path, importedAt: date, log: result.log, rooms: result.rooms)
        try write(record)
        return record
    }

    /// The fixed objects the plan places in the found room `index` of record `id` (decision 1374), read from the stored
    /// plan with the house's catalog names, under `ceilingHeight` when it is a height the room can have, else the
    /// plan's; `.none` for a capture, or a plan or record that cannot be read.
    public func features(of index: Int, in id: String, ceilingHeight: Double? = nil) -> FeatureReading {
        guard let record = try? record(id), record.rooms.indices.contains(index) else { return .none }
        let found = record.rooms[index]
        let room = ceilingHeight.flatMap { try? found.room.answering(.ceilingHeight($0)) }
        return features(of: found, in: id, room: room ?? found.room)
    }

    /// The same for `found`, as features of `room`: the found room, perhaps with another ceiling.
    private func features(of found: FoundRoom, in id: String, room: Room) -> FeatureReading {
        guard let data = planXML(of: id) else { return .none }
        return FeatureReading.read(
            planXML: data, floor: found.floor ?? "", room: found.name, found: room, names: SymbolNames(house: house))
    }

    /// Adds the found room `index` of record `id` to the house as `name`, with `ceilingHeight` (through
    /// `Room.answering(.ceilingHeight)`, so the bounds are the checklist's) and `roomType`, and marks it added. Refuses
    /// a room already added and one that does not validate. The room's `name` becomes `name` and its `id` the slug the
    /// house gives its package, so two rooms of one label carry different ids. A ceiling different from the one found
    /// is no longer unconfirmed.
    ///
    /// The proposals `closets` names, indices into the found room's `adjoining`, are attached to the room before it is
    /// written (decision 1322): every recognized one by default, none for `[]`. Each attached closet's own found room
    /// gains a `ClosetAttachment` and keeps its status. One that cannot be attached is left out, and the room's log
    /// says why.
    ///
    /// The fixed objects `features` names, by their proposals' IDs in `features(of:in:)`, are brought in before the
    /// closets (decision 1374), read again at `ceilingHeight` so that what hangs fits under it; none by default. Refuses
    /// one the plan does not place in the room, and a room that would not validate with them. Those of a closet, by
    /// their IDs in `closetFeatures(of:in:)`, are built into it as it is attached (decision 1815), so one of a closet
    /// `closets` does not name is refused as well.
    @discardableResult
    public func add(
        _ index: Int, of id: String, name: String, ceilingHeight: Double, roomType: RoomType, closets: [Int]? = nil,
        features: Set<String> = []
    ) throws(ImportLibraryError) -> HouseRoom {
        try addReporting(
            index, of: id, name: name, ceilingHeight: ceilingHeight, roomType: roomType, closets: closets,
            features: features
        ).room
    }

    /// `add`, with the sentence the log keeps for each closet that could not be attached, and one for each whose chosen
    /// fixed objects stayed out with it or whose plan could not be read, which its own found room's log keeps (decisions
    /// 1380 and 1815).
    public func addReporting(
        _ index: Int, of id: String, name: String, ceilingHeight: Double, roomType: RoomType, closets: [Int]?,
        features chosen: Set<String> = []
    ) throws(ImportLibraryError) -> (room: HouseRoom, notAttached: [String], builtInNotes: [String]) {
        var record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        var found = record.rooms[index]
        guard !found.isAdded else { throw .alreadyAdded(index) }
        if let first = found.issues.first { throw .roomDoesNotValidate(first) }
        let proposals = try found.closetProposals(closets)
        var room: Room
        do throws(RoomAnswerError) {
            room = try found.room.answering(.ceilingHeight(ceilingHeight))
        } catch {
            throw .answer(error)
        }
        var ofClosets: [Int: FeatureReading] = [:]
        if !chosen.isEmpty {
            let plan = planXML(of: id)
            ofClosets =
                Self.closetReadings(
                    proposals.map(\.foundIndex), in: record, of: found.room, planXML: plan,
                    names: SymbolNames(house: house)) ?? [:]
            // A uid the room and a closet both have names neither (decision 1817).
            let reading = FeatureReading.settingApart(features(of: found, in: id, room: room), &ofClosets)
            for proposal in proposals {
                ofClosets[proposal.foundIndex] =
                    ofClosets[proposal.foundIndex]?.fitted(to: proposal.closet, in: room)
            }
            let inClosets = Set(ofClosets.values.flatMap { $0.placedIDs })
            let own = chosen.subtracting(inClosets)
            if let missing = own.subtracting(reading.placedIDs).min() { throw .unknownFeature(missing) }
            let (withFeatures, issues) = reading.adding(own, to: room).normalized()
            if let first = issues.first { throw Self.refusal(first, adding: own, from: reading, to: room) }
            room = withFeatures
        }
        let attaching = Self.attaching(proposals, to: room)
        room = try Self.building(chosen, of: ofClosets, into: attaching.attached, of: attaching.room)
        func notAttached(_ reason: KeyPath<RefusedCloset, String>) -> [String] {
            attaching.refused.map { refusal in
                ClosetText.notAttached(
                    refusal.proposal.closet.name ?? record.name(ofRoom: refusal.proposal.foundIndex),
                    reason: refusal[keyPath: reason])
            }
        }
        // The log keeps the answer's own words, with meters; a person reads the others.
        found.log.entries.append(contentsOf: notAttached(\.reason).map { .warning("closet", $0) })
        if abs(ceilingHeight - found.room.ceilingHeight) > 1e-9 { found.unconfirmed.removeAll { $0 == .ceiling } }
        let slug: String
        do throws(HouseError) {
            slug = house.uniqueSlug(for: name, in: try house.manifest())
        } catch {
            throw .house(error)
        }
        room.name = name
        room.id = slug
        room.roomType = roomType
        let added: HouseRoom
        do throws(HouseError) {
            added = try house.addRoom(room, name: name)
        } catch {
            throw .house(error)
        }
        found.status = .added(slug: added.slug)
        record.rooms[index] = found
        let unread = unreadBuiltIns(in: record, at: attaching.attached.map(\.proposal.foundIndex))
        for (proposal, closetID) in attaching.attached where record.rooms.indices.contains(proposal.foundIndex) {
            record.rooms[proposal.foundIndex].note(unreadBuiltIns: unread[proposal.foundIndex])
            record.rooms[proposal.foundIndex].attach(
                ClosetAttachment(slug: added.slug, closetID: closetID, ceilingUnconfirmed: proposal.ceilingUnconfirmed))
        }
        try write(record)
        let refused = attaching.refused.compactMap { refusal -> String? in
            let index = refusal.proposal.foundIndex
            let count = ofClosets[index].map { chosen.intersection($0.placedIDs).count } ?? 0
            guard count > 0 else { return nil }
            return ClosetText.builtInsNotBrought(refusal.proposal.closet.name ?? record.name(ofRoom: index), count)
        }
        return (
            added, notAttached(\.words), refused + attaching.attached.compactMap { unread[$0.proposal.foundIndex] }
        )
    }

    /// `room` with the proposals of `readings` that `chosen` names built into its closets `attached`. Refuses one the
    /// room does not validate with.
    private static func building(
        _ chosen: Set<String>, of readings: [Int: FeatureReading],
        into attached: [(proposal: ClosetProposal, closetID: String)], of room: Room
    ) throws(ImportLibraryError) -> Room {
        var numbers = FeatureNumbers(room: room)
        var uids = Set(room.allFixedFeatures.compactMap(\.sourceUID))
        var built = room
        for (proposal, closetID) in attached {
            guard let reading = readings[proposal.foundIndex],
                let position = built.closets?.firstIndex(where: { $0.id == closetID })
            else { continue }
            var held = built.closets?[position].fixedFeatures ?? []
            for (object, feature) in reading.features(chosen, numbers: &numbers, uids: &uids) {
                built.closets?[position].fixedFeatures = held + [feature]
                held.append(feature)
                built.schemaVersion = built.lowestSchemaVersion
                if let first = built.normalized().issues.first {
                    throw .objectDoesNotValidate(
                        FeatureProposalGroups.line(for: object, in: proposal.closet.space(in: room)), first)
                }
            }
        }
        return built.allFixedFeatures.count == room.allFixedFeatures.count ? room : built.normalized().room
    }

    /// Why `room` does not validate with the `chosen` objects: the first of them, in the plan's order, that it does not
    /// validate with, or the room itself when it does not without any.
    private static func refusal(
        _ issue: ValidationIssue, adding chosen: Set<String>, from reading: FeatureReading, to room: Room
    ) -> ImportLibraryError {
        if let own = room.normalized().issues.first { return .roomDoesNotValidate(own) }
        var added = Set<String>()
        for proposal in reading.proposals where chosen.contains(proposal.id) {
            added.insert(proposal.id)
            if let first = reading.adding(added, to: room).normalized().issues.first {
                return .objectDoesNotValidate(FeatureProposalGroups.line(for: proposal, in: room), first)
            }
        }
        return .roomDoesNotValidate(issue)
    }

    /// Marks the found room `index` skipped; refused for a room already added.
    public func skip(_ index: Int, of id: String) throws(ImportLibraryError) {
        var record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        guard !record.rooms[index].isAdded else { throw .alreadyAdded(index) }
        record.rooms[index].status = .skipped
        try write(record)
    }

    /// Fixes a found room that does not validate (decision 357): `answer`, a `.ceilingHeight`, `.ceilingPeak` or
    /// `.measurement`, through `Room.applying`, then `normalized()`; the record keeps the new room and its issues, and
    /// drops any unconfirmed value the answer set. Problems found while reading (`/import`) stay, since no answer here
    /// fixes them; an unreadable ceiling (`/ceilingHeight` from the import) stays until a ceiling is given. Refused for
    /// a room already added.
    @discardableResult
    public func fix(_ index: Int, of id: String, with answer: RoomAnswer) throws(ImportLibraryError) -> FoundRoom {
        var record = try record(id)
        guard record.rooms.indices.contains(index) else { throw .unknownRoom(index) }
        var found = record.rooms[index]
        guard !found.isAdded else { throw .alreadyAdded(index) }
        let applied: Room
        // MagicPlan's own room is kept beside the fixed one (decision 1080).
        if found.asImported == nil { found.asImported = found.room }
        do throws(RoomAnswerError) {
            applied = try found.room.applying(answer)
        } catch {
            throw .answer(error)
        }
        let isCeiling = if case .ceilingHeight = answer { true } else { false }
        let kept = found.issues.filter { $0.path == "/import" || ($0.path == "/ceilingHeight" && !isCeiling) }
        let (room, issues) = applied.normalized()
        found.room = room
        found.issues = kept + issues.filter { !kept.contains($0) }
        found.unconfirmed.removeAll { Self.answer(answer, settles: $0) }
        record.rooms[index] = found
        try write(record)
        return found
    }

    /// The proposals and unconfirmed values of the house room `slug`, from the newest record that added it; empty when
    /// none did. The ceilings still to measure of the closets attached to it follow, whichever record's found rooms they
    /// came from (decision 1322).
    public func pending(forRoom slug: String) -> (proposals: MagicPlanProposals, unconfirmed: [UnconfirmedValue]) {
        let closets = closetCeilings(forRoom: slug)
        guard let found = adding(slug) else { return (.none, closets) }
        let pending = Self.pending(of: found.record.rooms[found.index])
        return (pending.proposals, pending.unconfirmed + closets)
    }

    /// Drops `value` from the record that added `slug`, after the answer that confirmed or corrected it was written; a
    /// closet's ceiling from the attachment that holds it.
    public func confirm(_ value: UnconfirmedValue, forRoom slug: String) throws(ImportLibraryError) {
        if case .closetCeiling(let closetID) = value {
            return try confirmClosetCeiling(closetID, forRoom: slug)
        }
        guard let found = adding(slug) else { return }
        var record = found.record
        let index = found.index
        guard Self.pending(of: record.rooms[index]).unconfirmed.contains(value) else { return }
        Self.drop(value, from: &record.rooms[index])
        try write(record)
    }

    /// The newest record that added the house room `slug`, read once so later questions find its proposals and
    /// unconfirmed values in that record; `nil` when none did. Its closets' ceilings are still looked for in every
    /// record.
    public func recordAdding(_ slug: String) -> String? {
        adding(slug)?.record.id
    }

    /// The proposals and unconfirmed values of the house room `slug` in the record `id`; empty when it did not add it.
    /// The ceilings of its closets come from any record, as in `pending(forRoom:)`.
    public func pending(forRoom slug: String, in id: String) -> (
        proposals: MagicPlanProposals, unconfirmed: [UnconfirmedValue]
    ) {
        let closets = closetCeilings(forRoom: slug)
        guard let record = try? record(id), let found = record.rooms.first(where: { $0.status.slug == slug })
        else { return (.none, closets) }
        let pending = Self.pending(of: found)
        return (pending.proposals, pending.unconfirmed + closets)
    }

    /// Drops `value` from the record `id`, which added `slug`; a closet's ceiling from the attachment that holds it.
    public func confirm(_ value: UnconfirmedValue, forRoom slug: String, in id: String) throws(ImportLibraryError) {
        if case .closetCeiling(let closetID) = value {
            return try confirmClosetCeiling(closetID, forRoom: slug)
        }
        var record = try record(id)
        guard let index = record.rooms.firstIndex(where: { $0.status.slug == slug }),
            Self.pending(of: record.rooms[index]).unconfirmed.contains(value)
        else { return }
        Self.drop(value, from: &record.rooms[index])
        try write(record)
    }

    /// A found room's proposals and values to measure by the house room's IDs: those an update stored, else the
    /// importer's own, which an added room shares (decision 1080).
    static func pending(of found: FoundRoom) -> (proposals: MagicPlanProposals, unconfirmed: [UnconfirmedValue]) {
        (found.houseProposals ?? found.proposals, found.houseUnconfirmed ?? found.unconfirmed)
    }

    /// Drops `value` from the list `pending(of:)` reads.
    static func drop(_ value: UnconfirmedValue, from found: inout FoundRoom) {
        if found.houseUnconfirmed != nil {
            found.houseUnconfirmed!.removeAll { $0 == value }
        } else {
            found.unconfirmed.removeAll { $0 == value }
        }
    }

    /// Whether `answer` confirms or corrects `value`. A `setCloset` settles its closet's ceiling when it gives another
    /// than the closet has in `room`, the room before the answer, so a new name alone settles nothing (decision 1322).
    public static func answer(_ answer: RoomAnswer, settles value: UnconfirmedValue, in room: Room? = nil) -> Bool {
        switch (answer, value) {
        case (.ceilingHeight, .ceiling): true
        case (.measurement(let id, let sill, _), .sill(let other)): id == other && sill != nil
        case (.measurement(let id, _, let height), .height(let other)): id == other && height != nil
        case (.setCloset(let closet), .closetCeiling(let other)):
            closet.id == other
                && room?.closet(other).map { abs($0.ceilingHeight - closet.ceilingHeight) > 1e-9 } == true
        case (.removeCloset(let id), .closetCeiling(let other)): id == other
        default: false
        }
    }

    // MARK: Files

    /// The newest record that added `slug`, and the room's index in it.
    func adding(_ slug: String) -> (record: ImportRecord, index: Int)? {
        for record in records().records {
            if let index = record.rooms.firstIndex(where: { $0.status.slug == slug }) {
                return (record, index)
            }
        }
        return nil
    }

    private func newID(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = formatter.string(from: date)
        var id = base
        var number = 1
        while FileManager.default.fileExists(atPath: url.appending(path: id).path) {
            number += 1
            id = "\(base)-\(number)"
        }
        return id
    }

    private static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && id.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "-") }
    }

    /// Writes `record` back, as every change here does.
    func save(_ record: ImportRecord) throws(ImportLibraryError) {
        try write(record)
    }

    /// Creates `imports/<id>/` where missing, never the house's own folder (decision 1936).
    private func createFolder(of id: String) throws(ImportLibraryError) {
        do throws(HouseError) {
            try house.createFolder([url.lastPathComponent, id])
        } catch {
            throw .house(error)
        }
    }

    private func write(_ record: ImportRecord) throws(ImportLibraryError) {
        var record = record
        record.schemaVersion = ImportRecord.schemaVersion(for: record.rooms)
        let file = url.appending(path: record.id).appending(path: Self.recordFile)
        try createFolder(of: record.id)
        do {
            let data = try ContractCoding.encoder.encode(record) + Data("\n".utf8)
            try data.write(to: file, options: [.atomic])
        } catch {
            throw .unwritable(error.localizedDescription)
        }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

public enum ImportLibraryError: Error, Sendable, Equatable, CustomStringConvertible {
    case read(RoomImportError)
    case unknownRecord(String)
    case unknownRoom(Int)
    case unreadable(String)
    case unwritable(String)
    case alreadyAdded(Int)
    /// The found room does not validate yet; the first of its problems.
    case roomDoesNotValidate(ValidationIssue)
    /// The room does not validate with a fixed object chosen for it, named by its line (decision 1374).
    case objectDoesNotValidate(String, ValidationIssue)
    case answer(RoomAnswerError)
    /// The room refuses the closet to attach, in words for a person (decision 1430).
    case closetRefused(String)
    case house(HouseError)
    /// The plan does not place a fixed object of this ID in the room (decision 1374).
    case unknownFeature(String)
    /// The found room does not adjoin the room it was to be attached to, or any (decision 1322).
    case notAdjoining(Int)
    /// A door of the plan's room that leads into the closet has no match in the house room (decision 1322).
    case closetDoorNotInHouseRoom(String, room: String)
    /// The closet to attach was read from another house room than the one named (decision 1323).
    case closetOfAnotherRoom(String)

    public var description: String {
        switch self {
        case .read(let error): error.description
        case .unknownRecord(let id): "There is no import \(id)."
        case .unknownRoom(let index): "The import has no room \(index + 1)."
        case .unreadable(let reason): "The import record could not be read: \(reason)"
        case .unwritable(let reason): "The import could not be saved: \(reason)"
        case .alreadyAdded: "That room is already in the house."
        case .roomDoesNotValidate(let issue): "Fix the room's problems first: \(issue.problem)"
        case .objectDoesNotValidate(let object, let issue):
            "This object keeps the room from being added: \(object). It \(issue.problem)."
        case .answer(let error): error.description
        case .closetRefused(let words): words
        case .house(let error): error.description
        case .unknownFeature: "A fixed object chosen for that room is not placed in it in the import's stored plan."
        case .notAdjoining: "That room does not adjoin a room through a door."
        case .closetDoorNotInHouseRoom(let door, let room):
            "\(door) is not in \(room) as it is in the house. Update the room from this plan first."
        case .closetOfAnotherRoom(let slug): "That closet was read from another room, \(slug)."
        }
    }
}
