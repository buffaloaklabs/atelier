import AtelierCore
import Foundation

/// A proposal converted into a `Layout`, with everything the conversion rejected or changed.
public struct ConvertedLayout: Sendable, Equatable {
    /// Valid for the room it was converted for: `layout.validated(in: room)` succeeds.
    public var layout: Layout
    /// One issue per rejected or corrected value. Paths are JSON Pointers into the proposal, such as `/items/2/kind`,
    /// except `/keptItems/…`, which points into the brief.
    public var issues: [ValidationIssue]
    /// The IDs, as the model wrote them, of proposed items that were left out of the layout.
    public var droppedItemIDs: [String]

    public init(layout: Layout, issues: [ValidationIssue], droppedItemIDs: [String]) {
        self.layout = layout
        self.issues = issues
        self.droppedItemIDs = droppedItemIDs
    }
}

extension LayoutProposal {
    /// The sizes, in meters, a proposed item's width, depth and height may take. A kind whose typical size goes
    /// thinner than the lower bound (a rug's height, a TV's depth) may go as thin as its typical minimum.
    public static let sizeLimits: ClosedRange<Double> = 0.05...6.0

    /// This proposal as a layout for `room`, which must already be validated.
    ///
    /// Nothing the model returned is trusted. An item is dropped when it has an unknown kind or mount, a non-finite
    /// number, a width, depth or height outside its size limits (`sizeLimits`, with the lower bound lowered to the
    /// kind's typical minimum for thin kinds), an elevation below 0 or above the ceiling, or a
    /// center more than the largest item's side outside the room (decision 1682). A duplicate or empty item
    /// ID is replaced; a zone ID or focal point that names nothing is cleared; a zone with an unknown purpose or a
    /// duplicate ID is dropped; a palette that is not one valid color per role leaves the style out. Each of these
    /// records an issue and the rest of the layout is kept. Yaw is normalized into [0, 360).
    ///
    /// The brief's kept items come first, unmoved, locked and placed by `user`. A kept item repeating an earlier kept
    /// item's ID is left out with an issue, and a proposed item with a kept item's ID is dropped. A kept item the model
    /// was told of only by `ClosetItemsNote` comes last instead, at its pose and in no zone, and a focal point naming it
    /// names an unknown item; a proposed item centered where such an item could stand is dropped as outside the room
    /// (decision 1317).
    public func converted(for room: Room, brief: DesignBrief, provenance: LayoutProvenance) -> ConvertedLayout {
        var conversion = Conversion(proposal: self, room: room, brief: brief)
        return conversion.run(provenance: provenance)
    }
}

/// The state of one conversion, so each step can record issues as it goes.
private struct Conversion {
    let proposal: LayoutProposal
    let room: Room
    let brief: DesignBrief
    var issues: [ValidationIssue] = []
    var droppedItemIDs: [String] = []

    init(proposal: LayoutProposal, room: Room, brief: DesignBrief) {
        self.proposal = proposal
        self.room = room
        self.brief = brief
    }

    mutating func run(provenance: LayoutProvenance) -> ConvertedLayout {
        var zones = convertZones()
        let zoneIDs = Set(zones.map(\.zone.id))
        let kept = ClosetItemsNote.shown(keptItems(zoneIDs: zoneIDs), in: room)
        let items = kept.items + convertItems(zoneIDs: zoneIDs)
        let itemIDs = Set(items.map(\.id))
        for index in zones.indices {
            zones[index].zone.focalPoint = focalPoint(of: zones[index].source, itemIDs: itemIDs)
        }
        let layout = Layout(
            id: "proposal",
            roomID: room.id,
            name: proposal.styleName.isEmpty ? "Proposed layout" : proposal.styleName,
            items: items + kept.closetItems,
            zones: zones.map(\.zone),
            style: style(),
            rationale: proposal.rationale.isEmpty ? nil : proposal.rationale,
            provenance: provenance)
        return ConvertedLayout(layout: layout, issues: issues, droppedItemIDs: droppedItemIDs)
    }

