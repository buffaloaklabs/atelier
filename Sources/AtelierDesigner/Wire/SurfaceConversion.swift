import AtelierCore
import Foundation
import FoundationModels

// The wall and floor finishes a designer may propose when asked (decision 1267): the wire types, the answers that carry
// them, and their conversion. Nothing here is trusted until `SurfaceConversion.convert(_:for:)` has checked it. A
// property that is an object of its own has no guide: the schema writes one as a `$ref`, beside which a strict validator
// may refuse a description, so the object's type carries the words.

/// A floor's proposed finish.
@Generable(description: "A finish proposed for the floor")
public struct FinishProposalWire: Sendable, Equatable {
    @Guide(description: "What the floor is finished in", .anyOf(SurfaceKind.allCases.map(\.rawValue)))
    public var kind: String
    @Guide(description: "The color as #RRGGBB; empty to leave the floor as it is")
    public var colorHex: String
    @Guide(
        description:
            "A few plain words in American English, such as \"warm oak\", never a brand or a product; "
            + "omit or leave empty if unset"
    )
    public var name: String?
}

/// One wall's proposed finish.
@Generable(description: "A finish proposed for one whole wall")
public struct WallFinishProposalWire: Sendable, Equatable {
    @Guide(description: "The ID of the wall, as listed in the room")
    public var wallID: String
    @Guide(description: "What the wall is finished in", .anyOf(SurfaceKind.allCases.map(\.rawValue)))
    public var kind: String
    @Guide(description: "The color as #RRGGBB")
    public var colorHex: String
    @Guide(
        description:
            "A few plain words in American English, such as \"soft sage\", never a brand or a product; "
            + "omit or leave empty if unset"
    )
    public var name: String?
}

/// The finishes proposed for a room's floor and walls.
@Generable(description: "Finishes proposed for the room's floor and walls; what is left out stays as it is")
public struct SurfaceProposalWire: Sendable, Equatable {
    public var floor: FinishProposalWire?
    @Guide(description: "One entry for each wall to change; empty to leave every wall as it is")
    public var walls: [WallFinishProposalWire]
}

// MARK: Answers

/// A complete room layout with proposed wall and floor finishes, asked when the designer request includes finishes. A
/// type of its own, so the schema of a request that asks for none stays what it was (decisions 892 and 1267).
@Generable(description: "A complete furniture layout and wall and floor finishes for one room")
public struct LayoutProposalWithSurfaces: Sendable, Equatable {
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
    public var finishes: SurfaceProposalWire
}

/// `LayoutProposalWithCoverings` with wall and floor finishes too.
@Generable(description: "A complete furniture layout, window coverings and wall and floor finishes for one room")
public struct LayoutProposalWithCoveringsAndSurfaces: Sendable, Equatable {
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
    public var finishes: SurfaceProposalWire
}

/// A design intent with proposed wall and floor finishes, asked on the intent path when the designer request includes
/// finishes.
@Generable(description: "A design intent and wall and floor finishes for one room, never coordinates")
public struct IntentProposalWithSurfaces: Sendable, Equatable {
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
    public var finishes: SurfaceProposalWire
}

/// `IntentProposalWithCoverings` with wall and floor finishes too.
@Generable(description: "A design intent, window coverings and wall and floor finishes for one room, never coordinates")
public struct IntentProposalWithCoveringsAndSurfaces: Sendable, Equatable {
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
    public var finishes: SurfaceProposalWire
}

/// What a model's answer proposes besides furniture: `nil` for what the call did not ask for.
protocol RoomProposals: Generable {
    var coveringProposals: [CoveringProposalWire]? { get }
    var finishProposals: SurfaceProposalWire? { get }
}

extension RoomProposals {
    var coveringProposals: [CoveringProposalWire]? { nil }
    var finishProposals: SurfaceProposalWire? { nil }

    /// The proposals converted for `room`, `nil` for what was not asked, with one issue per value dropped.
    func convertedProposals(for room: Room) -> (
        coverings: ConvertedCoverings?, finishes: ConvertedFinishes?, issues: [ValidationIssue]
    ) {
        let coverings = coveringProposals.map { CoveringConversion.convert($0, for: room) }
        let finishes = finishProposals.map { SurfaceConversion.convert($0, for: room) }
        return (coverings?.coverings, finishes?.finishes, (coverings?.issues ?? []) + (finishes?.issues ?? []))
    }
}

/// An answer on the direct path: a furniture layout and whatever else was asked for.
protocol LayoutAnswer: RoomProposals {
    var layoutProposal: LayoutProposal { get }
}

