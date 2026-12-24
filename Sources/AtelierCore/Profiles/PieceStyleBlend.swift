import Foundation

/// The numbers of the room's style from its pieces (decision 1061). They are not rule thresholds: no rule, score or
/// solver reads them. Each is an interpretation, changeable.
public enum PieceStyleConstants {
    /// What a piece the reading calls typical of a profile counts toward it.
    public static let typicalWeight = 1.0
    /// What a compatible piece counts.
    public static let compatibleWeight = 0.5
    /// What an off piece counts.
    public static let offWeight = 0.0
    /// A second profile whose score is within this of the closest is shown as close behind.
    public static let runnerUpMargin = 0.2
    /// Fewer placed pieces whose readings consider the marked profile than this is a weak basis, said in words.
    public static let weakBasisBelow = 2
    /// The share of the placed pieces with a reading whose readings must consider a profile before it may be marked
    /// (decision 1070): a profile only some readings name, judged before it shipped, never claims the room.
    public static let consideredShare = 0.5
}

/// Which profile the pieces placed on a layout are closest to (decisions 1061 and 1070): each profile scored by the mean
/// of what its verdict counts over the placed items whose piece has a reading considering it. Items count, not distinct
/// pieces, so two chairs of one piece count twice. A piece with no reading is counted among the placed pieces only. A
/// profile considered by fewer than half of the pieces with a reading is never marked.
public struct PieceStyleBlend: Sendable, Equatable {
    /// One profile's score.
    public struct Score: Sendable, Equatable {
        public var profileID: String
        /// 0 to 1.
        public var score: Double
        /// The placed items whose reading names the profile.
        public var pieces: Int

        public init(profileID: String, score: Double, pieces: Int) {
            self.profileID = profileID
            self.score = score
            self.pieces = pieces
        }
    }

    /// The best profile that may be marked; `nil` when none scores above 0.
    public var closest: Score?
    /// A second markable profile within `PieceStyleConstants.runnerUpMargin` of the closest, scoring above 0.
    public var runnerUp: Score?
    /// Whether the runner-up scores exactly as the closest does: a tie, said in words (decision 1070).
    public var isTie: Bool {
        guard let closest, let runnerUp else { return false }
        return abs(closest.score - runnerUp.score) <= 1e-9
    }
    /// The placed items whose piece has a reading: the N of "from N of M".
    public var withReading: Int
    /// The placed items whose piece is in the catalog: the M.
    public var placed: Int
    /// Every profile a reading names, best first, ties in the order of the profiles given.
    public var scores: [Score]

    /// The pieces whose readings consider the marked profile: the N of "from N of M" (decision 1070); else every
    /// piece with a reading.
    public var basisCount: Int { closest?.pieces ?? withReading }

    /// Whether the basis is above 0 and below `PieceStyleConstants.weakBasisBelow`.
    public var isWeakBasis: Bool {
        basisCount > 0 && basisCount < PieceStyleConstants.weakBasisBelow
    }

    /// Whether a profile considered by `pieces` of `withReading` readings may be marked.
    public static func mayBeMarked(pieces: Int, withReading: Int) -> Bool {
        withReading > 0 && Double(pieces) >= PieceStyleConstants.consideredShare * Double(withReading) - 1e-9
    }

    public init(closest: Score?, runnerUp: Score?, withReading: Int, placed: Int, scores: [Score]) {
        self.closest = closest
        self.runnerUp = runnerUp
        self.withReading = withReading
        self.placed = placed
        self.scores = scores
    }

    /// What `verdict` counts.
    public static func weight(of verdict: StyleVerdict) -> Double {
        switch verdict {
        case .typical: PieceStyleConstants.typicalWeight
        case .compatible: PieceStyleConstants.compatibleWeight
        case .off: PieceStyleConstants.offWeight
        }
    }

    /// The blend of `layout`'s placed pieces among `pieces`, scored over `profiles` in their order.
    public static func measure(_ layout: Layout, pieces: [Piece], profiles: [DesignProfile]) -> PieceStyleBlend {
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let placed = layout.items.compactMap { $0.pieceID.flatMap { byID[$0] } }
        let read = placed.compactMap(\.style)
        var scores: [Score] = []
        for profile in profiles {
            let verdicts = read.compactMap { $0.verdict(for: profile.id) }
            guard !verdicts.isEmpty else { continue }
            let total = verdicts.reduce(0) { $0 + weight(of: $1) }
            scores.append(Score(profileID: profile.id, score: total / Double(verdicts.count), pieces: verdicts.count))
        }
        // A stable sort keeps the profiles' order among equal scores.
        let ranked = scores.enumerated().sorted { lhs, rhs in
            abs(lhs.element.score - rhs.element.score) > 1e-9
                ? lhs.element.score > rhs.element.score : lhs.offset < rhs.offset
        }.map(\.element)
        let markable = ranked.filter {
            $0.score > 1e-9 && mayBeMarked(pieces: $0.pieces, withReading: read.count)
        }
        let closest = markable.first
        var runnerUp: Score?
        if let closest, markable.count > 1 {
            let second = markable[1]
            if closest.score - second.score <= PieceStyleConstants.runnerUpMargin + 1e-9 { runnerUp = second }
        }
        return PieceStyleBlend(
            closest: closest, runnerUp: runnerUp, withReading: read.count, placed: placed.count, scores: ranked)
    }
}

