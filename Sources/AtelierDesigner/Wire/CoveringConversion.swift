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
    @Guide(
        description:
            "To hang a drapery in front of this covering, on the room side, write drapery; omit or leave empty for "
            + "none. Only over a shade, blind or sheer, and only where the style's guidance calls for layering. "
            + "The next five fields describe that drapery")
    public var overType: String?
    @Guide(description: "The drapery over it: inside, outside, or onDoor; omit or leave empty if unset")
    public var overMount: String?
    @Guide(
        description:
            "The drapery over it: sheer, lightFiltering, roomDarkening, or blackout; omit or leave empty if unset")
    public var overOpacity: String?
    @Guide(description: "The drapery over it: plain words for its fabric; omit or leave empty if unset")
    public var overMaterial: String?
    @Guide(description: "The drapery over it: the color as #RRGGBB; omit or leave empty if unset")
    public var overColorHex: String?
    @Guide(
        description:
            "The drapery over it: a short plain-words description in American English; omit or leave empty if unset")
    public var overDescription: String?
    @Guide(description: "The drapery over it: sill, apron, or floor; omit or leave empty if unset")
    public var overLength: String?

    public init(
        openingID: String,
        type: String,
        mount: String? = nil,
        opacity: String? = nil,
        material: String? = nil,
        colorHex: String? = nil,
        description: String? = nil,
        length: String? = nil,
        overType: String? = nil,
        overMount: String? = nil,
        overOpacity: String? = nil,
        overMaterial: String? = nil,
        overColorHex: String? = nil,
        overDescription: String? = nil,
        overLength: String? = nil
    ) {
        self.openingID = openingID
        self.type = type
        self.mount = mount
        self.opacity = opacity
        self.material = material
        self.colorHex = colorHex
        self.description = description
        self.length = length
        self.overType = overType
        self.overMount = overMount
        self.overOpacity = overOpacity
        self.overMaterial = overMaterial
        self.overColorHex = overColorHex
        self.overDescription = overDescription
        self.overLength = overLength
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
            let fields = Fields(
                mount: proposed.mount, opacity: proposed.opacity, material: proposed.material,
                colorHex: proposed.colorHex, description: proposed.description, length: proposed.length)
            guard
                let covering = convertFields(
                    fields, type: type, opening: opening, at: path, dropped: "the covering was dropped",
                    into: &issues)
            else {
                continue
            }
            seen.insert(proposed.openingID)
            // A drapery over it (decision 904): an invalid one is dropped with a note and the covering kept.
            var over: WindowCovering?
            if let rawOver = cleaned(proposed.overType) {
                let dropped = "the drapery over it was dropped"
                if rawOver != CoveringType.drapery.rawValue {
                    issues.append(
                        ValidationIssue(
                            path: "\(path)/overType",
                            problem: "is '\(rawOver)'; only a drapery goes over a covering; \(dropped)"))
                } else if type == .none {
                    issues.append(
                        ValidationIssue(
                            path: "\(path)/overType",
                            problem: "is set over a covering of type none, which has nothing to go over; \(dropped)"))
                } else {
                    over = convertFields(
                        Fields(
                            mount: proposed.overMount, opacity: proposed.overOpacity,
                            material: proposed.overMaterial, colorHex: proposed.overColorHex,
                            description: proposed.overDescription, length: proposed.overLength),
                        type: .drapery, opening: opening, at: "\(path)/over", dropped: dropped, into: &issues)
                }
            }
            accepted.append((order, OpeningCovering(openingID: proposed.openingID, covering: covering, over: over)))
        }

        let sorted = accepted.sorted { $0.order < $1.order }.map(\.covering)
        return (ConvertedCoverings(entries: sorted), issues)
    }

    /// One layer's fields as the wire gives them.
    private struct Fields {
        var mount: String?
        var opacity: String?
        var material: String?
        var colorHex: String?
        var description: String?
        var length: String?
    }

    private static func convertFields(
        _ proposed: Fields, type: CoveringType, opening: Opening, at path: String, dropped: String,
        into issues: inout [ValidationIssue]
    ) -> WindowCovering? {
        let mount: CoveringMount?
        if let rawMount = cleaned(proposed.mount) {
            guard let parsed = CoveringMount(rawValue: rawMount) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/mount",
                        problem: "is '\(rawMount)', not a known mount; \(dropped)"))
                return nil
            }
            if parsed == .onDoor && !opening.isDoor {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/mount",
                        problem:
                            "is onDoor, but '\(opening.id)' is a \(opening.kind.rawValue); "
                            + "\(dropped)"))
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
                        problem: "is '\(rawOpacity)', not a known opacity; \(dropped)"))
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
                            + "\(WindowCovering.maximumMaterialLength); \(dropped)"))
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
                        problem: "is '\(rawHex)', not a #RRGGBB color; \(dropped)"))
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
                            + "\(WindowCovering.maximumDescriptionLength); \(dropped)"))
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
                        problem: "is '\(rawLength)', not a known drapery length; \(dropped)"))
                return nil
            }
            guard type == .drapery else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/length",
                        problem:
                            "is set on a \(type.rawValue); only a drapery has a length; "
                            + "\(dropped)"))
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
