import Foundation

/// A person's answer to one of `Room.annotationGaps`, or a change to an earlier answer (decision 351). Encoded
/// `{"type": "<case>", …fields}`.
///
/// The room's type is not among them: it keeps its own path (`setRoomType`, decisions 287 and 290). No answer moves a
/// wall: the only geometric answers add a door or passage where the room has none and correct an inferred opening's
/// offset and width, or an opening's sill and height. `door` may change a door, closet door or passage into another of
/// the three (decision 862), keeping its ID. `setFixedFeatures` and `removeFixedFeatures` add, change and take out what
/// is built into the room (decision 1725).
public enum RoomAnswer: Codable, Sendable, Equatable {
    /// `openingID` must name a door or passage.
    case mainEntry(openingID: String)
    /// Names a door, closet door or passage and makes it `kind`, one of the three, keeping its ID (decision 862). A door
    /// or closet door needs its `swing`: a hinged swing needs `hinge` and `direction`, a hinged pair `direction` alone. A
    /// passage has no swing, so `swing` is `nil` exactly when `kind` is `passage`.
    case door(openingID: String, kind: Opening.Kind, swing: DoorSwing?)
    /// A door or passage where the room has none: named `<kind>-<n>`, the next free number of its kind, from the floor.
    case addWayIn(kind: Opening.Kind, wallID: String, offset: Double, width: Double, height: Double)
    case confirmWall(wallID: String)
    /// Confirms an inferred opening, optionally at a corrected offset and width.
    case confirmOpening(openingID: String, offset: Double?, width: Double?)
    case confirmFixedFeature(featureID: String)
    /// Confirms or corrects an opening's sill and height, as measured (decision 356), or fixes an opening that rises
    /// above the ceiling (decision 357); `nil` keeps a value. Makes the opening `annotated`.
    case measurement(openingID: String, sillHeight: Double?, height: Double?)
    /// Corrects the room's ceiling height: sets `ceilingHeight` and every wall's `height`. Not a gap; any room's height
    /// may be corrected at any time (decision 361).
    case ceilingHeight(Double)
    /// Sets the room's highest point under a vault (decision 364), or clears it with `nil`. At least the ceiling, and
    /// at least the top of the highest opening.
    case ceilingPeak(Double?)
    /// Sets the room's floor and wall finishes (decision 763), or clears them with `nil`; an empty `RoomSurfaces` is
    /// stored as `nil`. Not a gap. No ⌘Z: a finish is undone by answering again.
    case surfaces(RoomSurfaces?)
    /// Sets what covers the room's windows and glazed doors (decision 883), or clears them with `nil`; an empty list is
    /// stored as `nil`. Not a gap. No ⌘Z: a covering is undone by answering again.
    case coverings([OpeningCovering]?)
    /// Says whether a door or closet door has glass a covering can go on (decision 881). Not a gap.
    case glazed(openingID: String, glazed: Bool)
    /// Gives openings the source's own IDs (decision 896): the one-time match of an older MagicPlan room's openings to
    /// the plan's, which the person confirms. Sets `sourceUID` on each named opening and nothing else. Not a gap.
    case sourceUIDs([OpeningSourceUID])
    /// Adds a closet behind one of the room's walls (decision 1312) under `Room.nextClosetID(reserving:)`, whatever `id`
    /// it carries.
    /// With `door`, a closet door is first added on a wall as `addWayIn` adds a door, named `closetDoor-<n>`, and the
    /// closet names it. Every named opening must exist and not be a window; a named `door` becomes a closet door, its ID
    /// and swing kept. The closet keeps the `origin` it carries (the importer's `detected` with its `sourceUID`, a
    /// closet drawn by hand `annotated`), where `setCloset` always makes it `annotated`. With `door`, `openingIDs` may
    /// be empty: the answer is recorded as given, so replaying it adds the door once. Not a gap. No ⌘Z: a closet is
    /// undone by answering again.
    case addCloset(Closet, door: NewClosetDoor?)
    /// Replaces the closet of this ID (decision 1312): its outline, ceiling, name or openings. The closet becomes
    /// `annotated` and keeps its stored `sourceUID` and built-ins, whatever this one holds; a named `door` becomes a
    /// closet door. An outline or ceiling its built-ins do not fit is refused (decision 1811). Not a gap.
    case setCloset(Closet)
    /// Removes a closet and what is built into it (decision 1312). Its doors stay closet doors. Not a gap.
    case removeCloset(closetID: String)
    /// Finishes every named fixed feature at once (decision 1364): `body` changes each `bodyFinish`, `counter` each
    /// `counterFinish`. Every ID must name a feature, `counter` may set a finish only when each named kind takes one, and
    /// the two may not both be `keep`; otherwise no feature changes. A feature's `origin` stays as it was. Not a gap.
    /// No ⌘Z: a finish is undone by answering again.
    case featureFinishes(featureIDs: [String], body: FinishChange, counter: FinishChange)
    /// Adds each feature whose ID neither the room nor a closet of it has, and gives each other one its new kind, place and size (decision
    /// 1725). A feature the room has takes `kind`, `footprint`, `height`, `elevation` and `blocksFloor`, and keeps its
    /// own `sourceUID` and finishes whatever this one holds, but for a counter's finish when the new kind takes none. A
    /// new one keeps the ID it carries, which the caller chooses (`FeatureNumbers`), and its finishes, and has no
    /// `sourceUID`. Each becomes `annotated`. An empty set, an ID named twice and a set that changes nothing are refused.
    /// Not a gap. No ⌘Z: a change is undone by answering again.
    ///
    /// The new ones go into the closet `closetID`, or into the room itself for `nil`; one that is there already stays
    /// where it is, and needs no `closetID` (decision 1811).
    case setFixedFeatures([FixedFeature], closetID: String? = nil)
    /// Takes the features out of the room or its closets (decisions 1725 and 1811); an ID neither has refuses the whole answer.
    /// `sourceUIDs` holds the source's own ID of each that has one, by the feature's ID, so an update from a newer plan
    /// knows what the person took out. Nothing in the room reads it. Not a gap.
    case removeFixedFeatures(featureIDs: [String], sourceUIDs: [String: String])
    /// Sets what is written about the room (decision 2152), stored as `RoomAbout.tidied(_:)` gives it, or clears it with
    /// `nil` or a blank text. Not a gap. No ⌘Z: it is undone by answering again.
    case about(String?)

