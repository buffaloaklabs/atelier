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
    /// Fewer placed pieces with a reading than this is a weak basis, said in words.
    public static let weakBasisBelow = 2
}

/// Which profile the pieces placed on a layout are closest to (decision 1061): each profile scored by the mean of what
/// its verdict counts over the placed items whose piece has a reading naming it. Items count, not distinct pieces, so
/// two chairs of one piece count twice. A piece with no reading is counted among the placed pieces only.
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

    /// The best profile; `nil` when none scores above 0.
    public var closest: Score?
    /// A second profile within `PieceStyleConstants.runnerUpMargin` of the closest, scoring above 0.
    public var runnerUp: Score?
    /// The placed items whose piece has a reading: the N of "from N of M".
    public var withReading: Int
    /// The placed items whose piece is in the catalog: the M.
    public var placed: Int
    /// Every profile a reading names, best first, ties in the order of the profiles given.
    public var scores: [Score]

    /// Whether N is below `PieceStyleConstants.weakBasisBelow` (and above 0).
    public var isWeakBasis: Bool {
        withReading > 0 && withReading < PieceStyleConstants.weakBasisBelow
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
        let closest = ranked.first.flatMap { $0.score > 1e-9 ? $0 : nil }
        var runnerUp: Score?
        if let closest, ranked.count > 1 {
            let second = ranked[1]
            if second.score > 1e-9, closest.score - second.score <= PieceStyleConstants.runnerUpMargin + 1e-9 {
                runnerUp = second
            }
        }
        return PieceStyleBlend(
            closest: closest, runnerUp: runnerUp, withReading: read.count, placed: placed.count, scores: ranked)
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
            notes[item.id] = KeptPieceStyle(pieceName: piece.name, typical: typical, compatible: compatible)
        }
        return notes
    }
}
