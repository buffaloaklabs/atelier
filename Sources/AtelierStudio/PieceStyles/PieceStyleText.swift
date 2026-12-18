import AtelierCore
import Foundation

/// The words every surface shows of a piece's style and of the room's style from its pieces (decision 1066). The
/// basis, "from N of M placed pieces", goes wherever a profile is marked closest.
public enum PieceStyleText {
    /// The badge on the closest profile.
    public static let closestBadge = "Closest to your pieces"
    /// The badge on the runner-up.
    public static let runnerUpBadge = "Also close"
    /// The designer sheet's tag on the closest style.
    public static let designerTag = "Your pieces"

    /// "from 3 of 4 placed pieces", counting the pieces whose readings consider the marked profile (decision 1070),
    /// and for one piece alone ", one piece alone is a weak basis".
    public static func basis(_ blend: PieceStyleBlend) -> String {
        let noun = blend.placed == 1 ? "placed piece" : "placed pieces"
        var text = "from \(blend.basisCount) of \(blend.placed) \(noun)"
        if blend.isWeakBasis { text += ", one piece alone is a weak basis" }
        return text
    }

    /// "Closest to your pieces: Mid-Century Modern, then Retro · from 3 of 4 placed pieces"; `nil` when no profile is
    /// marked.
    public static func closestLine(_ blend: PieceStyleBlend, titles: [String: String]) -> String? {
        guard let closest = blend.closest else { return nil }
        var names = title(closest.profileID, titles)
        if let runnerUp = blend.runnerUp {
            // An exact tie is said as one, not as an order (decision 1070).
            names +=
                blend.isTie
                ? " and \(title(runnerUp.profileID, titles)), tied" : ", then \(title(runnerUp.profileID, titles))"
        }
        return "\(closestBadge): \(names) · \(basis(blend))"
    }

    /// The one line saying why no profile is marked; `nil` when one is.
    public static func emptyReason(_ blend: PieceStyleBlend) -> String? {
        guard blend.closest == nil else { return nil }
        if blend.placed == 0 {
            return "No piece of yours is placed in this layout, so no style is marked as closest to your pieces."
        }
        if blend.withReading == 0 {
            let count = blend.placed == 1 ? "The placed piece has" : "None of the \(blend.placed) placed pieces has"
            return "\(count) a style reading yet; choose or judge its style in the piece sheet."
        }
        if blend.scores.contains(where: { $0.score > 1e-9 }) {
            return "No style is considered by at least half of the placed pieces' readings, so none is marked; judge "
                + "the older pieces again in their piece sheets."
        }
        return "The placed pieces' readings call every style off, so none is marked as closest to your pieces."
    }

    /// The reading in force in words: "Typical of Japandi; compatible with Modern and Retro", or "Off every style".
    public static func verdicts(_ style: PieceStyle, profiles: [DesignProfile]) -> String {
        let ids = profiles.map(\.id)
        let titles = Dictionary(profiles.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
        let typical = style.typicalProfiles(in: ids).map { title($0, titles) }
        let compatible = style.compatibleProfiles(in: ids).map { title($0, titles) }
        var parts: [String] = []
        if !typical.isEmpty { parts.append("Typical of \(list(typical))") }
        if !compatible.isEmpty {
            parts.append((parts.isEmpty ? "Compatible with " : "compatible with ") + list(compatible))
        }
        return parts.isEmpty ? "Off every style" : parts.joined(separator: "; ")
    }

    /// Where the reading in force came from: "Your choice.", "Judged from its photo by <model>.", "Judged from a
    /// picture of its model by <model>."
    public static func origin(_ style: PieceStyle) -> String {
        if style.choice != nil {
            return style.judged == nil ? "Your choice." : "Your choice, over the judge's reading."
        }
        guard let judged = style.judged else { return "" }
        let what = judged.origin == .modelRender ? "a picture of its model" : "its photo"
        return "Judged from \(what) by \(judged.model)."
    }

    /// Words joined as a person lists them.
    public static func list(_ words: [String]) -> String {
        switch words.count {
        case 0: ""
        case 1: words[0]
        default: words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }
    }

    private static func title(_ id: String, _ titles: [String: String]) -> String {
        titles[id] ?? id
    }
}

/// `--piece-styles`' file (decision 1068): made-up readings written into the fixture house's catalog and its pieces
/// placed on items at launch, so the screenshots show the room's style from its pieces with no model call.
public struct PieceStyleScript: Codable, Sendable, Equatable {
    /// One piece's made-up reading.
    public struct Reading: Codable, Sendable, Equatable {
        public var piece: String
        /// `owner` writes a choice; `photo` and `modelRender` a judged reading by `stand-in`.
        public var origin: PieceStyle.Origin
        public var typical: [String]
        public var compatible: [String]

        public init(piece: String, origin: PieceStyle.Origin, typical: [String], compatible: [String] = []) {
            self.piece = piece
            self.origin = origin
            self.typical = typical
            self.compatible = compatible
        }
    }

    public var readings: [Reading]
    /// Item ID to piece ID, put on the layout at launch.
    public var placements: [String: String]

    public init(readings: [Reading], placements: [String: String]) {
        self.readings = readings
        self.placements = placements
    }

    /// The file at `url`.
    public static func load(_ url: URL) throws -> PieceStyleScript {
        try JSONDecoder().decode(PieceStyleScript.self, from: Data(contentsOf: url))
    }

    /// Writes each reading into `catalog`, judged ones over every profile of `profiles` as the model `stand-in` with
    /// a made-up digest, and dated `date`.
    public func apply(to catalog: PieceCatalog, profiles: [DesignProfile], date: Date) throws(PieceCatalogError) {
        for reading in readings {
            if reading.origin == .owner {
                try catalog.setStyleChoice(
                    PieceStyle.Choice(typical: reading.typical, compatible: reading.compatible, date: date),
                    of: reading.piece)
                continue
            }
            let judgment = StandInPieceStyleJudge.judgment(
                typical: reading.typical, compatible: reading.compatible, profiles: profiles)
            try catalog.setJudgedStyle(
                PieceStyle.Judged(
                    origin: reading.origin, judgment: judgment, model: "stand-in", promptVersion: 2,
                    profileVersions: Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { a, _ in a }),
                    sourceSHA256: SHA256Digest.hex(of: Data("made-up-\(reading.piece)".utf8)), date: date),
                of: reading.piece)
        }
    }
}
