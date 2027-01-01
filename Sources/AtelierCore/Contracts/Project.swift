import Foundation

/// `project.json` in a `<Name>.atelier/` project package: the project's name and its design variants.
///
/// Written at version 1 until a layout is renamed, and at version 2 while one has a `title` (decision 1865).
public struct ProjectManifest: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var createdAt: Date
    public var modifiedAt: Date
    /// The `name` of the variant being worked on.
    public var activeVariant: String
    public var variants: [VariantInfo]
    /// The variants moved to the Trash, each as it was listed, so one put back comes back under its name and title
    /// (decision 2093); `nil` with none. It raises no version: an older build drops it and loses only those names.
    public var removed: [VariantInfo]?

    public init(
        schemaVersion: Int? = nil,
        id: String,
        name: String,
        createdAt: Date,
        modifiedAt: Date,
        activeVariant: String,
        variants: [VariantInfo],
        removed: [VariantInfo]? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.activeVariant = activeVariant
        self.variants = variants
        self.removed = removed
        self.schemaVersion = schemaVersion ?? 1
        if schemaVersion == nil { self.schemaVersion = lowestSchemaVersion }
    }

    /// The lowest version that holds this manifest, which it is written at (decision 1865).
    public var lowestSchemaVersion: Int { variants.contains { $0.title != nil } ? 2 : 1 }

    /// What a person calls the variant `name`: its title, else the name itself.
    public func displayName(of name: String) -> String {
        variants.first { $0.name == name }?.displayName ?? name
    }

    /// The titles of the renamed variants, by name.
    public var titles: [String: String] {
        Dictionary(
            variants.compactMap { info in info.title.map { (info.name, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}

/// One design variant of a project.
public struct VariantInfo: Codable, Sendable, Equatable {
    /// What everything about the variant is kept under, its history, stars, budgets and pins among them: it never
    /// changes once the variant is made.
    public var name: String
    /// The name a person gave it since, shown in place of `name`; `nil` until it is renamed (decision 1865).
    public var title: String?
    /// The layout file's path inside the project package, such as `designs/cozy.json`.
    public var file: String
    public var createdAt: Date
    public var note: String?

    /// What a person calls it.
    public var displayName: String { title ?? name }

    public init(name: String, title: String? = nil, file: String, createdAt: Date, note: String? = nil) {
        self.name = name
        self.title = title
        self.file = file
        self.createdAt = createdAt
        self.note = note
    }
}

/// One recorded change, as a line of a project's `history.jsonl`: an edit of a variant's layout, a change of the
/// room's type made while editing a variant (decision 290), or a person's answer to one of the room's annotation gaps
/// (decision 352).
///
/// A line holds exactly one of `operation` for a layout edit, `roomType` for a change of the room's type and
/// `roomAnswer` for an answer. A line is written at the lowest version that holds it: a layout edit's line keeps
/// `schemaVersion` 1, as before room-type lines existed, so an older build still reads it; a room-type line is version
/// 2, a `setPiece` line version 3 (decision 306), an answer's line version 4, and a finishes line (a `surfaces` answer
/// or a `setSurfaces` edit) version 5 (decision 763), a finishes line holding a wall's image version 6 (decision 820),
/// a line of a later kind version 7 (decisions 836 and 837), a door's answer that says its `leaves` (a pair of doors)
/// version 8 (decision 860), a door's answer that makes the opening a passage, with no swing, version 9 (decision 862)
/// and a coverings line (a `coverings` or `glazed` answer or a `setCoverings` edit) version 10 (decision 883), a
/// coverings line holding a drapery over a covering version 11 (decision 902), a room update's line version 12
/// (decision 1047), a finishes line holding a floor image or a tiled image version 13 (decision 1184), a
/// `setZonePurpose` line or a line carrying the owner's `request` version 14 (decisions 1201 and 1202), a closet's
/// answer (`addCloset`, `setCloset` or `removeCloset`) version 16 (decision 1312; 15 is held by another branch), an
/// `ignoreFinding` or `restoreFinding` line version 17 (decision 1404), a `featureFinishes` answer version 18 (decision
/// 1364), a `setSurfaces` line holding a designer's finish version 19 (decision 1263) and a `setFixedFeatures` or
/// `removeFixedFeatures` answer version 20 (decision 1725) and an answer that builds something into a closet version 21
/// (decision 1811), a `stand` line version 22 (decision 1830) and a `setSeatHeight` line, or a `place` of an item that
/// has a seat height, version 23 (decision 1872) and a coverings line holding a texture or a
/// construction version 24 (decision 2130) and one holding a later covering type version 25 (decisions 2135 and 2138), so an older build refuses any of them as written by a newer
/// version rather than as malformed. A line that is two of these takes the higher version.
///
/// `reversal` is the exception: it raises no version, so an older build, which does not know the field, shows an undo as
/// the edits it made and not as a line it cannot read (decision 1773).
public struct HistoryEntry: Codable, Sendable, Equatable {
    /// The newest line this build reads.
    public static let currentSchemaVersion = aboutSchemaVersion
    /// The version a layout edit's line is written at, other than a `setPiece`'s or a `setSurfaces`'s.
    public static let editSchemaVersion = 1
    /// The version a `setPiece` line is written at.
    public static let pieceSchemaVersion = 3
    /// The version a room-type line is written at.
    public static let roomTypeSchemaVersion = 2
    /// The version an answer's line is written at, other than a `surfaces` answer's.
    public static let roomAnswerSchemaVersion = 4
    /// The version a finishes line is written at: a `surfaces` answer or a `setSurfaces` edit (decision 763).
    public static let roomSurfacesSchemaVersion = 5
    /// The version a coverings line is written at: a `coverings` or `glazed` answer or a `setCoverings` edit (decision
    /// 883).
    public static let coveringsSchemaVersion = 10
    /// The version a coverings line holding a drapery over a covering is written at (decision 902).
    public static let layeredCoveringsSchemaVersion = 11
    /// The version a finishes line holding an image is written at (decision 820).
    public static let surfaceImageSchemaVersion = 6
    /// The version a `place`, `add` or `setPiece` line of a later kind is written at (`FurnitureKind.laterKinds`,
    /// decisions 836 and 837).
    public static let laterKindSchemaVersion = 7
    /// The version a door's answer that says its `leaves` is written at (decision 860).
    public static let doorLeavesSchemaVersion = 8
    /// The version a door's answer that makes the opening a passage, with no swing, is written at (decision 862).
    public static let passageAnswerSchemaVersion = 9
    /// The version a room update's line is written at (decision 1047).
    public static let roomUpdateSchemaVersion = 12
    /// The version a finishes line holding a floor image or a tiled image is written at (decision 1184).
    public static let tiledSurfacesSchemaVersion = 13
    /// The version a `setZonePurpose` line, and any line carrying a `request`, is written at (decisions 1201 and 1202).
    public static let conversationSchemaVersion = 14
    /// The version a closet's answer is written at: `addCloset`, `setCloset` or `removeCloset` (decision 1312).
    public static let closetSchemaVersion = 16
    /// The version an `ignoreFinding` or `restoreFinding` line is written at (decision 1404).
    public static let ignoredFindingsSchemaVersion = 17
    /// The version a `featureFinishes` answer is written at (decision 1364).
    public static let featureFinishesSchemaVersion = 18
    /// The version a `setSurfaces` line holding a designer's finish is written at (decision 1263).
    public static let designerFinishSchemaVersion = 19
    /// The version a `setFixedFeatures` or `removeFixedFeatures` answer is written at (decision 1725).
    public static let fixedFeatureEditsSchemaVersion = 20
    /// The version of an answer that builds something into a closet: a `setFixedFeatures` that names one, or an
    /// `addCloset` whose closet has built-ins (decision 1811).
    public static let closetFeaturesSchemaVersion = 21
    /// The version a `stand` line is written at (decision 1830).
    public static let stackingSchemaVersion = 22
    /// The version a `setSeatHeight` line, and a `place` of an item that has a seat height, is written at (decision
    /// 1872).
    public static let seatHeightSchemaVersion = 23
    /// The version a coverings line holding a texture or a construction is written at (decision 2130).
    public static let coveringMakeSchemaVersion = 24
    /// The version a coverings line holding a zebra shade or another later type is written at (decisions 2135 and 2138).
    public static let zebraSchemaVersion = 25
    /// The version of a line that changes what is written about the room (decision 2152).
    public static let aboutSchemaVersion = 26

    public enum Actor: String, Codable, Sendable, CaseIterable {
        case user
        case designer
        case solver
    }

    /// What a step did when it was not an edit of its own (decision 1773).
    public enum Reversal: String, Codable, Sendable, CaseIterable {
        case undo
        case redo
        /// The layout put back as it stood after an earlier step (decision 1772).
        case restore
    }

    /// What a line records.
    public enum Change: Sendable, Equatable {
        /// An edit of the variant's layout.
        case edit(EditOperation)
        /// The room's type changed, as a person did, undid or redid it while editing the variant.
        case roomType(RoomTypeChange)
        /// A person answered one of the room's annotation gaps, or corrected its ceiling, while the variant was active.
        case roomAnswer(RoomAnswer)
        /// The room was updated from a newer MagicPlan plan (decision 1047).
        case roomUpdate(RoomUpdateRecord)
    }

    /// Carried on every line, since each line of `history.jsonl` stands alone.
    public var schemaVersion: Int
    public var timestamp: Date
    /// The `name` of the variant the edit was applied to, or that was being edited when the room's type changed.
    public var variant: String
    public var change: Change
    public var actor: Actor
    /// The owner's request the step came from, on every line of a step the designer conversation made; `nil`, and not
    /// written, on any other line (decision 1202).
    public var request: EditRequestRecord?
    /// Whether the step was an undo, a redo or a restore, on every line of it; `nil`, and not written, on any other
    /// line. A value this build does not know reads as `nil` (decision 1773).
    public var reversal: Reversal?

    /// The layout edit; `nil` on a room-type line.
    public var operation: EditOperation? {
        if case .edit(let operation) = change { operation } else { nil }
    }

    /// The room-type change; `nil` on any other line.
    public var roomTypeChange: RoomTypeChange? {
        if case .roomType(let change) = change { change } else { nil }
    }

    /// The answer; `nil` on any other line.
    public var roomAnswer: RoomAnswer? {
        if case .roomAnswer(let answer) = change { answer } else { nil }
    }

    /// The room update; `nil` on any other line.
    public var roomUpdate: RoomUpdateRecord? {
        if case .roomUpdate(let update) = change { update } else { nil }
    }

    /// A room update's line, at `roomUpdateSchemaVersion`.
    public init(timestamp: Date, variant: String, roomUpdate: RoomUpdateRecord, actor: Actor) {
        self.schemaVersion = HistoryEntry.roomUpdateSchemaVersion
        self.timestamp = timestamp
        self.variant = variant
        self.change = .roomUpdate(roomUpdate)
        self.actor = actor
    }

    /// A layout edit's line, at `schemaVersion` when given, else the lowest version that holds `operation` and
    /// `request`: with a request, never below `conversationSchemaVersion` (decision 1202).
    public init(
        schemaVersion: Int? = nil,
        timestamp: Date,
        variant: String,
        operation: EditOperation,
        actor: Actor,
        request: EditRequestRecord? = nil,
        reversal: Reversal? = nil
    ) {
        let lowest = HistoryEntry.schemaVersion(for: operation)
        self.schemaVersion =
            schemaVersion ?? (request == nil ? lowest : max(lowest, HistoryEntry.conversationSchemaVersion))
        self.timestamp = timestamp
        self.variant = variant
        self.change = .edit(operation)
        self.actor = actor
        self.request = request
        self.reversal = reversal
    }

    /// A room-type line.
    public init(
        schemaVersion: Int = HistoryEntry.roomTypeSchemaVersion,
        timestamp: Date,
        variant: String,
        roomType: RoomTypeChange,
        actor: Actor,
        reversal: Reversal? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.timestamp = timestamp
        self.variant = variant
        self.change = .roomType(roomType)
        self.actor = actor
        self.reversal = reversal
    }

    /// An answer's line, at `schemaVersion` when given, else the lowest version that holds `roomAnswer`.
    public init(
        schemaVersion: Int? = nil,
        timestamp: Date,
        variant: String,
        roomAnswer: RoomAnswer,
        actor: Actor,
        reversal: Reversal? = nil
    ) {
        self.schemaVersion = schemaVersion ?? HistoryEntry.schemaVersion(for: roomAnswer)
        self.timestamp = timestamp
        self.variant = variant
        self.change = .roomAnswer(roomAnswer)
        self.actor = actor
        self.reversal = reversal
    }

    /// The lowest version that holds `answer`: `closetFeaturesSchemaVersion` for a `setFixedFeatures` that names a closet
    /// and an `addCloset` whose closet has built-ins, `tiledSurfacesSchemaVersion` for `surfaces` holding a floor image or a
    /// tiled image, `surfaceImageSchemaVersion` for other `surfaces` holding an image,
    /// `roomSurfacesSchemaVersion` for other `surfaces`, `doorLeavesSchemaVersion` for a `door` whose swing says its
    /// `leaves`, `passageAnswerSchemaVersion` for a `door` with no swing (a passage), `closetSchemaVersion` for a closet's
    /// answer, `featureFinishesSchemaVersion` for `featureFinishes`, `fixedFeatureEditsSchemaVersion` for
    /// `setFixedFeatures` and `removeFixedFeatures`, else `roomAnswerSchemaVersion`.
    public static func schemaVersion(for answer: RoomAnswer) -> Int {
        switch answer {
        case .about:
            aboutSchemaVersion
        case .addCloset(let closet, _) where closet.fixedFeatures?.isEmpty == false:
            closetFeaturesSchemaVersion
        case .setFixedFeatures(_, closetID: _?):
            closetFeaturesSchemaVersion
        case .addCloset, .setCloset, .removeCloset:
            closetSchemaVersion
        case .featureFinishes:
            featureFinishesSchemaVersion
        case .setFixedFeatures, .removeFixedFeatures:
            fixedFeatureEditsSchemaVersion
        case .surfaces(let surfaces) where surfaces?.hasFloorImageOrTile == true:
            tiledSurfacesSchemaVersion
        case .surfaces(let surfaces):
            surfaces?.hasImage == true ? surfaceImageSchemaVersion : roomSurfacesSchemaVersion
        case .coverings(let coverings) where OpeningCovering.anyLaterType(coverings):
            zebraSchemaVersion
        case .coverings(let coverings) where OpeningCovering.anyMade(coverings):
            coveringMakeSchemaVersion
        case .coverings(let coverings) where OpeningCovering.anyLayered(coverings):
            layeredCoveringsSchemaVersion
        case .coverings, .glazed, .sourceUIDs:
            coveringsSchemaVersion
        case .door(_, _, nil):
            passageAnswerSchemaVersion
        case .door(_, _, let swing?) where swing.leaves != nil:
            doorLeavesSchemaVersion
        default:
            roomAnswerSchemaVersion
        }
    }

    /// The lowest version that holds `operation`: `designerFinishSchemaVersion` for a `setSurfaces` holding a
    /// designer's finish, `tiledSurfacesSchemaVersion` for another holding a floor image or a tiled image,
    /// `surfaceImageSchemaVersion` for another holding an image, `roomSurfacesSchemaVersion` for any other
    /// `setSurfaces`, `pieceSchemaVersion` for a `setPiece` and for a `place` whose item names a piece (decision 316),
    /// `ignoredFindingsSchemaVersion` for an `ignoreFinding` or `restoreFinding`, else `editSchemaVersion`;
    /// `laterKindSchemaVersion` before all of these for a `place`, `add` or `setPiece` of a later kind;
    /// `conversationSchemaVersion` for a `setZonePurpose` (decision 1201) and `stackingSchemaVersion` for a `stand`
    /// (decision 1830); `seatHeightSchemaVersion`, before all others, for a `setSeatHeight` and for a `place` whose
    /// item has a seat height (decision 1872).
    public static func schemaVersion(for operation: EditOperation) -> Int {
        switch operation {
        case .setSeatHeight: seatHeightSchemaVersion
        case .place(let item) where item.seatHeight != nil: seatHeightSchemaVersion
        case .stand: stackingSchemaVersion
        case .setZonePurpose: conversationSchemaVersion
        case .place(let item) where item.kind.isLaterKind: laterKindSchemaVersion
        case .add(let item) where item.kind.isLaterKind: laterKindSchemaVersion
        case .setPiece(_, let piece?) where piece.kind.isLaterKind: laterKindSchemaVersion
        case .setSurfaces(let surfaces) where surfaces?.hasDesignerFinish == true: designerFinishSchemaVersion
        case .setSurfaces(let surfaces) where surfaces?.hasFloorImageOrTile == true: tiledSurfacesSchemaVersion
        case .setSurfaces(let surfaces) where surfaces?.hasImage == true: surfaceImageSchemaVersion
        case .setSurfaces: roomSurfacesSchemaVersion
        case .setCoverings(let coverings) where OpeningCovering.anyLaterType(coverings): zebraSchemaVersion
        case .setCoverings(let coverings) where OpeningCovering.anyMade(coverings): coveringMakeSchemaVersion
        case .setCoverings(let coverings) where OpeningCovering.anyLayered(coverings): layeredCoveringsSchemaVersion
        case .setCoverings: coveringsSchemaVersion
        case .ignoreFinding, .restoreFinding: ignoredFindingsSchemaVersion
        case .setPiece: pieceSchemaVersion
        case .place(let item) where item.pieceID != nil: pieceSchemaVersion
        default: editSchemaVersion
        }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, timestamp, variant, operation, roomType, roomAnswer, roomUpdate, actor, request, reversal
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        variant = try container.decode(String.self, forKey: .variant)
        actor = try container.decode(Actor.self, forKey: .actor)
        request = try container.decodeIfPresent(EditRequestRecord.self, forKey: .request)
        reversal = (try? container.decodeIfPresent(String.self, forKey: .reversal)).flatMap { Reversal(rawValue: $0) }
        let operation = try container.decodeIfPresent(EditOperation.self, forKey: .operation)
        let roomType = try container.decodeIfPresent(RoomTypeChange.self, forKey: .roomType)
        let answer = try container.decodeIfPresent(RoomAnswer.self, forKey: .roomAnswer)
        let update = try container.decodeIfPresent(RoomUpdateRecord.self, forKey: .roomUpdate)
        switch (operation, roomType, answer, update) {
        case (let operation?, nil, nil, nil): change = .edit(operation)
        case (nil, let roomType?, nil, nil): change = .roomType(roomType)
        case (nil, nil, let answer?, nil): change = .roomAnswer(answer)
        case (nil, nil, nil, let update?): change = .roomUpdate(update)
        default:
            throw DecodingError.dataCorrupted(
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription:
                        "A history line holds exactly one of `operation`, `roomType`, `roomAnswer` and `roomUpdate`."))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(variant, forKey: .variant)
        try container.encode(actor, forKey: .actor)
        try container.encodeIfPresent(request, forKey: .request)
        try container.encodeIfPresent(reversal, forKey: .reversal)
        switch change {
        case .edit(let operation): try container.encode(operation, forKey: .operation)
        case .roomType(let roomType): try container.encode(roomType, forKey: .roomType)
        case .roomAnswer(let answer): try container.encode(answer, forKey: .roomAnswer)
        case .roomUpdate(let update): try container.encode(update, forKey: .roomUpdate)
        }
    }
}

/// The owner's request a step came from (decision 1202): their words, cleaned and capped, and the requested edit in
/// the contract's terms (`.swap(itemID:constraint:)`, `.add(item:)`, `.tryAlternative(scope:)`, or the direct edit).
public struct EditRequestRecord: Codable, Sendable, Equatable {
    /// The most characters of the owner's words a line keeps.
    public static let maximumWords = 500

    /// The owner's words, every run of whitespace (newlines included) folded to one space, trimmed at both ends, and
    /// cut at `maximumWords` characters.
    public var words: String
    public var requested: EditOperation

    public init(words: String, requested: EditOperation) {
        self.words = EditRequestRecord.cleaned(words)
        self.requested = requested
    }

    /// `words` with each run of whitespace folded to one space, trimmed, and cut at `maximumWords` characters.
    public static func cleaned(_ words: String) -> String {
        let folded = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(folded.prefix(maximumWords))
    }
}

/// The room's type before and after a change, as a history line records it.
public struct RoomTypeChange: Codable, Sendable, Equatable {
    public var from: RoomType
    public var to: RoomType

    public init(from: RoomType, to: RoomType) {
        self.from = from
        self.to = to
    }
}

/// A room update from a newer MagicPlan plan, as its history line records it (decision 1047): the import it came from,
/// the found room and its floor, the earlier room's file kept beside `room.json`, and the variants it added.
public struct RoomUpdateRecord: Codable, Sendable, Equatable {
    /// The import record's ID in the house, `<yyyyMMdd-HHmmss>`.
    public var importID: String
    /// The found room's name in that import.
    public var foundRoom: String
    public var floor: String?
    /// The room's MagicPlan uid after the update, when it has one.
    public var sourceUID: String?
    /// The earlier room, kept in the package: `room-before-<import-id>.json`.
    public var beforeFile: String
    /// The variants the update saved, in order: repaired or remapped copies of earlier ones.
    public var addedVariants: [String]

    public init(
        importID: String, foundRoom: String, floor: String?, sourceUID: String?, beforeFile: String,
        addedVariants: [String]
    ) {
        self.importID = importID
        self.foundRoom = foundRoom
        self.floor = floor
        self.sourceUID = sourceUID
        self.beforeFile = beforeFile
        self.addedVariants = addedVariants
    }
}