    private mutating func issue(_ path: String, _ problem: String) {
        issues.append(ValidationIssue(path: path, problem: problem))
    }

    // MARK: Zones

    /// Zones with a known purpose and a unique ID; focal points are resolved once the items are known.
    private mutating func convertZones() -> [(zone: Zone, source: Int)] {
        var result: [(zone: Zone, source: Int)] = []
        var seen = Set<String>()
        for (index, proposed) in proposal.zones.enumerated() {
            let path = "/zones/\(index)"
            guard isIdentifier(proposed.id) else {
                issue("\(path)/id", "is '\(proposed.id)', not an ID; the zone was dropped")
                continue
            }
            guard let purpose = ZonePurpose(rawValue: proposed.purpose) else {
                issue("\(path)/purpose", "is '\(proposed.purpose)', not a known zone purpose; the zone was dropped")
                continue
            }
            guard seen.insert(proposed.id).inserted else {
                issue("\(path)/id", "duplicates zone '\(proposed.id)'; the zone was dropped")
                continue
            }
            result.append((Zone(id: proposed.id, purpose: purpose), index))
        }
        return result
    }

    private mutating func focalPoint(of index: Int, itemIDs: Set<String>) -> FocalPoint? {
        let proposed = proposal.zones[index]
        let path = "/zones/\(index)"
        let id = proposed.focalID
        switch proposed.focalKind {
        case "none":
            return nil
        case "item":
            if itemIDs.contains(id) { return .item(id: id) }
            issue("\(path)/focalID", "names unknown item '\(id)'; the focal point was cleared")
        case "opening":
            if room.opening(id) != nil { return .opening(id: id) }
            issue("\(path)/focalID", "names unknown opening '\(id)'; the focal point was cleared")
        case "feature":
            if room.fixedFeature(id) != nil { return .feature(id: id) }
            issue("\(path)/focalID", "names unknown fixed feature '\(id)'; the focal point was cleared")
        case "wallPoint":
            guard let wall = room.wall(id) else {
                issue("\(path)/focalID", "names unknown wall '\(id)'; the focal point was cleared")
                return nil
            }
            let offset = proposed.focalOffset
            if offset.isFinite && offset >= 0 && offset <= wall.length { return .wallPoint(wallID: id, offset: offset) }
            issue(
                "\(path)/focalOffset",
                "is \(offset), outside wall '\(id)' (0 to \(format(wall.length)) m); the focal point was cleared")
        default:
            issue(
                "\(path)/focalKind", "is '\(proposed.focalKind)', not a known focal kind; the focal point was cleared")
        }
        return nil
    }

    // MARK: Items

    /// The brief's kept items, unmoved but forced locked and placed by `user`. A repeated ID keeps the first item. A
    /// zone ID naming no proposed zone is resolved to the one proposed zone whose ID differs from it only by the
    /// `zone-` prefix (a kept item's `conversation` proposed as `zone-conversation`, or the reverse), and otherwise
    /// cleared; either records an issue.
    private mutating func keptItems(zoneIDs: Set<String>) -> [PlacedItem] {
        var seen = Set<String>()
        var result: [PlacedItem] = []
        for (index, item) in brief.keptItems.enumerated() {
            guard seen.insert(item.id).inserted else {
                issue("/keptItems/\(index)/id", "duplicates kept item '\(item.id)'; only the first was kept")
                continue
            }
            var kept = item
            kept.locked = true
            kept.placedBy = .user
            if ClosetItemsNote.isSetApart(item, in: room) {
                kept.zoneID = nil
            } else if let zoneID = item.zoneID, !zoneIDs.contains(zoneID) {
                if let resolved = ZonePrefix.variant(of: zoneID, in: zoneIDs) {
                    issue(
                        "/keptItems/\(index)/zoneID",
                        "names zone '\(zoneID)', which the proposal calls '\(resolved)'; it was assigned to that zone")
                    kept.zoneID = resolved
                } else {
                    issue(
                        "/keptItems/\(index)/zoneID", "names zone '\(zoneID)', which the proposal lacks; it was cleared"
                    )
                    kept.zoneID = nil
                }
            }
            result.append(kept)
        }
        return result
    }

