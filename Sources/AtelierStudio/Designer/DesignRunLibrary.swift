import AtelierCore
import Foundation

/// A repair's result in words and numbers, every one Core's: what moved and snapped, the soft score before and after,
/// or why repair rejected the layout.
public struct RepairSummaryText: Codable, Sendable, Equatable {
    public var itemsMoved: Int
    public var itemsSnapped: Int
    public var softScoreBefore: Double
    public var softScoreAfter: Double?
    /// The rejection's message; `nil` when repair cleared the layout.
    public var rejection: String?

    public init(
        itemsMoved: Int, itemsSnapped: Int, softScoreBefore: Double, softScoreAfter: Double?, rejection: String?
    ) {
        self.itemsMoved = itemsMoved
        self.itemsSnapped = itemsSnapped
        self.softScoreBefore = softScoreBefore
        self.softScoreAfter = softScoreAfter
        self.rejection = rejection
    }

    /// The summary of `result`.
    public init(_ result: RepairResult) {
        self.init(
            itemsMoved: result.itemsMoved, itemsSnapped: result.itemsSnapped, softScoreBefore: result.softScoreBefore,
            softScoreAfter: result.softScoreAfter, rejection: result.rejection?.message)
    }
}

/// One designer or critique run as the studio records it in `<house>/designer/<id>.json` (decision 372): the brief, the
/// model and the path, and per attempt the call's record, the layout as made, the repair and the variant saved. The
/// studio's own file, with no schema in `schemas/`, like the import record; written whole by an atomic replace after
/// each attempt ends, so a crash loses at most the attempts in flight.
///
/// Version 2 holds a later kind (`FurnitureKind.laterKinds`, decisions 836 and 837) in its brief or a layout made;
/// `DesignRunLibrary.save` writes a record at the lowest version that holds it, so a record without one stays version 1
/// and an older build refuses one with it as newer.
public struct DesignRunRecord: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    /// The lowest version that holds this record: 2 when its brief or a layout made holds a later kind, else 1.
    public var lowestSchemaVersion: Int {
        let later =
            brief.holdsLaterKind
            || attempts.contains { $0.made?.items.contains { $0.kind.isLaterKind } == true }
        return later ? 2 : 1
    }

    public enum Kind: String, Codable, Sendable {
        case design
        case critique
    }

    /// One style's call and what became of it.
    public struct Attempt: Codable, Sendable, Equatable {
        public enum Ending: String, Codable, Sendable {
            /// Saved valid, as made or repaired.
            case saved
            /// Saved with a hard failure repair could not clear, or that a stop left unrepaired.
            case savedInvalid
            /// The call failed, or its result could not be saved.
            case failed
            /// No call was made: the launch's count, the ledger, or the model's usage limit.
            case refused
            /// The run was stopped before the call returned.
            case canceled
        }

        /// The attempt's index in the request's `profileIDs`, which can repeat a style; cards and events key on it.
        public var attempt: Int
        public var profileID: String?
        public var ending: Ending
        public var failure: DesignFailure?
        public var refusal: String?
        public var call: DesignCallRecord?
        /// The layout as made, before repair.
        public var made: Layout?
        public var repair: RepairSummaryText?
        /// Saved as made because the run was stopped before its repair (decision 373).
        public var unrepairedAfterStop: Bool
        /// The variant it was saved as.
        public var variant: String?

        public init(
            attempt: Int, profileID: String?, ending: Ending, failure: DesignFailure? = nil, refusal: String? = nil,
            call: DesignCallRecord? = nil, made: Layout? = nil, repair: RepairSummaryText? = nil,
            unrepairedAfterStop: Bool = false, variant: String? = nil
        ) {
            self.attempt = attempt
            self.profileID = profileID
            self.ending = ending
            self.failure = failure
            self.refusal = refusal
            self.call = call
            self.made = made
            self.repair = repair
            self.unrepairedAfterStop = unrepairedAfterStop
            self.variant = variant
        }
    }

    public var schemaVersion: Int
    /// `<yyyyMMdd-HHmmss>-<kind>` in UTC, unique in the folder.
    public var id: String
    public var kind: Kind
    /// The room's slug.
    public var room: String
    public var brief: DesignBrief
    public var model: String
    /// The path of a design run; `nil` for a critique.
    public var path: DesignPath?
    /// The styles asked for, in order; `nil` is no style.
    public var profileIDs: [String?]
    public var startedAt: Date
    public var endedAt: Date?
    public var attempts: [Attempt]
    /// A critique's candidates, by variant; `nil` for a design run.
    public var candidates: [String]?
    /// A critique's rounds, choice and calls (decision 375); `nil` for a design run.
    public var critique: CritiqueSummary?
    /// The variant a critique's choice was saved as.
    public var savedVariant: String?

    public init(
        schemaVersion: Int? = nil, id: String, kind: Kind, room: String,
        brief: DesignBrief, model: String, path: DesignPath?, profileIDs: [String?], startedAt: Date,
        endedAt: Date? = nil, attempts: [Attempt] = [], candidates: [String]? = nil,
        critique: CritiqueSummary? = nil, savedVariant: String? = nil
    ) {
        self.schemaVersion = schemaVersion ?? 1
        self.id = id
        self.kind = kind
        self.room = room
        self.brief = brief
        self.model = model
        self.path = path
        self.profileIDs = profileIDs
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.attempts = attempts
        self.candidates = candidates
        self.critique = critique
        self.savedVariant = savedVariant
        if schemaVersion == nil { self.schemaVersion = lowestSchemaVersion }
    }
}

