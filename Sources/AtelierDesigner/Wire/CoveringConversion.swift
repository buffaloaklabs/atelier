import AtelierCore
import Foundation
import FoundationModels

/// One window covering proposed by a model for a window or glazed door (decision 892).
@Generable(description: "A window covering proposed for one window or glazed door")
public struct CoveringProposalWire: Sendable, Equatable {
    @Guide(description: "The ID of the window or glazed door, as listed in the room")
    public var openingID: String
    @Guide(
        description: "The covering type, or none to leave the opening bare",
        .anyOf(CoveringType.allCases.map(\.rawValue)))
    public var type: String
    @Guide(
        description:
            "How it is mounted: inside, outside, or onDoor (glazed doors only); omit or leave empty if unset"
    )
    public var mount: String?
    @Guide(
        description:
            "How much light it lets through: sheer, lightFiltering, roomDarkening, or blackout; "
            + "omit or leave empty if unset"
    )
    public var opacity: String?
    @Guide(
        description:
            "Plain words for the material or fabric, such as \"linen\" or \"basswood\"; "
            + "omit or leave empty if unset"
    )
    public var material: String?
    @Guide(description: "The color as #RRGGBB; omit or leave empty if unset")
    public var colorHex: String?
    @Guide(
        description:
            "A short plain-words description in American English, such as "
            + "\"warm white linen drapery, floor length\"; omit or leave empty if unset"
    )
    public var description: String?
    @Guide(description: "For drapery only: sill, apron, or floor; omit or leave empty for any other type")
    public var length: String?

    public init(
        openingID: String,
        type: String,
        mount: String? = nil,
        opacity: String? = nil,
        material: String? = nil,
        colorHex: String? = nil,
        description: String? = nil,
        length: String? = nil
    ) {
        self.openingID = openingID
        self.type = type
        self.mount = mount
        self.opacity = opacity
        self.material = material
        self.colorHex = colorHex
        self.description = description
        self.length = length
    }
}

/// A complete room layout with proposed window coverings, asked when the designer request includes coverings
/// (decision 892).
@Generable(description: "A complete furniture layout and window coverings for one room")
public struct LayoutProposalWithCoverings: Sendable, Equatable {
    @Guide(description: "The zones the layout is organized into")
    public var zones: [ProposedZone]
    @Guide(description: "Every item placed in the room")
    public var items: [ProposedItem]
    @Guide(description: "A short name for the style, such as \"warm minimal\"")
    public var styleName: String
    @Guide(description: "Three colors: one dominant, one secondary and one accent", .count(3))
    public var palette: [ProposedColor]
    @Guide(description: "The main materials, one or two words each")
    public var materials: [String]
    @Guide(description: "Three lighting notes, in this order: ambient, task, accent", .count(3))
    public var lightingNotes: [String]
    @Guide(description: "Two or three sentences on why the layout works")
    public var rationale: String
    @Guide(description: "Window coverings proposed for the room's windows and glazed doors")
    public var coverings: [CoveringProposalWire]

    public init(
        zones: [ProposedZone],
        items: [ProposedItem],
        styleName: String,
        palette: [ProposedColor],
        materials: [String],
        lightingNotes: [String],
        rationale: String,
        coverings: [CoveringProposalWire]
    ) {
        self.zones = zones
        self.items = items
        self.styleName = styleName
        self.palette = palette
        self.materials = materials
        self.lightingNotes = lightingNotes
        self.rationale = rationale
        self.coverings = coverings
    }

    /// The furniture layout proposal without coverings.
    public var layoutProposal: LayoutProposal {
        LayoutProposal(
            zones: zones, items: items, styleName: styleName, palette: palette, materials: materials,
            lightingNotes: lightingNotes, rationale: rationale)
    }

    /// Converts the furniture layout and window coverings for `room`, dropping invalid coverings with notes.
    public func converted(for room: Room, brief: DesignBrief, provenance: LayoutProvenance) -> ConvertedLayout {
        var result = layoutProposal.converted(for: room, brief: brief, provenance: provenance)
        let converted = CoveringConversion.convert(coverings, for: room)
        result.issues += converted.issues
        result.layout = converted.coverings.applying(to: result.layout)
        return result
    }
}

/// A design intent with proposed window coverings, asked on the intent path when the designer request includes
/// coverings (decision 892).
@Generable(description: "A design intent and window coverings for one room, never coordinates")
public struct IntentProposalWithCoverings: Sendable, Equatable {
    @Guide(description: "The zones the design is organized into")
    public var zones: [ProposedZoneIntent]
    @Guide(description: "Every item the design should hold, with the sizes it may take")
    public var items: [ProposedItemIntent]
    @Guide(description: "How the items relate to each other and to the room")
    public var relations: [ProposedRelation]
    @Guide(description: "A short name for the style, such as \"warm minimal\"")
    public var styleName: String
    @Guide(description: "Two or three sentences on why the design works")
    public var rationale: String
    @Guide(description: "Window coverings proposed for the room's windows and glazed doors")
    public var coverings: [CoveringProposalWire]

    public init(
        zones: [ProposedZoneIntent],
        items: [ProposedItemIntent],
        relations: [ProposedRelation],
        styleName: String,
        rationale: String,
        coverings: [CoveringProposalWire]
    ) {
        self.zones = zones
        self.items = items
        self.relations = relations
        self.styleName = styleName
        self.rationale = rationale
        self.coverings = coverings
    }

    /// The intent proposal without coverings.
    public var intentProposal: IntentProposal {
        IntentProposal(
            zones: zones, items: items, relations: relations, styleName: styleName, rationale: rationale)
    }

