import AtelierCore
import Foundation

/// Where an import's rooms came from.
public enum ImportSourceKind: String, Codable, Sendable {
    case magicPlan
    case visionPro
    case roomPlan
}

/// A room found in an import, kept in its record until a person adds it to the house or skips it (decision 360).
public struct FoundRoom: Codable, Sendable, Equatable {
    public enum Status: Codable, Sendable, Equatable {
        case pending
        /// Added to the house as the room `slug`.
        case added(slug: String)
        case skipped
        /// Updated the house room `slug`, which an earlier import added, in place (decision 1041).
        case updated(slug: String)

        /// The house room this found room became or updated; `nil` while pending or skipped.
        public var slug: String? {
            switch self {
            case .added(let slug), .updated(let slug): slug
            case .pending, .skipped: nil
            }
        }
    }

    public var name: String
    /// The floor's name for a MagicPlan room; `nil` for a capture.
    public var floor: String?
    /// MagicPlan's proposals (decision 355); empty for a capture.
    public var proposals: MagicPlanProposals
    /// Where the ceiling height came from, in words for the Add sheet: "from the room", "the floor's", "a default";
    /// `nil` for a capture, whose ceiling was measured.
    public var ceilingSource: String?
    /// Values MagicPlan never had (decision 356); dropped one by one as the owner confirms or corrects them.
    public var unconfirmed: [UnconfirmedValue]
    /// Why the room does not validate yet (decision 357), as `Room.normalized()` reports it; empty when it does.
    public var issues: [ValidationIssue]
    /// Validated when `issues` is empty, else normalized.
    public var room: Room
    public var log: ExtractionLog
    public var status: Status
    /// The room as the importer made it, kept when a fix (decision 357) changed `room`: what MagicPlan said, which a
    /// later update compares with (decision 1080). `nil` when `room` is still the importer's.
    public var asImported: Room? = nil
    /// For a found room that updated a house room: the values still to measure and MagicPlan's proposals by the house
    /// room's IDs, while `unconfirmed` and `proposals` stay by the importer's, beside `room` (decision 1080). Cleared
    /// when the found room is released.
    public var houseUnconfirmed: [UnconfirmedValue]? = nil
    public var houseProposals: MagicPlanProposals? = nil
    /// The rooms of the plan this one's doors open into, each as a closet of it (decision 1321); `nil` for none.
    public var adjoining: [ClosetProposal]? = nil
    /// The house rooms this found room is a closet of (decision 1322), whatever its `status`: it may be a room of its
    /// own too. `nil` for none.
    public var attachments: [ClosetAttachment]? = nil
    /// Whether MagicPlan says this room is a closet (`MagicPlanClosetTypes`); `nil` for a capture and in a record made
    /// before closets.
    public var isCloset: Bool? = nil

    /// What MagicPlan said about this room: the importer's room, before any fix.
    public var magicPlanRoom: Room { asImported ?? room }

    public init(
        name: String, floor: String?, proposals: MagicPlanProposals, ceilingSource: String?,
        unconfirmed: [UnconfirmedValue], issues: [ValidationIssue], room: Room, log: ExtractionLog, status: Status
    ) {
        self.name = name
        self.floor = floor
        self.proposals = proposals
        self.ceilingSource = ceilingSource
        self.unconfirmed = unconfirmed
        self.issues = issues
        self.room = room
        self.log = log
        self.status = status
    }

    /// Whether the room may be added: not added or used for an update yet, and valid.
    public var canAdd: Bool {
        !isAdded && issues.isEmpty
    }

    /// Whether the room is in the house: added as a room, or used to update one (decision 1041).
    public var isAdded: Bool {
        status.slug != nil
    }
}

/// Any supported file or folder to rooms found (decision 360).
public enum RoomImport {
    /// What a file held.
    public struct Result: Sendable {
        public var kind: ImportSourceKind
        public var rooms: [FoundRoom]
        /// The plan-wide log; empty for a capture, whose log is its room's.
        public var log: ExtractionLog
        /// The files read, by name, with the bytes read from them, which the import record keeps a copy of: the real
        /// file's bytes, never a link (decision 366).
        public var files: [(name: String, data: Data)]
    }