/// The house's record of designer and critique runs, one file each under `<house>/designer/` (decision 372).
public struct DesignRunLibrary: Sendable {
    public let house: House
    /// The `designer/` folder.
    public let url: URL

    public init(house: House) {
        self.house = house
        url = house.url.appending(path: "designer")
    }

    /// A new record's ID: `<yyyyMMdd-HHmmss>-<kind>` in UTC, then `-2`, `-3`, … past the files already there.
    public func newID(kind: DesignRunRecord.Kind, at date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        let base =
            String(format: "%04d", parts.year ?? 0) + two(parts.month) + two(parts.day) + "-" + two(parts.hour)
            + two(parts.minute) + two(parts.second) + "-" + kind.rawValue
        var number = 1
        while true {
            let id = number == 1 ? base : "\(base)-\(number)"
            if !FileManager.default.fileExists(atPath: file(id).path) { return id }
            number += 1
        }
    }

    /// Writes the record whole, by an atomic replace, into `<house>/designer/<id>.json`.
    public func save(_ record: DesignRunRecord) throws(DesignRunLibraryError) {
        guard Self.isSafeID(record.id) else { throw .unwritable("'\(record.id)' is not a record's ID") }
        do throws(HouseError) {
            try house.createFolder([url.lastPathComponent])
        } catch {
            throw .unwritable(error.description)
        }
        do {
            var record = record
            if (1...DesignRunRecord.currentSchemaVersion).contains(record.schemaVersion) {
                record.schemaVersion = record.lowestSchemaVersion
            }
            let data = try ContractCoding.encoder.encode(record) + Data("\n".utf8)
            try data.write(to: file(record.id), options: [.atomic])
        } catch {
            throw .unwritable(error.localizedDescription)
        }
    }

    /// The record `id`. Refuses one written by a newer build, and one whose `schemaVersion` is below 1.
    public func record(_ id: String) throws(DesignRunLibraryError) -> DesignRunRecord {
        guard Self.isSafeID(id) else { throw .unknownRecord(id) }
        let file = file(id)
        guard PieceCatalog.FileKind.of(file) == .regular else { throw .unknownRecord(id) }
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch {
            throw .unreadable(id, error.localizedDescription)
        }
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion {
            if version > DesignRunRecord.currentSchemaVersion {
                throw .unreadable(
                    id,
                    ProjectStoreError.newerSchemaVersion(
                        file: "\(id).json", found: version, supported: DesignRunRecord.currentSchemaVersion
                    ).description)
            }
            if version < 1 { throw .unreadable(id, "schemaVersion is \(version); it must be at least 1") }
        }
        do {
            return try ContractCoding.decoder.decode(DesignRunRecord.self, from: data)
        } catch {
            throw .unreadable(id, String(describing: error))
        }
    }

    /// The records of the room `slug`, newest first, and a line for each file that could not be read.
    public func records(forRoom slug: String) -> (records: [DesignRunRecord], problems: [String]) {
        guard PieceCatalog.FileKind.of(url) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        else { return ([], []) }
        var records: [DesignRunRecord] = []
        var problems: [String] = []
        for name in names.sorted() where name.hasSuffix(".json") && !name.hasPrefix(".") {
            do throws(DesignRunLibraryError) {
                let record = try record(String(name.dropLast(5)))
                if record.room == slug { records.append(record) }
            } catch {
                problems.append(error.description)
            }
        }
        records.sort { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
        return (records, problems)
    }

    /// The brief of the room's newest record, for the Critique sheet.
    public func latestBrief(forRoom slug: String) -> DesignBrief? {
        records(forRoom: slug).records.first?.brief
    }

    private func file(_ id: String) -> URL {
        url.appending(path: "\(id).json")
    }

    private static func isSafeID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 60
            && id.allSatisfy { $0.isASCII && ($0.isNumber || $0.isLowercase || $0 == "-") }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

public enum DesignRunLibraryError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownRecord(String)
    case unreadable(String, String)
    case unwritable(String)

    public var description: String {
        switch self {
        case .unknownRecord(let id): "There is no designer run \(id)."
        case .unreadable(let id, let reason): "The designer run \(id) could not be read: \(reason)"
        case .unwritable(let reason): "The designer run could not be recorded: \(reason)"
        }
    }
}