    /// The door height `addWayIn` offers: 6′ 8″, a standard door, not a rule threshold (decision 351).
    public static let standardDoorHeight = 2.032
    /// The highest ceiling an answer may give, in meters: a bound against a mistyped unit, not a rule threshold.
    public static let highestCeiling = 10.0

    private enum CodingKeys: String, CodingKey {
        case type, openingID, kind, swing, wallID, offset, width, height, featureID, sillHeight, surfaces, coverings
        case glazed, sourceUIDs, closet, door, closetID, featureIDs, body, counter
        case features, about
    }

    enum Tag: String, Codable, CaseIterable {
        case mainEntry, door, addWayIn, confirmWall, confirmOpening, confirmFixedFeature, measurement, ceilingHeight
        case ceilingPeak, surfaces, coverings, glazed, sourceUIDs, addCloset, setCloset, removeCloset
        case featureFinishes, setFixedFeatures, removeFixedFeatures, about
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func string(_ key: CodingKeys) throws -> String { try container.decode(String.self, forKey: key) }
        func number(_ key: CodingKeys) throws -> Double { try container.decode(Double.self, forKey: key) }
        func optionalNumber(_ key: CodingKeys) throws -> Double? {
            try container.decodeIfPresent(Double.self, forKey: key)
        }
        switch try container.decode(Tag.self, forKey: .type) {
        case .mainEntry: self = .mainEntry(openingID: try string(.openingID))
        case .door:
            self = .door(
                openingID: try string(.openingID), kind: try container.decode(Opening.Kind.self, forKey: .kind),
                swing: try container.decodeIfPresent(DoorSwing.self, forKey: .swing))
        case .addWayIn:
            self = .addWayIn(
                kind: try container.decode(Opening.Kind.self, forKey: .kind), wallID: try string(.wallID),
                offset: try number(.offset), width: try number(.width), height: try number(.height))
        case .confirmWall: self = .confirmWall(wallID: try string(.wallID))
        case .confirmOpening:
            self = .confirmOpening(
                openingID: try string(.openingID), offset: try optionalNumber(.offset),
                width: try optionalNumber(.width))
        case .confirmFixedFeature: self = .confirmFixedFeature(featureID: try string(.featureID))
        case .measurement:
            self = .measurement(
                openingID: try string(.openingID), sillHeight: try optionalNumber(.sillHeight),
                height: try optionalNumber(.height))
        case .ceilingHeight: self = .ceilingHeight(try number(.height))
        case .ceilingPeak: self = .ceilingPeak(try optionalNumber(.height))
        case .about: self = .about(try container.decodeIfPresent(String.self, forKey: .about))
        case .surfaces: self = .surfaces(try container.decodeIfPresent(RoomSurfaces.self, forKey: .surfaces))
        case .coverings:
            self = .coverings(try container.decodeIfPresent([OpeningCovering].self, forKey: .coverings))
        case .glazed:
            self = .glazed(
                openingID: try string(.openingID), glazed: try container.decode(Bool.self, forKey: .glazed))
        case .sourceUIDs:
            self = .sourceUIDs(try container.decode([OpeningSourceUID].self, forKey: .sourceUIDs))
        case .addCloset:
            self = .addCloset(
                try container.decode(Closet.self, forKey: .closet),
                door: try container.decodeIfPresent(NewClosetDoor.self, forKey: .door))
        case .setCloset: self = .setCloset(try container.decode(Closet.self, forKey: .closet))
        case .removeCloset: self = .removeCloset(closetID: try string(.closetID))
        case .featureFinishes:
            self = .featureFinishes(
                featureIDs: try container.decode([String].self, forKey: .featureIDs),
                body: try container.decode(FinishChange.self, forKey: .body),
                counter: try container.decode(FinishChange.self, forKey: .counter))
        case .setFixedFeatures:
            self = .setFixedFeatures(
                try container.decode([FixedFeature].self, forKey: .features),
                closetID: try container.decodeIfPresent(String.self, forKey: .closetID))
        case .removeFixedFeatures:
            self = .removeFixedFeatures(
                featureIDs: try container.decode([String].self, forKey: .featureIDs),
                sourceUIDs: try container.decode([String: String].self, forKey: .sourceUIDs))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .mainEntry(let openingID):
            try container.encode(Tag.mainEntry, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
        case .door(let openingID, let kind, let swing):
            try container.encode(Tag.door, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
            try container.encode(kind, forKey: .kind)
            try container.encodeIfPresent(swing, forKey: .swing)
        case .addWayIn(let kind, let wallID, let offset, let width, let height):
            try container.encode(Tag.addWayIn, forKey: .type)
            try container.encode(kind, forKey: .kind)
            try container.encode(wallID, forKey: .wallID)
            try container.encode(offset, forKey: .offset)
            try container.encode(width, forKey: .width)
            try container.encode(height, forKey: .height)
        case .confirmWall(let wallID):
            try container.encode(Tag.confirmWall, forKey: .type)
            try container.encode(wallID, forKey: .wallID)
        case .confirmOpening(let openingID, let offset, let width):
            try container.encode(Tag.confirmOpening, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
            try container.encodeIfPresent(offset, forKey: .offset)
            try container.encodeIfPresent(width, forKey: .width)
        case .confirmFixedFeature(let featureID):
            try container.encode(Tag.confirmFixedFeature, forKey: .type)
            try container.encode(featureID, forKey: .featureID)
        case .measurement(let openingID, let sillHeight, let height):
            try container.encode(Tag.measurement, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
            try container.encodeIfPresent(sillHeight, forKey: .sillHeight)
            try container.encodeIfPresent(height, forKey: .height)
        case .ceilingHeight(let height):
            try container.encode(Tag.ceilingHeight, forKey: .type)
            try container.encode(height, forKey: .height)
        case .ceilingPeak(let height):
            try container.encode(Tag.ceilingPeak, forKey: .type)
            try container.encodeIfPresent(height, forKey: .height)
        case .about(let about):
            try container.encode(Tag.about, forKey: .type)
            try container.encodeIfPresent(about, forKey: .about)
        case .surfaces(let surfaces):
            try container.encode(Tag.surfaces, forKey: .type)
            try container.encodeIfPresent(surfaces, forKey: .surfaces)
        case .coverings(let coverings):
            try container.encode(Tag.coverings, forKey: .type)
            try container.encodeIfPresent(coverings, forKey: .coverings)
        case .glazed(let openingID, let glazed):
            try container.encode(Tag.glazed, forKey: .type)
            try container.encode(openingID, forKey: .openingID)
            try container.encode(glazed, forKey: .glazed)
        case .sourceUIDs(let uids):
            try container.encode(Tag.sourceUIDs, forKey: .type)
            try container.encode(uids, forKey: .sourceUIDs)
        case .addCloset(let closet, let door):
            try container.encode(Tag.addCloset, forKey: .type)
            try container.encode(closet, forKey: .closet)
            try container.encodeIfPresent(door, forKey: .door)
        case .setCloset(let closet):
            try container.encode(Tag.setCloset, forKey: .type)
            try container.encode(closet, forKey: .closet)
        case .removeCloset(let closetID):
            try container.encode(Tag.removeCloset, forKey: .type)
            try container.encode(closetID, forKey: .closetID)
        case .featureFinishes(let featureIDs, let body, let counter):
            try container.encode(Tag.featureFinishes, forKey: .type)
            try container.encode(featureIDs, forKey: .featureIDs)
            try container.encode(body, forKey: .body)
            try container.encode(counter, forKey: .counter)
        case .setFixedFeatures(let features, let closetID):
            try container.encode(Tag.setFixedFeatures, forKey: .type)
            try container.encode(features, forKey: .features)
            try container.encodeIfPresent(closetID, forKey: .closetID)
        case .removeFixedFeatures(let featureIDs, let sourceUIDs):
            try container.encode(Tag.removeFixedFeatures, forKey: .type)
            try container.encode(featureIDs, forKey: .featureIDs)
            try container.encode(sourceUIDs, forKey: .sourceUIDs)
        }
    }
}

/// Why an answer cannot be applied to a room.
public enum RoomAnswerError: Error, Sendable, Equatable, CustomStringConvertible {
    case unknownElement(String)
    /// A ceiling height that is not finite, below the top (`sillHeight + height`) of the highest opening (equal is
    /// allowed), or above `RoomAnswer.highestCeiling`.
    case ceilingOutOfRange(height: Double, lowestAllowed: Double, highestAllowed: Double)
    /// A highest point that is not finite, below the ceiling or the highest opening's top, or above 10 m.
    case peakOutOfRange(height: Double, lowestAllowed: Double, highestAllowed: Double)
    /// `door` names a window, or gives a kind other than `door`, `closetDoor` or `passage`; `addWayIn` gives a kind
    /// other than `door` or `passage`; `mainEntry` names a window, a closet door, a pass-through (a door or passage
    /// set above `RuleConstants.walkableSillMaximum`; decision 631) or a passage into a closet (decision 1313);
    /// `featureFinishes` sets a counter's finish on a kind that takes none (decision 1364).
    case wrongKind(id: String, kind: String)
    case hingedNeedsHingeAndDirection(openingID: String)
    /// `door` makes an opening a door or closet door without saying how it moves (decision 862).
    case doorNeedsSwing(openingID: String)
    /// `door` makes an opening a passage and gives it a swing, which a passage cannot have (decision 862).
    case passageHasNoSwing(openingID: String)
    /// `door` makes the room's main entry a closet door, which cannot be one (decision 862), or a closet answer names it
    /// (decisions 1312 and 1313): choose another main entry first.
    case closetDoorAsMainEntry(openingID: String)
    /// The answer would leave a covering on an opening that can no longer take one: a door said to have no glass, or
    /// made a passage, while the room's coverings name it (decision 883). Remove its covering first.
    case coveredOpening(openingID: String)
    /// A measured length that is not finite or not positive (a sill may be zero).
    case badLength(String)
    /// `sourceUIDs` names no opening, names one twice, or gives an empty ID (decision 896).
    case badSourceUID(String)
    /// `addCloset` gives a closet the source's ID of a closet the room already has (decision 1312).
    case closetAlreadyAttached(sourceUID: String, closetID: String)
    /// `featureFinishes`, `setFixedFeatures` or `removeFixedFeatures` names no feature (decisions 1364 and 1725).
    case emptyFeatureSet
    /// `setFixedFeatures` or `removeFixedFeatures` names a feature twice (decision 1725).
    case featureNamedTwice(String)
    /// `featureFinishes` keeps both finishes (decision 1364), or `setFixedFeatures` gives every feature the kind, place
    /// and size it has (decision 1725).
    case noChange
    /// The answered room does not validate (an added or corrected opening runs past its wall or overlaps another).
    case invalid([ValidationIssue])

    public var description: String {
        switch self {
        case .unknownElement(let id):
            "The room has no '\(id)'."
        case .ceilingOutOfRange(let height, let lowest, let highest):
            "A ceiling of \(Length.feetAndInches(height)) is out of range: it must be at least "
                + "\(Length.feetAndInches(lowest)), the top of the highest opening (lower that opening's height "
                + "first, or set the room's highest point), and at most \(Length.feetAndInches(highest))."
        case .peakOutOfRange(let height, let lowest, let highest):
            "A highest point of \(Length.feetAndInches(height)) is out of range: it must be at least "
                + "\(Length.feetAndInches(lowest)), the ceiling and the top of the highest opening, and at most "
                + "\(Length.feetAndInches(highest))."
        case .wrongKind(let id, let kind):
            "'\(id)' is a \(kind), which this answer does not fit."
        case .hingedNeedsHingeAndDirection(let openingID):
            "\(openingID) is hinged: say which end its hinge is at and whether it opens into or out of the room."
        case .doorNeedsSwing(let openingID):
            "Say how \(openingID) moves: hinged, sliding, pocket or bifold."
        case .passageHasNoSwing(let openingID):
            "\(openingID) is to be a passage, which has no door to swing."
        case .closetDoorAsMainEntry(let openingID):
            "\(openingID) is the room's main entry, and a closet door or a passage into a closet cannot be one: choose another main entry first."
        case .coveredOpening(let openingID):
            "\(openingID) has a covering, which needs glass to go on: remove the covering first."
        case .badSourceUID(let what):
            "The source IDs are not usable: \(what)."
        case .badLength(let what):
            "The \(what) must be a length greater than zero."
        case .closetAlreadyAttached(_, let closetID):
            "This closet is already attached to the room as \(closetID)."
        case .emptyFeatureSet:
            "Choose at least one fixed feature."
        case .featureNamedTwice(let id):
            "The answer names \(id) twice."
        case .noChange:
            "The answer changes nothing."
        case .invalid(let issues):
            "The answer leaves the room invalid: "
                + issues.map(\.description).joined(separator: "; ")
        }
    }
}

extension Room {
    /// This room with `answer` applied and validated. Changes only what the answer names: `door` sets the opening's
    /// `kind` and `swing` (clearing the swing of a passage) and keeps its ID; `confirm…` sets `origin` and, for an opening, a given offset and width; `measurement` sets a
    /// given sill and height; `addWayIn` appends an opening from the floor (`sillHeight` 0); each of those makes the
    /// element `annotated`. `mainEntry` sets the room's field; `ceilingHeight` sets the room's height and its walls'
    /// heights and nothing else. `featureFinishes` sets the named features' finishes and leaves their `origin`;
    /// `setFixedFeatures` and `removeFixedFeatures` change the features they name and no other.
    /// No vertex, wall end or other element changes.
    ///
    /// The closet an `addCloset` or `setCloset` adds or changes must be at least as high as its openings
    /// (`closetCeilingIssue(_:)`), which validation does not ask, so a room stored with a lower one still opens
    /// (decision 1430).
    ///
    /// An `addCloset` takes `nextClosetID(reserving:)`, so a room that has layouts passes the IDs their ignored findings
    /// name (decision 1432); every other answer ignores `reserved`.
    public func answering(
        _ answer: RoomAnswer, reservingClosetIDs reserved: Set<String> = []
    ) throws(RoomAnswerError) -> Room {
        let applied = try applying(answer, reservingClosetIDs: reserved)
        let answered: Room
        do {
            answered = try applied.validated()
        } catch {
            throw .invalid(error.issues)
        }
        let changedCloset: String? =
            switch answer {
            case .addCloset: answered.closets?.last?.id
            case .setCloset(let closet): closet.id
            default: nil
            }
        if let changedCloset, let issue = answered.closetCeilingIssue(changedCloset) { throw .invalid([issue]) }
        return answered
    }

    /// `answer` applied without validating, for a found room being fixed (decision 357); the answer's own checks
    /// (kinds, bounds) still apply. `reserved` is as `answering(_:reservingClosetIDs:)` takes it.
    public func applying(
        _ answer: RoomAnswer, reservingClosetIDs reserved: Set<String> = []
    ) throws(RoomAnswerError) -> Room {
        var room = self
        switch answer {
        case .mainEntry(let openingID):
            guard let opening = opening(openingID) else { throw .unknownElement(openingID) }
            guard opening.kind == .door || opening.kind == .passage else {
                throw .wrongKind(id: openingID, kind: opening.kind.rawValue)
            }
            // A door or passage set above the floor is a pass-through, no way in (decision 631).
            guard opening.isWayIn() else { throw .wrongKind(id: openingID, kind: "pass-through") }
            // A passage into a closet leads only into the closet, so it is no way in either (decision 1313).
            guard closet(behind: openingID) == nil else { throw .wrongKind(id: openingID, kind: "closet passage") }
            room.mainEntryID = openingID
        case .door(let openingID, let kind, let swing):
            let index = try openingIndex(openingID)
            // A door, closet door or passage may become another of the three; a window stays a window (decision 862).
            guard openings[index].kind != .window else { throw .wrongKind(id: openingID, kind: "window") }
            guard kind != .window else { throw .wrongKind(id: openingID, kind: kind.rawValue) }
            if kind == .passage {
                guard swing == nil else { throw .passageHasNoSwing(openingID: openingID) }
            } else {
                guard let swing else { throw .doorNeedsSwing(openingID: openingID) }
                // A hinged door needs its direction, and its hinge unless it is a pair (decision 860).
                if !swing.isComplete {
                    throw .hingedNeedsHingeAndDirection(openingID: openingID)
                }
            }
            // A closet door is no way in, so the room's chosen main entry cannot become one; a main entry left to the
            // default moves on to the next door by itself (decision 862).
            if kind == .closetDoor, mainEntryID == openingID {
                throw .closetDoorAsMainEntry(openingID: openingID)
            }
            // A passage has no glass, so a covered door cannot become one (decision 883).
            if kind == .passage {
                if coverings?.contains(where: { $0.openingID == openingID }) == true {
                    throw .coveredOpening(openingID: openingID)
                }
                room.openings[index].glazed = nil
            }
            room.openings[index].kind = kind
            room.openings[index].swing = swing
            room.openings[index].origin = .annotated
            // A pair of doors raises the room's version, and replacing the last one lowers it again (decision 860).
            room.schemaVersion = room.lowestSchemaVersion
        case .addWayIn(let kind, let wallID, let offset, let width, let height):
            guard kind == .door || kind == .passage else { throw .wrongKind(id: "wayIn", kind: kind.rawValue) }
            guard wall(wallID) != nil else { throw .unknownElement(wallID) }
            guard width.isFinite, width > 0 else { throw .badLength("width") }
            guard height.isFinite, height > 0 else { throw .badLength("height") }
            guard offset.isFinite, offset >= 0 else { throw .badLength("offset") }
            let ids = Set(openings.map(\.id))
            let number = (1...).first { !ids.contains("\(kind.rawValue)-\($0)") }!
            room.openings.append(
                Opening(
                    id: "\(kind.rawValue)-\(number)", kind: kind, wallID: wallID, offset: offset, width: width,
                    sillHeight: 0, height: height, origin: .annotated))
        case .confirmWall(let wallID):
            guard let index = walls.firstIndex(where: { $0.id == wallID }) else { throw .unknownElement(wallID) }
            room.walls[index].origin = .annotated
        case .confirmOpening(let openingID, let offset, let width):
            let index = try openingIndex(openingID)
            if let offset {
                guard offset.isFinite, offset >= 0 else { throw .badLength("offset") }
                room.openings[index].offset = offset
            }
            if let width {
                guard width.isFinite, width > 0 else { throw .badLength("width") }
                room.openings[index].width = width
            }
            room.openings[index].origin = .annotated
        case .confirmFixedFeature(let featureID):
            guard placedFeature(featureID) != nil else { throw .unknownElement(featureID) }
            room.changeFeature(featureID) { $0.origin = .annotated }
        case .measurement(let openingID, let sillHeight, let height):
            let index = try openingIndex(openingID)
            if let sillHeight {
                guard sillHeight.isFinite, sillHeight >= 0 else { throw .badLength("sill") }
                room.openings[index].sillHeight = sillHeight
            }
            if let height {
                guard height.isFinite, height > 0 else { throw .badLength("height") }
                room.openings[index].height = height
            }
            room.openings[index].origin = .annotated
        case .ceilingHeight(let height):
            let lowest = lowestCeiling
            let highest = min(ceilingPeakHeight ?? RoomAnswer.highestCeiling, RoomAnswer.highestCeiling)
            guard height.isFinite, height > 0, height >= lowest - 1e-9, height <= highest + 1e-9 else {
                throw .ceilingOutOfRange(height: height, lowestAllowed: lowest, highestAllowed: highest)
            }
            room.ceilingHeight = height
            for index in room.walls.indices {
                room.walls[index].height = height
            }
        case .ceilingPeak(let peak):
            if let peak {
                let lowest = max(ceilingHeight, highestOpeningTop)
                guard peak.isFinite, peak >= lowest - 1e-9, peak <= RoomAnswer.highestCeiling else {
                    throw .peakOutOfRange(
                        height: peak, lowestAllowed: lowest, highestAllowed: RoomAnswer.highestCeiling)
                }
            }
            room.ceilingPeakHeight = peak
            room.schemaVersion = room.lowestSchemaVersion
        case .about(let about):
            room.about = RoomAbout.tidied(about)
            room.schemaVersion = room.lowestSchemaVersion
        case .surfaces(let surfaces):
            room.surfaces = surfaces?.nonEmpty
            room.schemaVersion = room.lowestSchemaVersion
        case .coverings(let coverings):
            room.coverings = coverings?.nonEmpty
            room.schemaVersion = room.lowestSchemaVersion
        case .glazed(let openingID, let glazed):
            let index = try openingIndex(openingID)
            guard openings[index].isDoor else { throw .wrongKind(id: openingID, kind: openings[index].kind.rawValue) }
            if !glazed, coverings?.contains(where: { $0.openingID == openingID }) == true {
                throw .coveredOpening(openingID: openingID)
            }
            room.openings[index].glazed = glazed
            room.schemaVersion = room.lowestSchemaVersion
        case .sourceUIDs(let uids):
            var seen = Set<String>()
            for entry in uids {
                guard seen.insert(entry.openingID).inserted else { throw .badSourceUID("\(entry.openingID) twice") }
                guard !entry.sourceUID.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw .badSourceUID("\(entry.openingID) has an empty ID")
                }
                room.openings[try openingIndex(entry.openingID)].sourceUID = entry.sourceUID
            }
            room.schemaVersion = room.lowestSchemaVersion
        case .addCloset(var closet, let door):
            if let uid = closet.sourceUID, let existing = closets?.first(where: { $0.sourceUID == uid }) {
                throw .closetAlreadyAttached(sourceUID: uid, closetID: existing.id)
            }
            closet.id = nextClosetID(reserving: reserved)
            if let door {
                guard wall(door.wallID) != nil else { throw .unknownElement(door.wallID) }
                guard door.width.isFinite, door.width > 0 else { throw .badLength("width") }
                guard door.height.isFinite, door.height > 0 else { throw .badLength("height") }
                guard door.offset.isFinite, door.offset >= 0 else { throw .badLength("offset") }
                let ids = Set(openings.map(\.id))
                let kind = Opening.Kind.closetDoor
                let number = (1...).first { !ids.contains("\(kind.rawValue)-\($0)") }!
                let id = "\(kind.rawValue)-\(number)"
                room.openings.append(
                    Opening(
                        id: id, kind: kind, wallID: door.wallID, offset: door.offset, width: door.width,
                        sillHeight: 0, height: door.height, origin: .annotated))
                closet.openingIDs.append(id)
            }
            try room.convertToClosetDoors(closet.openingIDs)
            room.closets = (room.closets ?? []) + [closet]
            room.schemaVersion = room.lowestSchemaVersion
        case .setCloset(var closet):
            guard let index = closets?.firstIndex(where: { $0.id == closet.id }) else {
                throw .unknownElement(closet.id)
            }
            closet.origin = .annotated
            closet.sourceUID = closets?[index].sourceUID
            closet.fixedFeatures = closets?[index].fixedFeatures
            try room.convertToClosetDoors(closet.openingIDs)
            room.closets?[index] = closet
            room.schemaVersion = room.lowestSchemaVersion
        case .removeCloset(let closetID):
            guard let index = closets?.firstIndex(where: { $0.id == closetID }) else {
                throw .unknownElement(closetID)
            }
            room.closets?.remove(at: index)
            if room.closets?.isEmpty == true { room.closets = nil }
            room.schemaVersion = room.lowestSchemaVersion
        case .featureFinishes(let featureIDs, let body, let counter):
            guard !featureIDs.isEmpty else { throw .emptyFeatureSet }
            guard body != .keep || counter != .keep else { throw .noChange }
            var features: [FixedFeature] = []
            for id in featureIDs {
                guard let feature = placedFeature(id) else { throw .unknownElement(id) }
                features.append(feature)
            }
            for feature in features {
                if case .set = counter, !feature.kind.takesCounter {
                    throw .wrongKind(id: feature.id, kind: feature.kind.rawValue)
                }
                room.changeFeature(feature.id) {
                    $0.bodyFinish = body.applied(to: feature.bodyFinish)
                    $0.counterFinish = counter.applied(to: feature.counterFinish)
                }
            }
            room.schemaVersion = room.lowestSchemaVersion
        case .setFixedFeatures(let features, let closetID):
            try Self.checkNamed(features.map(\.id))
            if let closetID, closet(closetID) == nil { throw .unknownElement(closetID) }
            var changes = false
            for var feature in features {
                feature.origin = .annotated
                guard let stored = placedFeature(feature.id) else {
                    feature.sourceUID = nil
                    room.addFeature(feature, toCloset: closetID)
                    changes = true
                    continue
                }
                feature.sourceUID = stored.sourceUID
                feature.bodyFinish = stored.bodyFinish
                feature.counterFinish = feature.kind.takesCounter ? stored.counterFinish : nil
                room.changeFeature(feature.id) { $0 = feature }
                feature.origin = stored.origin
                if feature != stored { changes = true }
            }
            guard changes else { throw .noChange }
            room.schemaVersion = room.lowestSchemaVersion
        case .removeFixedFeatures(let featureIDs, _):
            try Self.checkNamed(featureIDs)
            for id in featureIDs where placedFeature(id) == nil { throw .unknownElement(id) }
            room.removeFeatures(featureIDs)
            room.schemaVersion = room.lowestSchemaVersion
        }
        return room
    }

    /// Refuses a set of features that is empty or names one twice (decision 1725).
    private static func checkNamed(_ featureIDs: [String]) throws(RoomAnswerError) {
        guard !featureIDs.isEmpty else { throw .emptyFeatureSet }
        var seen = Set<String>()
        for id in featureIDs where !seen.insert(id).inserted { throw .featureNamedTwice(id) }
    }

    /// Makes each named `door` a closet door, keeping its ID and swing, for a closet answer (decision 1312). Every name
    /// must be an opening of the room and not a window; a closet door or passage is left as it is, and the room's chosen
    /// main entry cannot become a closet door or a passage into a closet (decision 1313).
    private mutating func convertToClosetDoors(_ openingIDs: [String]) throws(RoomAnswerError) {
        for openingID in openingIDs {
            let index = try openingIndex(openingID)
            switch openings[index].kind {
            case .window:
                throw .wrongKind(id: openingID, kind: "window")
            case .door:
                if mainEntryID == openingID { throw .closetDoorAsMainEntry(openingID: openingID) }
                openings[index].kind = .closetDoor
                openings[index].origin = .annotated
            case .passage:
                // A passage into a closet is no way in, so the main entry cannot be one (decision 1313).
                if mainEntryID == openingID { throw .closetDoorAsMainEntry(openingID: openingID) }
            case .closetDoor:
                break
            }
        }
    }

    /// The lowest ceiling an answer may give: the top of the highest opening, or zero in a room without one. With a
    /// highest point set, windows answer to the peak, but doors and passages still bound the ceiling: the vault lets
    /// windows rise, not doors (decision 369).
    public var lowestCeiling: Double {
        ceilingPeakHeight != nil ? highestWayTop : highestOpeningTop
    }

    /// The top of the highest door, closet door or passage, or zero in a room without one.
    public var highestWayTop: Double {
        openings.filter { $0.kind != .window }.map { $0.sillHeight + $0.height }.max() ?? 0
    }

    /// The top of the highest opening, or zero in a room without one.
    public var highestOpeningTop: Double {
        openings.map { $0.sillHeight + $0.height }.max() ?? 0
    }

    private func openingIndex(_ id: String) throws(RoomAnswerError) -> Int {
        guard let index = openings.firstIndex(where: { $0.id == id }) else { throw .unknownElement(id) }
        return index
    }
}

/// A closet door `addCloset` adds where nobody has recorded one (decision 1312): on a wall, from the floor, at an offset
/// along the wall, with a width and a height, as `addWayIn` adds a door.
public struct NewClosetDoor: Codable, Sendable, Equatable {
    public var wallID: String
    public var offset: Double
    public var width: Double
    public var height: Double

    public init(wallID: String, offset: Double, width: Double, height: Double) {
        self.wallID = wallID
        self.offset = offset
        self.width = width
        self.height = height
    }
}

/// What `RoomAnswer.featureFinishes` does to one finish of each feature it names (decision 1364): leaves it, sets it or
/// removes it. Encoded `{"type": "<case>"}`, a `set` with its `finish`.
public enum FinishChange: Codable, Sendable, Equatable {
    case keep
    case set(SurfaceFinish)
    case clear

    private enum CodingKeys: String, CodingKey { case type, finish }

    enum Tag: String, Codable, CaseIterable { case keep, set, clear }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .keep: self = .keep
        case .set: self = .set(try container.decode(SurfaceFinish.self, forKey: .finish))
        case .clear: self = .clear
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .keep: try container.encode(Tag.keep, forKey: .type)
        case .set(let finish):
            try container.encode(Tag.set, forKey: .type)
            try container.encode(finish, forKey: .finish)
        case .clear: try container.encode(Tag.clear, forKey: .type)
        }
    }

    /// The finish a feature that has `finish` is left with.
    func applied(to finish: SurfaceFinish?) -> SurfaceFinish? {
        switch self {
        case .keep: finish
        case .set(let new): new
        case .clear: nil
        }
    }
}

/// An opening and the source's own ID for it (decision 896), for `RoomAnswer.sourceUIDs`.
public struct OpeningSourceUID: Codable, Sendable, Equatable {
    public var openingID: String
    public var sourceUID: String

    public init(openingID: String, sourceUID: String) {
        self.openingID = openingID
        self.sourceUID = sourceUID
    }
}
