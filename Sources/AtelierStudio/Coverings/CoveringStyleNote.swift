import AtelierCore
import Foundation

/// How a window covering sits against a layout's style profile (decision 887): its nearest palette color, whether
/// that color is close, whether its material appears in the profile's materials, and a short sentence. Never a score.
public struct CoveringStyleNote: Sendable, Equatable {
    /// CIEDE2000 below which a covering's color counts as near a profile palette color, changeable.
    public static let closeColorDifference = 10.0

    /// The profile palette color nearest to the covering's color, with its CIEDE2000 difference.
    public struct PaletteMatch: Sendable, Equatable {
        public var color: NamedColor
        public var deltaE: Double
        public var isClose: Bool

        public init(color: NamedColor, deltaE: Double, isClose: Bool) {
            self.color = color
            self.deltaE = deltaE
            self.isClose = isClose
        }
    }

    public var profileID: String
    public var profileTitle: String
    public var nearestPaletteColor: PaletteMatch?
    public var matchedMaterial: String?
    public var matchesMaterial: Bool { matchedMaterial != nil }
    public var sentence: String

    public init(
        profileID: String,
        profileTitle: String,
        nearestPaletteColor: PaletteMatch?,
        matchedMaterial: String?,
        sentence: String
    ) {
        self.profileID = profileID
        self.profileTitle = profileTitle
        self.nearestPaletteColor = nearestPaletteColor
        self.matchedMaterial = matchedMaterial
        self.sentence = sentence
    }

    /// Evaluates how `covering` sits against `profile`.
    public static func evaluate(covering: WindowCovering, profile: DesignProfile) -> CoveringStyleNote {
        guard covering.type != .none else {
            return CoveringStyleNote(
                profileID: profile.id,
                profileTitle: profile.title,
                nearestPaletteColor: nil,
                matchedMaterial: nil,
                sentence: "")
        }

        let paletteMatch = nearestColor(for: covering.color, in: profile.palette)
        let matchedMaterial = matchMaterial(covering.material, against: profile.materials)
        let sentence = formatSentence(
            profileTitle: PieceStyleText.title(of: profile, starts: false),
            paletteMatch: paletteMatch,
            matchedMaterial: matchedMaterial,
            rawMaterial: covering.material)

        return CoveringStyleNote(
            profileID: profile.id,
            profileTitle: profile.title,
            nearestPaletteColor: paletteMatch,
            matchedMaterial: matchedMaterial,
            sentence: sentence)
    }

    private static func nearestColor(for color: LabColor?, in palette: [NamedColor]) -> PaletteMatch? {
        guard let color else { return nil }
        var best: PaletteMatch?
        for entry in palette {
            guard let entryLab = LabColor(srgbHex: entry.hex) else { continue }
            let delta = color.deltaE2000(entryLab)
            if best == nil || delta < best!.deltaE {
                best = PaletteMatch(color: entry, deltaE: delta, isClose: delta < closeColorDifference)
            }
        }
        return best
    }

    private static func matchMaterial(_ material: String?, against profileMaterials: [String]) -> String? {
        guard let trimmed = material?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        let lowerMaterial = trimmed.lowercased()
        let materialWords = Set(
            lowerMaterial.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty })

        for candidate in profileMaterials {
            let trimmedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCandidate.isEmpty else { continue }
            let lowerCandidate = trimmedCandidate.lowercased()
            if lowerMaterial == lowerCandidate || materialWords.contains(lowerCandidate) {
                return trimmedCandidate
            }
        }
        return nil
    }

    private static func formatSentence(
        profileTitle: String,
        paletteMatch: PaletteMatch?,
        matchedMaterial: String?,
        rawMaterial: String?
    ) -> String {
        let capitalizedMatch = matchedMaterial.map(capitalizingFirstLetter)
        switch (paletteMatch, capitalizedMatch) {
        case (let match?, let material?) where match.isClose:
            return "Near \(profileTitle)'s \(match.color.name.lowercased()); "
                + "\(matchedMaterial!.lowercased()) is one of \(profileTitle)'s materials"
        case (let match?, nil) where match.isClose:
            return "Near \(profileTitle)'s \(match.color.name.lowercased())"
        case (let match?, let material?):
            return "\(material) is one of \(profileTitle)'s materials; "
                + "color is not near \(profileTitle)'s palette"
        case (let match?, nil):
            return "Not near \(profileTitle)'s palette (nearest is \(match.color.name.lowercased()))"
        case (nil, let material?):
            return "\(material) is one of \(profileTitle)'s materials"
        case (nil, nil):
            if let trimmed = rawMaterial?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return "\(capitalizingFirstLetter(trimmed)) is not one of \(profileTitle)'s materials"
            }
            return ""
        }
    }

    private static func capitalizingFirstLetter(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}
