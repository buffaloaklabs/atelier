import Foundation

/// A direction a design can take: a style, a designer's way of working, a book's, or the owner's own. A profile sets
/// targets on how a layout is arranged (`tendencies`) and carries guidance for the model that proposes one; it never
/// changes a rule, a threshold or a weight.
///
/// A profile file is Markdown with YAML front matter: the front matter holds every field but `arrangement` and `avoid`,
/// which come from the body's `## Arrangement` and `## Avoid` sections (`parse(_:path:)`).
public struct DesignProfile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// The longest `id` allowed.
    public static let maximumIDLength = 80

    public enum Kind: String, Codable, Sendable, CaseIterable {
        case style
        case designer
        case book
        case personal
    }

    public var schemaVersion: Int
    /// Lowercase letters, digits and hyphens, at most 80 characters.
    public var id: String
    public var title: String
    public var kind: Kind
    public var summary: String
    /// The profile's own revision, raised when its content changes.
    public var version: Int
    /// For a `designer`, whether the designer is living. Required for a designer, absent otherwise.
    public var living: Bool?
    public var sources: [ProfileSource]
    public var tendencies: [Tendency]
    /// Whether a rug may be turned off the room's allowed directions under this profile.
    public var allowsRugsOffDirections: Bool
    /// Whether furniture may stand on the profile's extra yaws (15° steps and the yaw facing its zone's focal point)
    /// as well as the room's allowed directions.
    public var allowsAngledFurniture: Bool
    public var selection: ProfileSelection
    public var palette: [NamedColor]
    public var materials: [String]
    /// What to do, from the body's `## Arrangement` section.
    public var arrangement: [GuidanceEntry]
    /// What to avoid, from the body's `## Avoid` section.
    public var avoid: [GuidanceEntry]

    public init(
        schemaVersion: Int = DesignProfile.currentSchemaVersion,
        id: String,
        title: String,
        kind: Kind,
        summary: String,
        version: Int,
        living: Bool? = nil,
        sources: [ProfileSource],
        tendencies: [Tendency],
        allowsRugsOffDirections: Bool,
        allowsAngledFurniture: Bool,
        selection: ProfileSelection,
        palette: [NamedColor],
        materials: [String],
        arrangement: [GuidanceEntry],
        avoid: [GuidanceEntry]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.title = title
        self.kind = kind
        self.summary = summary
        self.version = version
        self.living = living
        self.sources = sources
        self.tendencies = tendencies
        self.allowsRugsOffDirections = allowsRugsOffDirections
        self.allowsAngledFurniture = allowsAngledFurniture
        self.selection = selection
        self.palette = palette
        self.materials = materials
        self.arrangement = arrangement
        self.avoid = avoid
    }

    /// The profile's target for `measure`, when it sets one.
    public func target(_ measure: TendencyMeasure) -> Tendency? {
        tendencies.first { $0.measure == measure }
    }

    /// Whether the profile asks for a main group centered on its focal axis: it targets `focalAxisOffset` with a
    /// maximum or `symmetry` with a minimum (decision 340). Derived from the targets, never stored, so a profile file
    /// cannot claim it without asking for it; a `symmetry` maximum alone (Bohemian's) does not seek an axis. Under
    /// such a profile the search proposes poses on and about the axis and climbs toward it (`ARCHITECTURE.md`, "The
    /// search under a profile").
    public var seeksAxis: Bool {
        target(.focalAxisOffset)?.maximum != nil || target(.symmetry)?.minimum != nil
    }

    /// The pattern an `id` matches: 1 to 80 lowercase letters, digits and hyphens. The schema reads it too.
    public static let idPattern = "^[a-z0-9-]{1,\(maximumIDLength)}$"

    /// Whether `id` matches `idPattern`, read as the schema validator reads it, and holds no line break: a regular
    /// expression's `$` also matches before a final newline, which the pattern alone would let through.
    public static func isValidID(_ id: String) -> Bool {
        JSONSchemaValidator.matches(id, pattern: idPattern) && !id.contains { $0.isNewline }
    }

    /// Whether `id` is what the schema's identifiers allow: not empty, and no whitespace.
    static func isIdentifier(_ id: String) -> Bool {
        !id.isEmpty && !id.contains { $0.isWhitespace }
    }

    /// This profile checked, with every problem reported at once: the schema version; the ID's form; unique source
    /// IDs with no whitespace; every guidance entry's `sourceID` naming a source; tendencies unique by measure, with
    /// at least one bound, finite bounds, `minimum ≤ maximum`, a ratio's bounds in 0…1 and a count's, density's or
    /// distance's at least 0; `living` for a designer and for nothing else; `#RRGGBB` colors; and at least one tendency
    /// or guidance entry, so the profile says something.
    public func validated() throws(ValidationError) -> DesignProfile {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: DesignProfile.currentSchemaVersion)
        if !DesignProfile.isValidID(id) {
            issues.add("/id", "is '\(id)'; an ID is 1 to 80 lowercase letters, digits and hyphens")
        }

        var sourceIDs = Set<String>()
        for (index, source) in sources.enumerated() {
            if !DesignProfile.isIdentifier(source.id) {
                issues.add("/sources/\(index)/id", "is '\(source.id)'; a source ID is not empty and has no whitespace")
            } else if !sourceIDs.insert(source.id).inserted {
                issues.add("/sources/\(index)/id", "repeats source ID '\(source.id)'")
            }
        }
        for (section, entries) in [("arrangement", arrangement), ("avoid", avoid)] {
            for (index, entry) in entries.enumerated() {
                if entry.text.trimmingCharacters(in: .whitespaces).isEmpty {
                    issues.add("/\(section)/\(index)/text", "is empty")
                }
                if let sourceID = entry.sourceID, !DesignProfile.isIdentifier(sourceID) {
                    issues.add(
                        "/\(section)/\(index)/sourceID",
                        "is '\(sourceID)'; a source ID is not empty and has no whitespace")
                } else if let sourceID = entry.sourceID, !sourceIDs.contains(sourceID) {
                    issues.add("/\(section)/\(index)/sourceID", "names unknown source '\(sourceID)'")
                }
            }
        }

        var measures = Set<TendencyMeasure>()
        for (index, tendency) in tendencies.enumerated() {
            let path = "/tendencies/\(index)"
            if !measures.insert(tendency.measure).inserted {
                issues.add("\(path)/measure", "repeats measure '\(tendency.measure.rawValue)'")
                continue
            }
            checkTendency(tendency, at: path, into: &issues)
        }

        if kind == .designer, living == nil {
            issues.add("/living", "is required for a designer, to say whether the designer is living")
        } else if kind != .designer, living != nil {
            issues.add("/living", "is set on a \(kind.rawValue) profile; only a designer says whether it is living")
        }
        for (index, color) in palette.enumerated() where !color.hasValidHex {
            issues.add("/palette/\(index)/hex", "is '\(color.hex)', not a #RRGGBB color")
        }
        if tendencies.isEmpty, arrangement.isEmpty, avoid.isEmpty {
            issues.add("", "sets no tendency and has no guidance entry; a profile needs at least one of either")
        }

        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }

    private func checkTendency(_ tendency: Tendency, at path: String, into issues: inout IssueList) {
        guard tendency.minimum != nil || tendency.maximum != nil else {
            issues.add(path, "sets neither a minimum nor a maximum")
            return
        }
        for (name, bound) in [("minimum", tendency.minimum), ("maximum", tendency.maximum)] {
            guard let bound else { continue }
            guard bound.isFinite else {
                issues.add("\(path)/\(name)", "is \(bound), not a finite number")
                continue
            }
            switch tendency.measure.unit {
            case .ratio where !(0...1).contains(bound):
                issues.add("\(path)/\(name)", "is \(bound); a ratio's target lies in 0…1")
            case .count where bound < 0, .perTenSquareMeters where bound < 0, .meters where bound < 0:
                issues.add(
                    "\(path)/\(name)", "is \(bound); a count's, a density's or a distance's target is at least 0")
            default:
                break
            }
        }
        if let minimum = tendency.minimum, let maximum = tendency.maximum, minimum.isFinite, maximum.isFinite,
            minimum > maximum
        {
            issues.add(path, "has a minimum of \(minimum) above its maximum of \(maximum)")
        }
    }

    /// What a person reviewing the profile should know, though nothing is wrong with it: guidance entries with no
    /// source, and sources none of which was checked against the work itself.
    public var warnings: [ProfileWarning] {
        var warnings: [ProfileWarning] = []
        let unsourced = (arrangement + avoid).filter { $0.sourceID == nil }.count
        if unsourced > 0 {
            warnings.append(.unsourcedEntries(count: unsourced))
        }
        if !sources.isEmpty, !sources.contains(where: { $0.checked == .source }) {
            warnings.append(.onlySecondhandSources)
        }
        return warnings
    }
}

/// Something a profile's reviewer should know.
public enum ProfileWarning: Sendable, Equatable, CustomStringConvertible {
    /// `count` guidance entries cite no source.
    case unsourcedEntries(count: Int)
    /// The profile has sources, but none was checked against the work itself: each is secondhand or unverified.
    case onlySecondhandSources

    public var description: String {
        switch self {
        case .unsourcedEntries(let count):
            count == 1 ? "1 guidance entry cites no source" : "\(count) guidance entries cite no source"
        case .onlySecondhandSources:
            "no source was checked against the work itself; every one is secondhand or unverified"
        }
    }
}