extension LayoutAnswer {
    /// The furniture converted as `LayoutProposal.converted(for:brief:provenance:)` converts it, with the coverings and
    /// finishes that hold up.
    func convertedLayout(for room: Room, brief: DesignBrief, provenance: LayoutProvenance) -> ConvertedLayout {
        var result = layoutProposal.converted(for: room, brief: brief, provenance: provenance)
        let proposals = convertedProposals(for: room)
        result.issues += proposals.issues
        result.layout = proposals.coverings?.applying(to: result.layout) ?? result.layout
        result.layout = proposals.finishes?.applying(to: result.layout) ?? result.layout
        return result
    }
}

/// An answer on the intent path: a design intent and whatever else was asked for.
protocol IntentAnswer: RoomProposals {
    var intentProposal: IntentProposal { get }
}

extension LayoutProposal: LayoutAnswer {
    var layoutProposal: LayoutProposal { self }
}

extension LayoutProposalWithCoverings: LayoutAnswer {
    var coveringProposals: [CoveringProposalWire]? { coverings }
}

extension LayoutProposalWithSurfaces: LayoutAnswer {
    var layoutProposal: LayoutProposal {
        LayoutProposal(
            zones: zones, items: items, styleName: styleName, palette: palette, materials: materials,
            lightingNotes: lightingNotes, rationale: rationale)
    }
    var finishProposals: SurfaceProposalWire? { finishes }
}

extension LayoutProposalWithCoveringsAndSurfaces: LayoutAnswer {
    var layoutProposal: LayoutProposal {
        LayoutProposal(
            zones: zones, items: items, styleName: styleName, palette: palette, materials: materials,
            lightingNotes: lightingNotes, rationale: rationale)
    }
    var coveringProposals: [CoveringProposalWire]? { coverings }
    var finishProposals: SurfaceProposalWire? { finishes }
}

extension IntentProposal: IntentAnswer {
    var intentProposal: IntentProposal { self }
}

extension IntentProposalWithCoverings: IntentAnswer {
    var coveringProposals: [CoveringProposalWire]? { coverings }
}

extension IntentProposalWithSurfaces: IntentAnswer {
    var intentProposal: IntentProposal {
        IntentProposal(zones: zones, items: items, relations: relations, styleName: styleName, rationale: rationale)
    }
    var finishProposals: SurfaceProposalWire? { finishes }
}

extension IntentProposalWithCoveringsAndSurfaces: IntentAnswer {
    var intentProposal: IntentProposal {
        IntentProposal(zones: zones, items: items, relations: relations, styleName: styleName, rationale: rationale)
    }
    var coveringProposals: [CoveringProposalWire]? { coverings }
    var finishProposals: SurfaceProposalWire? { finishes }
}

// MARK: Conversion

/// Finishes converted from a model's proposal, ready to attach to a `Layout`: every one the designer's, with a color
/// and no image (decision 1267).
public struct ConvertedFinishes: Sendable, Equatable {
    /// `nil` when nothing was kept.
    public var surfaces: RoomSurfaces?

    public init(surfaces: RoomSurfaces? = nil) {
        self.surfaces = surfaces
    }

    /// `layout` with these as its proposed finishes, at the lowest version that holds it; unchanged when there are none.
    func applying(to layout: Layout) -> Layout {
        guard let surfaces, !surfaces.isEmpty else { return layout }
        var updated = layout
        updated.proposedSurfaces = surfaces
        updated.schemaVersion = updated.lowestSchemaVersion
        return updated
    }
}

/// Checks a `SurfaceProposalWire` against a room and converts what holds up, with `source: .designer`.
enum SurfaceConversion {
    /// How many finishes the walls may be given between them: one for most walls and one accent.
    static let maximumDistinctWallFinishes = 2
    /// A proposed color closer than this (ΔE₀₀) to that of the room's finish of the same kind is the room's.
    static let sameAsRoomDeltaE = 1.0

    private static let dropped = "the finish was dropped"

    /// The finishes of `proposal` that hold up in `room` (validated), and one issue under `/finishes` per finish
    /// dropped: an unknown kind, a color that is not `#RRGGBB`, a name longer than `SurfaceFinish.maximumTextLength`,
    /// an unknown wall, a wall listed again after an entry that could be read, a finish the surface already has, and a
    /// wall finish beyond the first `maximumDistinctWallFinishes`. A floor with an empty color is one left as it is.
    ///
    /// When what is kept covers every wall, the finish most walls have (the first in wall order, when tied) becomes
    /// `walls` and the rest are walls of their own; otherwise each wall is listed, in wall order.
    static func convert(
        _ proposal: SurfaceProposalWire, for room: Room
    ) -> (finishes: ConvertedFinishes, issues: [ValidationIssue]) {
        var issues: [ValidationIssue] = []
        var surfaces = RoomSurfaces()

        // A strict schema makes the model send a floor even when it proposes none, so an empty color means none.
        if let floor = proposal.floor, !floor.colorHex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let path = "/finishes/floor"
            if let finish = finish(
                kind: floor.kind, colorHex: floor.colorHex, name: floor.name, at: path, into: &issues)
            {
                if isSame(finish, as: room.surfaces?.floor) {
                    issues.append(ValidationIssue(path: path, problem: "is the finish the floor has; \(dropped)"))
                } else {
                    surfaces.floor = finish
                }
            }
        }