    private mutating func convertItems(zoneIDs: Set<String>) -> [PlacedItem] {
        let keptIDs = Set(brief.keptItems.map(\.id))
        // Every ID some proposed item asked for: a replacement ID never takes one of these.
        var reserved = keptIDs.union(proposal.items.map(\.id))
        var claimed = keptIDs
        var result: [PlacedItem] = []
        for (index, proposed) in proposal.items.enumerated() {
            let path = "/items/\(index)"
            if keptIDs.contains(proposed.id) {
                issue(
                    "\(path)/id",
                    "is kept item '\(proposed.id)', which stays where the user put it; the item was dropped")
                droppedItemIDs.append(proposed.id)
                continue
            }
            guard var item = placedItem(from: proposed, at: path, zoneIDs: zoneIDs) else {
                droppedItemIDs.append(proposed.id)
                continue
            }
            // Past the walls, where the designer places nothing (decision 1317).
            guard !ClosetItemsNote.isSetApart(item, in: room) else {
                issue(
                    path, "is centered at \(PromptFormat.point(item.position)), outside the room; the item was dropped")
                droppedItemIDs.append(proposed.id)
                continue
            }
            if !isIdentifier(proposed.id) || claimed.contains(proposed.id) {
                let base = isIdentifier(proposed.id) ? proposed.id : item.kind.rawValue
                let first = isIdentifier(proposed.id) ? 2 : 1
                let replacement = (first...).lazy.map { "\(base)-\($0)" }.first { !reserved.contains($0) }!
                issue(
                    "\(path)/id",
                    isIdentifier(proposed.id)
                        ? "duplicates item '\(proposed.id)'; renamed '\(replacement)'"
                        : "is '\(proposed.id)', not an ID; renamed '\(replacement)'")
                item.id = replacement
                reserved.insert(replacement)
            }
            claimed.insert(item.id)
            result.append(item)
        }
        return result
    }

    /// The item, or nil after recording why it cannot be placed.
    private mutating func placedItem(from proposed: ProposedItem, at path: String, zoneIDs: Set<String>) -> PlacedItem?
    {
        guard let kind = FurnitureKind(rawValue: proposed.kind) else {
            issue("\(path)/kind", "is '\(proposed.kind)', not a known furniture kind; the item was dropped")
            return nil
        }
        guard let mount = Mount(rawValue: proposed.mount) else {
            issue("\(path)/mount", "is '\(proposed.mount)', not a known mount; the item was dropped")
            return nil
        }
        let typical = kind.typicalSize
        let dimensions = [
            ("width", proposed.width, typical.width), ("depth", proposed.depth, typical.depth),
            ("height", proposed.height, typical.height),
        ]
        for (name, value, typicalRange) in dimensions {
            let lower = min(LayoutProposal.sizeLimits.lowerBound, typicalRange.lowerBound)
            let limits = lower...LayoutProposal.sizeLimits.upperBound
            guard value.isFinite && limits.contains(value) else {
                issue(
                    "\(path)/\(name)",
                    "is \(value) m, outside \(format(limits.lowerBound)) to \(format(limits.upperBound)) m; "
                        + "the item was dropped")
                return nil
            }
        }
        for (name, value) in [("x", proposed.x), ("z", proposed.z), ("yawDegrees", proposed.yawDegrees)]
        where !value.isFinite {
            issue("\(path)/\(name)", "is not finite; the item was dropped")
            return nil
        }
        guard proposed.elevation.isFinite && proposed.elevation >= 0 && proposed.elevation <= room.ceilingHeight else {
            issue(
                "\(path)/elevation",
                "is \(proposed.elevation) m, outside 0 to the \(format(room.ceilingHeight)) m ceiling; "
                    + "the item was dropped")
            return nil
        }
        let position = Vec2(x: proposed.x, z: proposed.z)
        guard isNearTheRoom(position) else {
            issue(
                path,
                "is centered at \(PromptFormat.point(position)), more than "
                    + "\(format(LayoutProposal.sizeLimits.upperBound)) m outside the room; the item was dropped")
            return nil
        }
        var zoneID: String?
        if !["", "none"].contains(proposed.zoneID) {
            if zoneIDs.contains(proposed.zoneID) {
                zoneID = proposed.zoneID
            } else {
                issue("\(path)/zoneID", "names unknown zone '\(proposed.zoneID)'; it was cleared")
            }
        }
        return PlacedItem(
            id: proposed.id,
            kind: kind,
            name: proposed.name.isEmpty ? kind.rawValue : proposed.name,
            size: ItemSize(width: proposed.width, depth: proposed.depth, height: proposed.height),
            position: position,
            yawDegrees: Angle.normalized(proposed.yawDegrees),
            elevation: proposed.elevation,
            mount: mount,
            locked: false,
            placedBy: .designer,
            zoneID: zoneID,
            rationale: proposed.rationale.isEmpty ? nil : proposed.rationale)
    }