    /// Reads `url`: a MagicPlan `plan.xml`, or a folder holding one, or a capture JSON, told apart by its keys
    /// (`roomAnchors` and `planes` for a Vision Pro bundle; `walls`, `doors` and `windows` for a RoomPlan export). A
    /// Vision Pro meshes file, a whole bundle with its meshes that can be hundreds of megabytes, is refused ("choose
    /// the capture file, not its meshes file") by its name ending `-meshes.json`, checked before reading, and otherwise
    /// by a `meshes` key; anything else is `unrecognized`, with each decoder's error in full, or the keys it lacked. A capture is extracted as
    /// `atelier capture extract` does, and named after its file without the extension; a RoomPlan export's capture
    /// date is the file's modification date.
    public static func read(_ url: URL, at date: Date = Date()) throws(RoomImportError) -> Result {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw .missing("Nothing exists at \(url.path).")
        }
        if SourceFile.isFolder(url) || url.pathExtension.lowercased() == "xml" {
            return try magicPlan(url, at: date)
        }
        if url.lastPathComponent.lowercased().hasSuffix("-meshes.json") { throw .meshesFile }
        let data: Data
        do {
            data = try SourceFile.read(url).data
        } catch {
            throw .missing(error.description)
        }
        if data.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }) == UInt8(ascii: "<") {
            return try magicPlan(url, at: date)
        }
        let keys = Set((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?.keys.map { $0 } ?? [])
        if keys.contains("meshes") { throw .meshesFile }
        let name = url.deletingPathExtension().lastPathComponent
        var visionError = "it has no roomAnchors and planes keys"
        var roomPlanError = "it has none of the keys walls, doors and windows"
        if keys.contains("roomAnchors") || keys.contains("planes") {
            do {
                let bundle = try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: data)
                return try capture(
                    VisionCaptureExtractor().extract(bundle, name: name), kind: .visionPro, url: url, data: data)
            } catch let error as CaptureError {
                throw .extraction(error.description)
            } catch {
                visionError = String(describing: error)
            }
        }
        if !keys.isDisjoint(with: ["walls", "doors", "windows"]) {
            do {
                let export = try ContractCoding.decoder.decode(RoomPlanCapture.self, from: data)
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let modified = attributes?[.modificationDate] as? Date ?? date
                return try capture(
                    RoomPlanExtractor(capturedAt: modified).extract(export, name: name), kind: .roomPlan, url: url,
                    data: data)
            } catch let error as CaptureError {
                throw .extraction(error.description)
            } catch {
                roomPlanError = String(describing: error)
            }
        }
        throw .unrecognized(visionPro: visionError, roomPlan: roomPlanError)
    }

    private static func magicPlan(_ url: URL, at date: Date) throws(RoomImportError) -> Result {
        let plan: (url: URL, data: Data)
        let result: MagicPlanImport
        do {
            plan = try MagicPlanImporter.planFile(at: url)
            result = try MagicPlanImporter(capturedAt: date).importPlan(planXML: plan.data)
        } catch {
            throw .magicPlan(error)
        }
        let rooms = result.rooms.map { found -> FoundRoom in
            var room = FoundRoom(
                name: found.extracted.room.name, floor: found.floor, proposals: found.proposals,
                ceilingSource: found.ceilingSource, unconfirmed: found.unconfirmed, issues: found.issues,
                room: found.extracted.room, log: found.extracted.log, status: .pending)
            room.adjoining = found.adjoining.isEmpty ? nil : found.adjoining
            room.isCloset = found.isCloset
            return room
        }
        return Result(kind: .magicPlan, rooms: rooms, log: result.log, files: [("plan.xml", plan.data)])
    }

    private static func capture(_ extracted: ExtractedRoom, kind: ImportSourceKind, url: URL, data: Data) -> Result {
        let room = FoundRoom(
            name: extracted.room.name, floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: [],
            room: extracted.room, log: extracted.log, status: .pending)
        return Result(kind: kind, rooms: [room], log: ExtractionLog(), files: [(url.lastPathComponent, data)])
    }
}

public enum RoomImportError: Error, Sendable, Equatable, CustomStringConvertible {
    case missing(String)
    /// A Vision Pro meshes file, chosen in place of its capture file.
    case meshesFile
    /// Neither a MagicPlan plan nor a capture: both decoders' errors.
    case unrecognized(visionPro: String, roomPlan: String)
    case magicPlan(MagicPlanImportError)
    /// The capture decoded but no room could be extracted from it.
    case extraction(String)

    public var description: String {
        switch self {
        case .missing(let reason):
            reason
        case .meshesFile:
            "That is a Vision Pro meshes file: choose the capture file, not its meshes file."
        case .unrecognized(let vision, let roomPlan):
            "The file is not a MagicPlan plan.xml or a capture. As a Vision Pro capture: \(vision). As a RoomPlan "
                + "export: \(roomPlan)."
        case .magicPlan(let error):
            error.description
        case .extraction(let reason):
            reason
        }
    }
}
