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
            let count =
                switch blend.placed {
                case 1: "The placed piece has not"
                case 2: "Neither of the placed pieces has"
                default: "None of the \(blend.placed) placed pieces has"
                }
            return "\(count) a style reading yet; choose or judge its style in the piece sheet."
        }
        if blend.scores.contains(where: { $0.score > 1e-9 }) {
            return "No style is considered by at least half of the placed pieces' readings, so none is marked; judge "
                + "the older pieces again in their piece sheets."
        }
        return "The placed pieces' readings call every style off, so none is marked as closest to your pieces."
    }

    /// What the STYLE section says of a piece with no reading (decision 1399).
    public static let noStyle = "No style yet."

    /// What a piece's style is for, the STYLE section's last line (decision 1399). Nothing draws from it.
    public static let effect =
        "Used to mark your closest styles and to guide Suggest… and the designer. It doesn't change how the piece looks."

    /// `effect` in full, its help: the closest marks (1061), the notes on locked pieces in the designer's and critic's
    /// prompts (1065) and Suggest…'s style term (1067).
    public static let effectHelp =
        "Marks the styles closest to the pieces placed in a layout, tells the designer what to go with when the piece "
        + "is locked, and helps rank Suggest… when the layout has no style."

    /// A style's title as the studio shows it of a piece: the profile's own, except the owner's personal profile, which
    /// is "your taste" to the owner, capitalized when it `starts` a line (decision 1399). Prompts keep the profile's
    /// title.
    public static func title(of profile: DesignProfile, starts: Bool) -> String {
        guard profile.kind == .personal else { return profile.title }
        return starts ? "Your taste" : "your taste"
    }

    /// The reading in force as a result: "Scandinavian", "Japandi and Retro"; "Not typical of any style" when it only
    /// goes with some, and "Fits none of the styles" when it calls every style off (decision 1399).
    public static func headline(_ style: PieceStyle, profiles: [DesignProfile]) -> String {
        let ids = profiles.map(\.id)
        let typical = titles(style.typicalProfiles(in: ids), profiles, startsLine: true)
        if !typical.isEmpty { return list(typical) }
        return style.compatibleProfiles(in: ids).isEmpty ? "Fits none of the styles" : "Not typical of any style"
    }

    /// The quieter line under the headline: "Also goes with Coastal, Japandi and Minimalist", or "Goes with …" under a
    /// headline that names no style; `nil` when the reading calls no style compatible.
    public static func alsoLine(_ style: PieceStyle, profiles: [DesignProfile]) -> String? {
        let ids = profiles.map(\.id)
        let compatible = titles(style.compatibleProfiles(in: ids), profiles, startsLine: false)
        guard !compatible.isEmpty else { return nil }
        return (style.typicalProfiles(in: ids).isEmpty ? "Goes with " : "Also goes with ") + list(compatible)
    }

    /// Where the reading in force came from, and that a judged one needs nothing from the owner (decision 1399):
    /// "Judged from its photo by Claude Sonnet 5.5. Already in use; change it only if it's wrong.", "Set by you.", or
    /// "Set by you, in place of the judge's reading."
    public static func origin(_ style: PieceStyle) -> String {
        if style.choice != nil {
            return style.judged == nil ? "Set by you." : "Set by you, in place of the judge's reading."
        }
        guard let judged = style.judged else { return "" }
        let what = judged.origin == .modelRender ? "a picture of its model" : "its photo"
        return "Judged from \(what) by \(ModelNameText.readable(judged.model)). Already in use; change it only if it's "
            + "wrong."
    }

    /// The menu that marks styles: "Change…" over a reading, "Set It Myself…" with none (decision 1399).
    public static func changeLabel(_ style: PieceStyle?) -> String {
        style == nil ? "Set It Myself…" : "Change…"
    }

    /// The button that removes the owner's choice, by what shows once it is gone; `nil` with no choice.
    public static func clearLabel(_ style: PieceStyle?) -> String? {
        guard let style, style.choice != nil else { return nil }
        return style.judged == nil ? "Clear My Choice" : "Use the Judge's Reading"
    }

    /// The judge's button: "Judge Again" once there is a judged reading, else "Judge Style", with "…" when it asks for
    /// the model first (decision 1069).
    public static func judgeLabel(_ style: PieceStyle?, asksForModel: Bool) -> String {
        (style?.judged == nil ? "Judge Style" : "Judge Again") + (asksForModel ? "…" : "")
    }

    /// Words joined as a person lists them.
    public static func list(_ words: [String]) -> String {
        switch words.count {
        case 0: ""
        case 1: words[0]
        default: words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }
    }

    /// The titles of `ids` among `profiles`, the first as the line's start when it is one.
    private static func titles(_ ids: [String], _ profiles: [DesignProfile], startsLine: Bool) -> [String] {
        ids.compactMap { id in profiles.first { $0.id == id } }
            .enumerated().map { title(of: $1, starts: startsLine && $0 == 0) }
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
