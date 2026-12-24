import Foundation

/// A room's appearance in words for a designer's or critic's prompt (decision 1262): its floor, walls and window
/// coverings as `layout` would have them, what its built-ins are finished in (decision 1379), and the finishes of the
/// kept items' pieces. Every color word, LRV and length is Core's, and every typed name is cleaned by `QuotedName` and
/// in double quotes (decision 1071). Nothing here holds a digest, an L\*a\*b\* value, a file name or where a finish came
/// from.
public struct AppearanceNotes: Sendable, Equatable {
    /// What a line is about, in the order a prompt prints them.
    public enum Group: String, Sendable, CaseIterable {
        case floor, walls, builtIns, coverings, keptPieces

        /// The line `text` prints above the group's own, for the groups that are lists.
        var heading: String? {
            switch self {
            case .floor, .walls: nil
            case .builtIns: "Built-ins:"
            case .coverings: "Window coverings:"
            case .keptPieces: "Kept pieces' finishes:"
            }
        }
    }

    public struct Line: Sendable, Equatable {
        public var group: Group
        public var text: String

        public init(group: Group, text: String) {
            self.group = group
            self.text = text
        }
    }

    public var lines: [Line]

    public init(lines: [Line]) {
        self.lines = lines
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// The notes without the window coverings, for a prompt that lists the room's in a section of its own (decision
    /// 1265).
    public func withoutCoverings() -> AppearanceNotes {
        AppearanceNotes(lines: lines.filter { $0.group != .coverings })
    }

    /// The lines as a prompt prints them, grouped in `Group` order, one per line, each list under its heading.
    public var text: String {
        Group.allCases.flatMap { group -> [String] in
            let texts = lines.filter { $0.group == group }.map(\.text)
            guard !texts.isEmpty, let heading = group.heading else { return texts }
            return [heading] + texts
        }
        .joined(separator: "\n")
    }

    /// The notes for `room` as `layout` would have it.
    ///
    /// `images`: by image digest, its mean color, which the caller samples; an image missing from it is described
    /// without a color. `keptPieces`: by item ID, the piece of each kept or locked item, of which only `name` and
    /// `finishes` are read.
    public static func make(
        room: Room, layout: Layout?, images: [String: LabColor] = [:], keptPieces: [String: Piece] = [:]
    ) -> AppearanceNotes {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var lines: [Line] = []
        if let floor = surfaces.floor {
            let isProposed = layout?.proposedSurfaces?.floor != nil
            lines.append(Line(group: .floor, text: "Floor: \(words(floor, images: images))\(mark(isProposed))."))
        }
        lines += wallLines(surfaces.wallFinishes, room: room, layout: layout, images: images)
        lines += builtInLines(room, images: images)
        lines += OpeningCovering.effective(room: room, layout: layout).map { entry in
            let isProposed = layout?.proposedCoverings?.contains { $0.openingID == entry.openingID } == true
            var words = CoveringWords.words(entry.covering, color: .words)
            if let over = entry.over {
                words += "; with a drapery over it: \(CoveringWords.words(over, color: .words))"
            }
            return Line(group: .coverings, text: "- \(QuotedName.id(entry.openingID)): \(words)\(mark(isProposed))")
        }
        lines += keptPieces.sorted { $0.key < $1.key }.compactMap { itemID, piece in
            guard let finishes = piece.finishes, !finishes.isEmpty else { return nil }
            let name = CoveringWords.quoted(piece.name) ?? "piece"
            let parts = finishes.map(words).joined(separator: "; ")
            return Line(group: .keptPieces, text: "- \(QuotedName.id(itemID)), the person's \(name): \(parts).")
        }
        return AppearanceNotes(lines: lines)
    }

    /// The images the notes would describe for `room` and `layout`, the effective floor's and walls' and the built-ins',
    /// each once by its digest: what a caller samples for `make`'s `images`.
    public static func images(room: Room, layout: Layout?) -> [SurfaceImage] {
        let surfaces = RoomSurfaces.effective(room: room, layout: layout)
        var seen = Set<String>()
        let builtIns = room.fixedFeatures.flatMap { [$0.bodyFinish?.image, $0.counterFinish?.image] }
        return ([surfaces.floor?.image] + surfaces.wallFinishes.map(\.finish.image) + builtIns)
            .compactMap { $0 }
            .filter { seen.insert($0.digest).inserted }
    }

    /// By item ID, the piece of each item of `items` that names one of `pieces`, leaving out the items that stand in
    /// one of the room's closets, which no model sees (decision 1317).
    public static func keptPieces(for items: [PlacedItem], in room: Room, pieces: [Piece]) -> [String: Piece] {
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var kept: [String: Piece] = [:]
        for item in items where ClosetRegions.closetID(of: item, in: room) == nil {
            if let piece = item.pieceID.flatMap({ byID[$0] }) { kept[item.id] = piece }
        }
        return kept
    }

    /// One line per finish in words, the walls that read the same and are alike proposed or not named together, in the
    /// order of each group's first wall.
    private static func wallLines(
        _ wallFinishes: [WallFinish], room: Room, layout: Layout?, images: [String: LabColor]
    ) -> [Line] {
        var groups: [(words: String, wallIDs: [String])] = []
        for entry in wallFinishes {
            let isProposed = layout?.proposedSurfaces?.finish(ofWall: entry.wallID) != nil
            let words = words(entry.finish, images: images) + mark(isProposed)
            if let index = groups.firstIndex(where: { $0.words == words }) {
                groups[index].wallIDs.append(entry.wallID)
            } else {
                groups.append((words, [entry.wallID]))
            }
        }
        return groups.map { group in
            let walls =
                group.wallIDs.count == room.walls.count ? "All walls" : WordList.and(group.wallIDs.map(QuotedName.id))
            return Line(group: .walls, text: "\(walls): \(group.words).")
        }
    }

    /// One line per finish in words, in the order of each line's first feature: the features of one cabinet run that are
    /// of one kind and read the same share one, and any other finished feature goes by its ID, both named as the room's
    /// description names them (decision 1368). A feature with neither finish is left out.
    private static func builtInLines(_ room: Room, images: [String: LabColor]) -> [Line] {
        var runIDs: [String: String] = [:]
        for run in CabinetRuns.find(in: room) {
            for id in run.memberIDs { runIDs[id] = run.id }
        }
        var groups: [(runID: String?, words: String, members: [FixedFeature])] = []
        for feature in room.fixedFeatures {
            let body = feature.bodyFinish.map { words($0, images: images) }
            let counter = feature.counterFinish.map { "counter: \(words($0, images: images))" }
            guard body != nil || counter != nil else { continue }
            let text = [body, counter].compactMap { $0 }.joined(separator: "; ")
            let runID = runIDs[feature.id]
            if let runID,
                let index = groups.firstIndex(where: {
                    $0.runID == runID && $0.members[0].kind == feature.kind && $0.words == text
                })
            {
                groups[index].members.append(feature)
            } else {
                groups.append((runID, text, [feature]))
            }
        }
        return groups.map { group in
            Line(group: .builtIns, text: "- \(name(of: group.members, in: room)): \(group.words).")
        }
    }

    /// "Base cabinets along wall-2 (baseCabinet-1 to baseCabinet-4)", or the ID of one alone.
    private static func name(of members: [FixedFeature], in room: Room) -> String {
        guard members.count > 1 else { return QuotedName.id(members[0].id) }
        let kind = members[0].kind.pluralWords
        let walls = CabinetRuns.wallIDs(of: members, in: room)
        return kind.prefix(1).uppercased() + kind.dropFirst() + (walls.isEmpty ? "" : " along \(WordList.and(walls))")
            + " (\(FixedFeature.names(of: members.map { QuotedName.id($0.id) })))"
    }

    /// A finish's kind, color, LRV and name, each only when it records one, then its image. An image covers the
    /// finish's own color (decision 820), so with one neither that color nor its LRV is said. An LRV that is not a finite
    /// number, which validation refuses, is passed over as if the finish recorded none.
    private static func words(_ finish: SurfaceFinish, images: [String: LabColor]) -> String {
        var words = kindWords(finish.kind)
        if finish.image == nil {
            if let color = finish.color { words += ", \(colorWords(color, of: finish.kind))" }
            if let lrv = finish.lrv.flatMap({ Int(exactly: $0.rounded()) }) ?? finish.color.map(ColorWords.lrv) {
                words += " (LRV \(lrv))"
            }
        }
        if let name = CoveringWords.quoted(finish.name) { words += ", named \(name)" }
        if let image = finish.image {
            words +=
                image.tile.map { ", carrying a tiled image, \(tileWords($0, quarterTurns: image.quarterTurns))" }
                ?? ", carrying an image"
            if let color = images[image.digest] { words += ", mostly \(colorWords(color, of: finish.kind))" }
        }
        return words
    }

    /// A wood's color in the words people use for wood, and any other kind's in every color's (decision 1443).
    private static func colorWords(_ color: LabColor, of kind: SurfaceKind) -> String {
        kind == .wood ? ColorWords.describeWood(color) : ColorWords.describe(color)
    }

    /// An applied finish: `upholstery "Oatmeal Boucle", very light gray`. Legs named as wood take wood's words.
    private static func words(_ finish: AppliedFinish) -> String {
        let part =
            switch finish.part {
            case .upholstery: "upholstery"
            case .legs: "legs"
            }
        let option = CoveringWords.quoted(finish.optionValue).map { " \($0)" } ?? ""
        let color = WoodNames.isWood(finish) ? ColorWords.describeWood(finish.color) : ColorWords.describe(finish.color)
        return "\(part)\(option), \(color)"
    }

    private static func kindWords(_ kind: SurfaceKind) -> String {
        switch kind {
        case .paint: "paint"
        case .wood: "wood"
        case .tile: "tile"
        case .carpet: "carpet"
        case .concrete: "concrete"
        case .other: "other finish"
        }
    }

    /// The repeat as read, not the stored unit, how it matches, and a plank floor's plank width. An odd quarter turn,
    /// which a floor's tile never has, lays the repeat on its side, so its two lengths change places.
    private static func tileWords(_ tile: SurfaceTile, quarterTurns: Int) -> String {
        let match =
            switch tile.match {
            case .straight: "straight match"
            case .halfDrop: "half drop"
            // In words, since the notes hold no number but an LRV and a length.
            case .offset(denominator: 2): "offset by a half"
            case .offset(denominator: 3): "offset by a third"
            case .offset(denominator: 4): "offset by a quarter"
            case .offset: "offset rows"
            }
        let isOnItsSide = quarterTurns % 2 != 0
        let across = Length.feetAndInches(isOnItsSide ? tile.repeatHeight : tile.repeatWidth)
        let down = Length.feetAndInches(isOnItsSide ? tile.repeatWidth : tile.repeatHeight)
        let planks = tile.plank.map { ", planks \(Length.inches($0.faceWidth)) wide" } ?? ""
        return "repeat \(across) × \(down), \(match)\(planks)"
    }

    private static func mark(_ isProposed: Bool) -> String {
        isProposed ? " (proposed for this layout)" : ""
    }
}