        let wallIDs = Set(room.walls.map(\.id))
        var read = Set<String>()
        var distinct: [SurfaceFinish] = []
        var kept: [String: SurfaceFinish] = [:]
        for (index, wall) in proposal.walls.enumerated() {
            let path = "/finishes/walls/\(index)"
            guard wallIDs.contains(wall.wallID) else {
                issues.append(
                    ValidationIssue(
                        path: "\(path)/wallID", problem: "names unknown wall '\(wall.wallID)'; \(dropped)"))
                continue
            }
            guard !read.contains(wall.wallID) else {
                issues.append(
                    ValidationIssue(path: "\(path)/wallID", problem: "lists wall '\(wall.wallID)' again; \(dropped)"))
                continue
            }
            guard
                let finish = finish(
                    kind: wall.kind, colorHex: wall.colorHex, name: wall.name, at: path, into: &issues)
            else { continue }
            read.insert(wall.wallID)
            guard !isSame(finish, as: room.surfaces?.finish(ofWall: wall.wallID)) else {
                issues.append(
                    ValidationIssue(path: path, problem: "is the finish '\(wall.wallID)' has; \(dropped)"))
                continue
            }
            if !distinct.contains(finish) {
                guard distinct.count < maximumDistinctWallFinishes else {
                    issues.append(
                        ValidationIssue(
                            path: path,
                            problem: "is one more than the \(maximumDistinctWallFinishes) different finishes the "
                                + "walls may have; \(dropped)"))
                    continue
                }
                distinct.append(finish)
            }
            kept[wall.wallID] = finish
        }

        let entries = room.walls.compactMap { wall in
            kept[wall.id].map { WallFinish(wallID: wall.id, finish: $0) }
        }
        surfaces.wallFinishes = entries
        if entries.count == room.walls.count, var most = entries.first?.finish {
            func count(_ finish: SurfaceFinish) -> Int { entries.count { $0.finish == finish } }
            for finish in distinct where count(finish) > count(most) { most = finish }
            surfaces.walls = most
            surfaces.wallFinishes = entries.filter { $0.finish != most }
        }
        return (ConvertedFinishes(surfaces: surfaces.isEmpty ? nil : surfaces), issues)
    }

    /// One finish's fields read, or `nil` with an issue.
    private static func finish(
        kind rawKind: String, colorHex: String, name rawName: String?, at path: String,
        into issues: inout [ValidationIssue]
    ) -> SurfaceFinish? {
        guard let kind = SurfaceKind(rawValue: rawKind) else {
            issues.append(
                ValidationIssue(path: "\(path)/kind", problem: "is '\(rawKind)', not a known kind; \(dropped)"))
            return nil
        }
        guard let color = LabColor(srgbHex: colorHex.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            issues.append(
                ValidationIssue(
                    path: "\(path)/colorHex", problem: "is '\(colorHex)', not a #RRGGBB color; \(dropped)"))
            return nil
        }
        // A model's text, which the studio shows and a later prompt may quote: one line, without control characters.
        let name = QuotedName.clean(rawName ?? "", maximumLength: .max, dropping: [])
        guard name.count <= SurfaceFinish.maximumTextLength else {
            issues.append(
                ValidationIssue(
                    path: "\(path)/name",
                    problem: "is \(name.count) characters, more than \(SurfaceFinish.maximumTextLength); \(dropped)"))
            return nil
        }
        return SurfaceFinish(kind: kind, color: color, name: name.isEmpty ? nil : name, source: .designer)
    }

    /// Whether `finish` would leave a surface finished in `existing` looking as it does: the same kind and, to the eye,
    /// the same color. An existing finish that records no color, or whose image covers it, is never the same.
    private static func isSame(_ finish: SurfaceFinish, as existing: SurfaceFinish?) -> Bool {
        guard let existing, existing.kind == finish.kind, existing.image == nil, let color = finish.color,
            let existingColor = existing.color
        else { return false }
        return color.deltaE2000(existingColor) < sameAsRoomDeltaE
    }
}