    /// Whether a point lies within the largest item's side of the room's bounding box. The clearance field's index spans
    /// every item, so one placed far away would exhaust memory before repair could move it (decision 1682).
    private func isNearTheRoom(_ point: Vec2) -> Bool {
        let reach = Vec2(x: LayoutProposal.sizeLimits.upperBound, z: LayoutProposal.sizeLimits.upperBound)
        let bounds = BoundingBox(enclosing: room.outline)
        return BoundingBox(min: bounds.min - reach, max: bounds.max + reach).contains(point)
    }

    // MARK: Style

    /// The style, or nil when the proposal names none or its palette is not one valid color per role.
    private mutating func style() -> StyleDirection? {
        if proposal.styleName.isEmpty && proposal.palette.isEmpty { return nil }
        var colors: [String: NamedColor] = [:]
        for (index, proposed) in proposal.palette.enumerated() {
            let path = "/palette/\(index)"
            let color = NamedColor(name: proposed.name, hex: proposed.hex)
            if !ProposedColor.roles.contains(proposed.role) {
                issue(
                    "\(path)/role", "is '\(proposed.role)', not dominant, secondary or accent; the style was left out")
                return nil
            } else if colors[proposed.role] != nil {
                issue("\(path)/role", "repeats the \(proposed.role) color; the style was left out")
                return nil
            } else if !color.hasValidHex {
                issue("\(path)/hex", "is '\(proposed.hex)', not a #RRGGBB color; the style was left out")
                return nil
            }
            colors[proposed.role] = color
        }
        guard let dominant = colors["dominant"], let secondary = colors["secondary"], let accent = colors["accent"]
        else {
            issue("/palette", "needs one dominant, one secondary and one accent color; the style was left out")
            return nil
        }
        let notes = proposal.lightingNotes
        return StyleDirection(
            name: proposal.styleName,
            palette: Palette(dominant: dominant, secondary: secondary, accent: accent),
            materials: proposal.materials,
            lightingLayers: LightingLayers(
                ambient: notes.count > 0 ? notes[0] : "", task: notes.count > 1 ? notes[1] : "",
                accent: notes.count > 2 ? notes[2...].joined(separator: " ") : ""))
    }
}

/// The prefix a model may put before a zone's purpose to make its ID, as the direct answer format's example once did.
enum ZonePrefix {
    static let prefix = "zone-"

    /// The ID in `zoneIDs` that differs from `zoneID` only by `prefix`, when there is exactly one.
    static func variant(of zoneID: String, in zoneIDs: Set<String>) -> String? {
        var candidates = [prefix + zoneID]
        if zoneID.hasPrefix(prefix) { candidates.append(String(zoneID.dropFirst(prefix.count))) }
        let matches = candidates.filter(zoneIDs.contains)
        return matches.count == 1 ? matches[0] : nil
    }
}

/// Whether `value` can be a contract ID: non-empty with no whitespace.
func isIdentifier(_ value: String) -> Bool {
    !value.isEmpty && !value.contains { $0.isWhitespace }
}

private func format(_ meters: Double) -> String {
    String(format: "%.2f", meters)
}