/// A name from a product page, made safe to quote in a prompt as data (decision 1071): every run of whitespace and
/// newlines one space, control characters and Markdown's `#`, backticks, `*`, `_`, `[`, `]`, `<`, `>`, `|` and `~`
/// dropped, double quotes made single, at most `maximumLength` characters. A character is dropped or made single by any
/// scalar in it, since a combining mark joins the quote before it into one character that no longer equals `"`. A caller
/// may give another cap and another set of dropped characters, as the edit parser's request line does (decision 1204).
public enum QuotedName {
    public static let maximumLength = 80
    static let dropped: Set<Character> = ["#", "`", "*", "_", "[", "]", "<", ">", "|", "~", "\\"]

    /// An item's, zone's, wall's, opening's or feature's ID, or a room's name, as a prompt writes it: on one line, without
    /// control or format characters, its double quotes made single, and otherwise whole, since a model answers with the ID.
    /// A plain ID is unchanged (decision 1501).
    public static func id(_ id: String) -> String {
        clean(id, maximumLength: .max, dropping: [])
    }

    /// `text`, a sentence that may quote an ID, unchanged when it holds no line break and no control or format
    /// character, else cleaned as an ID is, so it cannot start a line of its own (decision 1501).
    public static func line(_ text: String) -> String {
        let breaks = text.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: true
            default: false
            }
        }
        return breaks ? id(text) : text
    }

    /// `dropping` is the characters dropped besides control and format characters; `nil` drops `dropped`.
    public static func clean(
        _ text: String, maximumLength: Int = QuotedName.maximumLength, dropping: Set<Character>? = nil
    ) -> String {
        let dropped = Set((dropping ?? Self.dropped).flatMap(\.unicodeScalars))
        var words = ""
        var pendingSpace = false
        for character in text {
            if character.isWhitespace || character.isNewline {
                pendingSpace = !words.isEmpty
                continue
            }
            if character.unicodeScalars.contains(where: dropped.contains)
                || character.unicodeScalars.allSatisfy({
                    $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
                })
            {
                continue
            }
            if pendingSpace {
                words.append(" ")
                pendingSpace = false
            }
            for scalar in character.unicodeScalars {
                words.unicodeScalars.append(scalar == "\"" ? "'" : scalar)
            }
        }
        if words.count > maximumLength {
            words = String(words.prefix(maximumLength)).trimmingCharacters(in: .whitespaces)
        }
        return words
    }
}

/// What a design or critique prompt says of one kept item's piece (decision 1065): words only, no number.
public struct KeptPieceStyle: Sendable, Equatable {
    public var pieceName: String
    /// The titles of the profiles the piece is typical of, in the profiles' order.
    public var typical: [String]
    /// The titles of those it is compatible with.
    public var compatible: [String]

    public init(pieceName: String, typical: [String], compatible: [String] = []) {
        self.pieceName = pieceName
        self.typical = typical
        self.compatible = compatible
    }

    /// By item ID, the notes for `items` that name a piece of `pieces` whose reading calls it typical of or
    /// compatible with at least one of `profiles`.
    public static func notes(
        for items: [PlacedItem], pieces: [Piece], profiles: [DesignProfile]
    ) -> [String: KeptPieceStyle] {
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ids = profiles.map(\.id)
        let titles = Dictionary(profiles.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        var notes: [String: KeptPieceStyle] = [:]
        for item in items {
            guard let piece = item.pieceID.flatMap({ byID[$0] }), let style = piece.style else { continue }
            let typical = style.typicalProfiles(in: ids).compactMap { titles[$0] }
            let compatible = style.compatibleProfiles(in: ids).compactMap { titles[$0] }
            guard !typical.isEmpty || !compatible.isEmpty else { continue }
            notes[item.id] = KeptPieceStyle(
                pieceName: QuotedName.clean(piece.name), typical: typical, compatible: compatible)
        }
        return notes
    }
}