    func convertedWithCoverings(for room: Room, brief: DesignBrief) -> (
        converted: ConvertedIntent, coverings: ConvertedCoverings, issues: [ValidationIssue]
    ) {
        let converted = intentProposal.converted(for: room, brief: brief)
        let result = CoveringConversion.convert(coverings, for: room)
        return (converted, result.coverings, result.issues)
    }
}

/// Validated coverings converted from a model's proposal, ready to attach to a `Layout` (decision 892).
public struct ConvertedCoverings: Sendable, Equatable {
    public var entries: [OpeningCovering]

    public init(entries: [OpeningCovering] = []) {
        self.entries = entries
    }

    /// Returns `layout` with `proposedCoverings` set and `schemaVersion` raised when `entries` is non-empty.
    func applying(to layout: Layout) -> Layout {
        guard !entries.isEmpty else { return layout }
        var updated = layout
        updated.proposedCoverings = entries
        updated.schemaVersion = updated.lowestSchemaVersion
        return updated
    }
}

/// Validates and converts `CoveringProposalWire` items into `OpeningCovering` entries with `source: .designer`.
enum CoveringConversion {
    static func convert(
        _ proposals: [CoveringProposalWire], for room: Room
    ) -> (coverings: ConvertedCoverings, issues: [ValidationIssue]) {
        let openingOrder = Dictionary(
            room.openings.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var accepted: [(order: Int, covering: OpeningCovering)] = []
        var issues: [ValidationIssue] = []

        for (index, proposed) in proposals.enumerated() {
            let path = "/coverings/\(index)"
            guard let order = openingOrder[proposed.openingID] else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/openingID",
                        problem: "names unknown opening '\(proposed.openingID)'; the covering was dropped"))
                continue
            }
            let opening = room.openings[order]
            guard opening.canTakeCovering else {
                let why =
                    opening.isDoor
                    ? "a \(opening.kind.rawValue) not marked as having glass" : "a \(opening.kind.rawValue)"
                issues.append(
                    ValidationIssue(
                        path: "\(path)/openingID",
                        problem:
                            "names '\(proposed.openingID)', \(why), which takes no covering; "
                            + "the covering was dropped"))
                continue
            }
            guard !seen.contains(proposed.openingID) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/openingID",
                        problem: "lists opening '\(proposed.openingID)' again; the covering was dropped"))
                continue
            }
            guard let type = CoveringType(rawValue: proposed.type) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/type",
                        problem: "is '\(proposed.type)', not a known covering type; the covering was dropped"))
                continue
            }
            guard let covering = convertFields(proposed, type: type, opening: opening, at: path, into: &issues) else {
                continue
            }
            seen.insert(proposed.openingID)
            accepted.append((order, OpeningCovering(openingID: proposed.openingID, covering: covering)))
        }

        let sorted = accepted.sorted { $0.order < $1.order }.map(\.covering)
        return (ConvertedCoverings(entries: sorted), issues)
    }

    private static func convertFields(
        _ proposed: CoveringProposalWire, type: CoveringType, opening: Opening, at path: String,
        into issues: inout [ValidationIssue]
    ) -> WindowCovering? {
        let mount: CoveringMount?
        if let rawMount = cleaned(proposed.mount) {
            guard let parsed = CoveringMount(rawValue: rawMount) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/mount",
                        problem: "is '\(rawMount)', not a known mount; the covering was dropped"))
                return nil
            }
            if parsed == .onDoor && !opening.isDoor {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/mount",
                        problem:
                            "is onDoor, but '\(proposed.openingID)' is a \(opening.kind.rawValue); "
                            + "the covering was dropped"))
                return nil
            }
            mount = parsed
        } else {
            mount = nil
        }

        let opacity: CoveringOpacity?
        if let rawOpacity = cleaned(proposed.opacity) {
            guard let parsed = CoveringOpacity(rawValue: rawOpacity) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/opacity",
                        problem: "is '\(rawOpacity)', not a known opacity; the covering was dropped"))
                return nil
            }
            opacity = parsed
        } else {
            opacity = nil
        }

        let material: String?
        if let rawMaterial = cleaned(proposed.material) {
            guard rawMaterial.count <= WindowCovering.maximumMaterialLength else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/material",
                        problem:
                            "is \(rawMaterial.count) characters, more than "
                            + "\(WindowCovering.maximumMaterialLength); the covering was dropped"))
                return nil
            }
            material = rawMaterial
        } else {
            material = nil
        }

        let color: LabColor?
        if let rawHex = cleaned(proposed.colorHex) {
            guard let parsed = LabColor(srgbHex: rawHex) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/colorHex",
                        problem: "is '\(rawHex)', not a #RRGGBB color; the covering was dropped"))
                return nil
            }
            color = parsed
        } else {
            color = nil
        }

        let description: String?
        if let rawDescription = cleaned(proposed.description) {
            guard rawDescription.count <= WindowCovering.maximumDescriptionLength else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/description",
                        problem:
                            "is \(rawDescription.count) characters, more than "
                            + "\(WindowCovering.maximumDescriptionLength); the covering was dropped"))
                return nil
            }
            description = rawDescription
        } else {
            description = nil
        }

        let length: DraperyLength?
        if let rawLength = cleaned(proposed.length) {
            guard let parsed = DraperyLength(rawValue: rawLength) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/length",
                        problem: "is '\(rawLength)', not a known drapery length; the covering was dropped"))
                return nil
            }
            guard type == .drapery else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/length",
                        problem:
                            "is set on a \(type.rawValue); only a drapery has a length; "
                            + "the covering was dropped"))
                return nil
            }
            length = parsed
        } else {
            length = nil
        }

        return WindowCovering(
            type: type, mount: mount, opacity: opacity, material: material, color: color,
            description: description, length: length, source: .designer)
    }

    private static func cleaned(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
