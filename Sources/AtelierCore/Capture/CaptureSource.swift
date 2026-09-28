import Foundation

/// Turns one device's raw capture into a `Room`.
///
/// Extraction is pure geometry. It never invents geometry silently: every wall it closes, every opening it snaps and
/// every plane it discards is recorded in the `ExtractionLog` returned beside the room.
public protocol CaptureSource: Sendable {
    associatedtype Raw: Codable & Sendable

    /// The provenance source of every room this extractor produces.
    static var sourceKind: CaptureProvenance.Source { get }

    /// Extracts a validated room named `name` from `raw`.
    func extract(_ raw: Raw, name: String) throws(CaptureError) -> ExtractedRoom
}

/// A room extracted from a capture, with the record of everything the extractor inferred, snapped or discarded.
public struct ExtractedRoom: Sendable {
    public var room: Room
    public var log: ExtractionLog

    public init(room: Room, log: ExtractionLog) {
        self.room = room
        self.log = log
    }
}

/// What an extractor did beyond reading measurements straight from the capture.
public struct ExtractionLog: Codable, Sendable, Equatable {
    public enum Level: String, Codable, Sendable, CaseIterable {
        case info
        case warning
    }

    public struct Entry: Codable, Sendable, Equatable, CustomStringConvertible {
        public var level: Level
        /// What the entry is about: a wall, an opening, a plane ID, `ceiling`, `floor`, `outline`.
        public var subject: String
        public var message: String
        /// The size of what was inferred or corrected, in meters or degrees, when there is one.
        public var value: Double?

        public init(level: Level, subject: String, message: String, value: Double? = nil) {
            self.level = level
            self.subject = subject
            self.message = message
            self.value = value
        }

        public static func info(_ subject: String, _ message: String, value: Double? = nil) -> Entry {
            Entry(level: .info, subject: subject, message: message, value: value)
        }

        public static func warning(_ subject: String, _ message: String, value: Double? = nil) -> Entry {
            Entry(level: .warning, subject: subject, message: message, value: value)
        }

        public var description: String {
            "[\(level.rawValue)] \(subject): \(message)"
        }
    }

    /// What wall squaring did: whether it ran, how many walls it turned and the largest turn.
    public struct Squaring: Codable, Sendable, Equatable {
        /// Walls within this many degrees of the room's grid were turned onto it; zero when squaring was off.
        public var toleranceDegrees: Double
        public var turnedWalls: Int
        public var largestTurnDegrees: Double
        /// Whether squaring found a direction enough of the walls agree on to square them to; `false` means every wall
        /// kept its measured angle for want of one. `nil` when squaring was off, or in a log that predates it.
        public var foundDominantDirection: Bool?

        public init(
            toleranceDegrees: Double,
            turnedWalls: Int,
            largestTurnDegrees: Double,
            foundDominantDirection: Bool? = nil
        ) {
            self.toleranceDegrees = toleranceDegrees
            self.turnedWalls = turnedWalls
            self.largestTurnDegrees = largestTurnDegrees
            self.foundDominantDirection = foundDominantDirection
        }

        public var isEnabled: Bool { toleranceDegrees > 0 }
    }

    public var entries: [Entry]
    /// False when the room had to be completed with geometry the capture did not contain, such as a missing wall.
    public var isComplete: Bool
    /// `nil` only in a log that predates it.
    public var squaring: Squaring?
    /// Gaps between wall planes on one line, wide enough to be an open archway, that were closed as wall. Each has a
    /// warning entry too. `nil` in a log that predates it.
    public var possiblePassages: [PassageSpan]?
    /// What set the floor height, such as `the largest floor plane, <id>`. `nil` in a log that predates it.
    public var floorSource: String?

    public init(
        entries: [Entry] = [],
        isComplete: Bool = true,
        squaring: Squaring? = nil,
        possiblePassages: [PassageSpan]? = nil,
        floorSource: String? = nil
    ) {
        self.entries = entries
        self.isComplete = isComplete
        self.squaring = squaring
        self.possiblePassages = possiblePassages
        self.floorSource = floorSource
    }

    public var warnings: [Entry] {
        entries.filter { $0.level == .warning }
    }
}

/// Why a capture could not be turned into a room.
public enum CaptureError: Error, Sendable, Equatable, CustomStringConvertible {
    /// No closed outline could be formed; `found` lists what the capture did contain.
    case noClosedOutline(found: String)
    /// The extracted room failed validation.
    case invalidRoom(ValidationError)
    /// The wall loop broke an invariant the extractor relies on, such as running counterclockwise from above.
    case inconsistentOutline(String)

    public var description: String {
        switch self {
        case .noClosedOutline(let found):
            "No closed room outline could be formed from the capture. Found: \(found)"
        case .invalidRoom(let error):
            "The extracted room is invalid, \(error)"
        case .inconsistentOutline(let reason):
            "The extracted outline is inconsistent: \(reason)"
        }
    }
}
