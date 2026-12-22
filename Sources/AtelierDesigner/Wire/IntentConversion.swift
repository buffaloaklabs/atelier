import AtelierCore
import Foundation

/// An intent proposal converted into a `DesignIntent`, with everything the conversion rejected.
public struct ConvertedIntent: Sendable, Equatable {
    /// The intent, which validates against the room and `keptItems` (`DesignIntent.validated(in:keptItems:)`) unless
    /// an issue at a path the conversion cannot drop anything for remains, which it never has for an intent built
    /// here.
    public var intent: DesignIntent
    /// The brief's kept items as the solver receives them: locked, placed by `user`, and each zone ID resolved to one
    /// of the intent's zones or cleared. Those `ClosetItemsNote` sets apart come last, in no zone; the intent validates
    /// against the others alone, and names none of them (decision 1317).
    public var keptItems: [PlacedItem]
    /// One issue per rejected or corrected value. Paths are JSON Pointers into the proposal, such as
    /// `/relations/2/kind`, except `/keptItems/…`, which points into the brief.
    public var issues: [ValidationIssue]
    /// The IDs, as the model wrote them, of proposed items that were left out of the intent.
    public var droppedItemIDs: [String]
    /// The indices, in the proposal's `relations`, of the relations left out of the intent, ascending.
    public var droppedRelations: [Int]

    public init(
        intent: DesignIntent,
        keptItems: [PlacedItem],
        issues: [ValidationIssue],
        droppedItemIDs: [String],
        droppedRelations: [Int]
    ) {
        self.intent = intent
        self.keptItems = keptItems
        self.issues = issues
        self.droppedItemIDs = droppedItemIDs
        self.droppedRelations = droppedRelations
    }
}

extension IntentProposal {
    /// This proposal as a design intent for `room`, which must already be validated.
    ///
    /// Nothing the model returned is trusted. A zone with an ID that is not one, an unknown purpose or a repeated ID is
    /// dropped, and a focal point naming nothing is cleared. An item is dropped when its ID is not one, repeats an
    /// earlier item's or is a kept item's, its kind or mount is unknown, a size bound is not finite, lies outside
    /// `LayoutProposal.sizeLimits` (with the lower bound lowered to the kind's typical minimum for thin kinds) or is
    /// above its maximum, or its zone names no zone (a zone ID differing from a proposed zone's only by the `zone-`
    /// prefix is resolved to it). A relation is dropped when its kind is unknown; when an item, target, rug, desk or
    /// wall it needs names nothing, or names a dropped item; when its side or legs is unknown; or when a distance it
    /// carries is negative, not finite or longer than the diagonal of the room's bounding box. A range with one bound,
    /// a zero minimum or a minimum above its maximum is left out, so the relation keeps its sense and takes the
    /// default preferences; `near` needs its maximum and `awayFrom` its minimum. Each records an issue.
    ///
    /// The brief's kept items come in as kept items, as the direct conversion treats them. One the model was told of only
    /// by `ClosetItemsNote` is an unknown item to a relation or focal point naming it, since the solver places nothing
    /// by it (decision 1317). The result then goes
    /// through `DesignIntent.validated(in:keptItems:)`, and each issue it still reports drops the relation or item it
    /// names, or clears the focal point or kept item's zone it names, rather than the whole intent, until the intent
    /// validates.
    public func converted(for room: Room, brief: DesignBrief) -> ConvertedIntent {
        var conversion = IntentConversion(proposal: self, room: room, brief: brief)
        return conversion.run()
    }
}

/// The state of one intent conversion, so each step can record issues as it goes.
private struct IntentConversion {
    let proposal: IntentProposal
    let room: Room
    let brief: DesignBrief
    /// The longest distance a relation may carry: the diagonal of the room's bounding box.
    let diagonal: Double
    var issues: [ValidationIssue] = []
    var droppedItemIDs: [String] = []
    var droppedRelations: [Int] = []

    init(proposal: IntentProposal, room: Room, brief: DesignBrief) {
        self.proposal = proposal
        self.room = room
        self.brief = brief
        let box = BoundingBox(enclosing: room.outline)
        diagonal = box.max.distance(to: box.min)
    }

    mutating func run() -> ConvertedIntent {
        var zones = convertZones()
        let zoneIDs = Set(zones.map(\.zone.id))
        let allKept = ClosetItemsNote.shown(keptItems(zoneIDs: zoneIDs), in: room)
        var kept = allKept.items
        var items = convertItems(zoneIDs: zoneIDs, keptIDs: Set((kept + allKept.closetItems).map(\.id)))
        let itemIDs = Set(kept.map(\.id) + items.map(\.item.id))
        for index in zones.indices {
            zones[index].zone.focalPoint = focalPoint(of: zones[index].source, itemIDs: itemIDs)
        }
        var relations = convertRelations(itemIDs: itemIDs)

        // Validation reports what the checks above cannot see (a seat its own zone faces, contradicting relations, a
        // corner whose walls do not meet); each issue drops what it names, until nothing is left to report.
        while true {
            let intent = assemble(zones: zones, items: items, relations: relations)
            let reported: [ValidationIssue]
            do {
                _ = try intent.validated(in: room, keptItems: kept)
                break
            } catch {
                reported = error.issues
            }
            var droppedItems = Set<Int>()
            var droppedRelationIndices = Set<Int>()
            var changed = false
            for issue in reported {
                let parts = issue.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                guard parts.count >= 2, let index = Int(parts[1]) else { continue }
                let rest = parts.dropFirst(2).joined(separator: "/")
                switch parts[0] {
                case "relationships" where relations.indices.contains(index):
                    if droppedRelationIndices.insert(index).inserted {
                        record(
                            "/relations/\(relations[index].source)\(Self.proposalField(ofRelation: rest))",
                            "\(issue.problem); the relation was dropped")
                    }
                case "items" where items.indices.contains(index):
                    if droppedItems.insert(index).inserted {
                        record(
                            "/items/\(items[index].source)\(Self.proposalField(ofItem: rest))",
                            "\(issue.problem); the item was dropped")
                    }
                case "zones" where zones.indices.contains(index) && rest.hasPrefix("focalPoint"):
                    if zones[index].zone.focalPoint != nil {
                        record("/zones/\(zones[index].source)/focalID", "\(issue.problem); the focal point was cleared")
                        zones[index].zone.focalPoint = nil
                        changed = true
                    }
                case "keptItems" where kept.indices.contains(index) && rest == "zoneID":
                    if kept[index].zoneID != nil {
                        record(issue.path, "\(issue.problem); it was cleared")
                        kept[index].zoneID = nil
                        changed = true
                    }
                default:
                    continue
                }
            }
            for index in droppedRelationIndices.sorted(by: >) {
                droppedRelations.append(relations[index].source)
                relations.remove(at: index)
                changed = true
            }
            var removedIDs = Set<String>()
            for index in droppedItems.sorted(by: >) {
                droppedItemIDs.append(proposal.items[items[index].source].id)
                removedIDs.insert(items[index].item.id)
                items.remove(at: index)
                changed = true
            }
            if !removedIDs.isEmpty { forget(removedIDs, zones: &zones, relations: &relations) }
            if !changed { break }
        }
        droppedRelations.sort()
        return ConvertedIntent(
            intent: assemble(zones: zones, items: items, relations: relations),
            keptItems: kept + allKept.closetItems, issues: issues, droppedItemIDs: droppedItemIDs,
            droppedRelations: droppedRelations)
    }

    /// The proposal's field, as a path suffix, for a field of a `Relationship` that validation named.
    static func proposalField(ofRelation field: String) -> String {
        let parts = field.split(separator: "/").map(String.init)
        guard let first = parts.first else { return "" }
        switch first {
        case "item", "target": return "/\(first)"
        case "items": return "/" + parts.joined(separator: "/")
        case "rug", "desk": return "/target"
        case "wallID": return "/walls/0"
        case "wallIDs": return "/walls"
        case "maxDistance": return "/maximum"
        case "minDistance": return "/minimum"
        case "distanceRange", "gapRange": return parts.count > 1 && parts[1] == "max" ? "/maximum" : "/minimum"
        default: return ""
        }
    }

    /// The proposal's field, as a path suffix, for a field of an `ItemIntent` that validation named.
    static func proposalField(ofItem field: String) -> String {
        let parts = field.split(separator: "/").map(String.init)
        guard let first = parts.first else { return "" }
        switch first {
        case "id", "zoneID": return "/\(first)"
        case "widthRange", "depthRange", "heightRange":
            let name = first.dropLast("Range".count).capitalized
            return parts.count > 1 && parts[1] == "max" ? "/maximum\(name)" : "/minimum\(name)"
        default: return ""
        }
    }

    private func assemble(
        zones: [(zone: ZoneIntent, source: Int)],
        items: [(item: ItemIntent, source: Int)],
        relations: [(relation: Relationship, source: Int)]
    ) -> DesignIntent {
        DesignIntent(
            zones: zones.map(\.zone), items: items.map(\.item), relationships: relations.map(\.relation),
            rationale: proposal.rationale)
    }

    private mutating func record(_ path: String, _ problem: String) {
        issues.append(ValidationIssue(path: path, problem: problem))
    }

    /// Drops the relations and clears the focal points that name one of `ids`, items dropped by validation.
    private mutating func forget(
        _ ids: Set<String>,
        zones: inout [(zone: ZoneIntent, source: Int)],
        relations: inout [(relation: Relationship, source: Int)]
    ) {
        for index in zones.indices {
            if case .item(let id)? = zones[index].zone.focalPoint, ids.contains(id) {
                record(
                    "/zones/\(zones[index].source)/focalID",
                    "names '\(id)', which was dropped; the focal point was cleared")
                zones[index].zone.focalPoint = nil
            }
        }
        relations.removeAll { relation, source in
            guard let id = relation.itemIDs.first(where: ids.contains) else { return false }
            record("/relations/\(source)", "names '\(id)', which was dropped; the relation was dropped")
            droppedRelations.append(source)
            return true
        }
    }

    // MARK: Zones

    private mutating func convertZones() -> [(zone: ZoneIntent, source: Int)] {
        var result: [(zone: ZoneIntent, source: Int)] = []
        var seen = Set<String>()
        for (index, proposed) in proposal.zones.enumerated() {
            let path = "/zones/\(index)"
            guard isIdentifier(proposed.id) else {
                record("\(path)/id", "is '\(proposed.id)', not an ID; the zone was dropped")
                continue
            }
            guard let purpose = ZonePurpose(rawValue: proposed.purpose) else {
                record("\(path)/purpose", "is '\(proposed.purpose)', not a known zone purpose; the zone was dropped")
                continue
            }
            guard seen.insert(proposed.id).inserted else {
                record("\(path)/id", "duplicates zone '\(proposed.id)'; the zone was dropped")
                continue
            }
            result.append((ZoneIntent(id: proposed.id, purpose: purpose), index))
        }
        return result
    }

    private mutating func focalPoint(of index: Int, itemIDs: Set<String>) -> FocalPoint? {
        let proposed = proposal.zones[index]
        let reference = reference(
            kind: proposed.focalKind, id: proposed.focalID, offset: proposed.focalOffset, itemIDs: itemIDs)
        switch reference {
        case .none:
            return nil
        case .resolved(let point):
            return point
        case .unresolved(let field, let problem):
            let name = field == "kind" ? "focalKind" : field == "offset" ? "focalOffset" : "focalID"
            record("/zones/\(index)/\(name)", "\(problem); the focal point was cleared")
            return nil
        }
    }

    /// What a proposed reference to part of the plan resolves to.
    private enum Reference {
        case none
        case resolved(FocalPoint)
        /// `field` is `kind`, `id` or `offset`.
        case unresolved(field: String, problem: String)
    }

    private func reference(kind: String, id: String, offset: Double, itemIDs: Set<String>) -> Reference {
        switch kind {
        case "none":
            return .none
        case "item":
            return itemIDs.contains(id) ? .resolved(.item(id: id)) : .unresolved(field: "id", problem: unknownItem(id))
        case "opening":
            return room.opening(id) != nil
                ? .resolved(.opening(id: id)) : .unresolved(field: "id", problem: "names unknown opening '\(id)'")
        case "feature":
            return room.fixedFeature(id) != nil
                ? .resolved(.feature(id: id)) : .unresolved(field: "id", problem: "names unknown fixed feature '\(id)'")
        case "wallPoint":
            guard let wall = room.wall(id) else {
                return .unresolved(field: "id", problem: "names unknown wall '\(id)'")
            }
            guard offset.isFinite && offset >= 0 && offset <= wall.length else {
                return .unresolved(
                    field: "offset", problem: "is \(offset), outside wall '\(id)' (0 to \(format(wall.length)) m)")
            }
            return .resolved(.wallPoint(wallID: id, offset: offset))
        default:
            return .unresolved(field: "kind", problem: "is '\(kind)', not a known kind of target")
        }
    }

    /// Why an item ID a reference names is not one of the intent's: the item was dropped, or no item has it.
    private func unknownItem(_ id: String) -> String {
        droppedItemIDs.contains(id) ? "names '\(id)', an item that was dropped" : "names unknown item '\(id)'"
    }

    // MARK: Items

    /// The brief's kept items, locked and placed by `user`; a repeated ID keeps the first, and a zone ID naming no
    /// proposed zone is resolved by the `zone-` prefix or cleared, each with an issue.
    private mutating func keptItems(zoneIDs: Set<String>) -> [PlacedItem] {
        var seen = Set<String>()
        var result: [PlacedItem] = []
        for (index, item) in brief.keptItems.enumerated() {
            guard seen.insert(item.id).inserted else {
                record("/keptItems/\(index)/id", "duplicates kept item '\(item.id)'; only the first was kept")
                continue
            }
            var kept = item
            kept.locked = true
            kept.placedBy = .user
            if ClosetItemsNote.isSetApart(item, in: room) {
                kept.zoneID = nil
            } else if let zoneID = item.zoneID, !zoneIDs.contains(zoneID) {
                if let resolved = ZonePrefix.variant(of: zoneID, in: zoneIDs) {
                    record(
                        "/keptItems/\(index)/zoneID",
                        "names zone '\(zoneID)', which the proposal calls '\(resolved)'; it was assigned to that zone")
                    kept.zoneID = resolved
                } else {
                    record(
                        "/keptItems/\(index)/zoneID", "names zone '\(zoneID)', which the proposal lacks; it was cleared"
                    )
                    kept.zoneID = nil
                }
            }
            result.append(kept)
        }
        return result
    }

    private mutating func convertItems(zoneIDs: Set<String>, keptIDs: Set<String>) -> [(item: ItemIntent, source: Int)]
    {
        var result: [(item: ItemIntent, source: Int)] = []
        var claimed = keptIDs
        for (index, proposed) in proposal.items.enumerated() {
            guard let item = itemIntent(from: proposed, at: "/items/\(index)", zoneIDs: zoneIDs, claimed: claimed)
            else {
                droppedItemIDs.append(proposed.id)
                continue
            }
            claimed.insert(item.id)
            result.append((item, index))
        }
        return result
    }

    /// The item, or nil after recording why it was dropped.
    private mutating func itemIntent(
        from proposed: ProposedItemIntent,
        at path: String,
        zoneIDs: Set<String>,
        claimed: Set<String>
    ) -> ItemIntent? {
        guard isIdentifier(proposed.id) else {
            record("\(path)/id", "is '\(proposed.id)', not an ID; the item was dropped")
            return nil
        }
        if brief.keptItems.contains(where: { $0.id == proposed.id }) {
            record(
                "\(path)/id", "is kept item '\(proposed.id)', which stays where the user put it; the item was dropped")
            return nil
        }
        guard !claimed.contains(proposed.id) else {
            record("\(path)/id", "duplicates item '\(proposed.id)'; the item was dropped")
            return nil
        }
        guard let kind = FurnitureKind(rawValue: proposed.kind), ProposedItemIntent.kinds.contains(kind.rawValue)
        else {
            let problem =
                proposed.kind == FurnitureKind.other.rawValue
                ? "a kind with no typical size" : "not a known furniture kind"
            record("\(path)/kind", "is '\(proposed.kind)', \(problem); the item was dropped")
            return nil
        }
        guard let mount = Mount(rawValue: proposed.mount) else {
            record("\(path)/mount", "is '\(proposed.mount)', not a known mount; the item was dropped")
            return nil
        }
        let typical = kind.typicalSize
        let dimensions = [
            ("Width", proposed.minimumWidth, proposed.maximumWidth, typical.width),
            ("Depth", proposed.minimumDepth, proposed.maximumDepth, typical.depth),
            ("Height", proposed.minimumHeight, proposed.maximumHeight, typical.height),
        ]
        var ranges: [LengthRange] = []
        for (name, minimum, maximum, typicalRange) in dimensions {
            let limits =
                min(
                    LayoutProposal.sizeLimits.lowerBound, typicalRange.lowerBound)...LayoutProposal.sizeLimits
                .upperBound
            for (bound, value) in [("minimum", minimum), ("maximum", maximum)]
            where !(value.isFinite && limits.contains(value)) {
                record(
                    "\(path)/\(bound)\(name)",
                    "is \(value) m, outside \(format(limits.lowerBound)) to \(format(limits.upperBound)) m; the item "
                        + "was dropped")
                return nil
            }
            guard minimum <= maximum else {
                record(
                    "\(path)/minimum\(name)",
                    "is \(format(minimum)) m, above the maximum of \(format(maximum)) m; the item was dropped")
                return nil
            }
            ranges.append(LengthRange(min: minimum, max: maximum))
        }
        var zoneID = proposed.zoneID
        if !zoneIDs.contains(zoneID) {
            guard let resolved = ZonePrefix.variant(of: zoneID, in: zoneIDs) else {
                record("\(path)/zoneID", "names unknown zone '\(zoneID)'; the item was dropped")
                return nil
            }
            record(
                "\(path)/zoneID",
                "names zone '\(zoneID)', which the proposal calls '\(resolved)'; it was assigned to that zone")
            zoneID = resolved
        }
        return ItemIntent(
            id: proposed.id, kind: kind, zoneID: zoneID, widthRange: ranges[0], depthRange: ranges[1],
            heightRange: ranges[2], required: proposed.required, isAnchor: proposed.isAnchor, mount: mount)
    }

    // MARK: Relations

    private mutating func convertRelations(itemIDs: Set<String>) -> [(relation: Relationship, source: Int)] {
        var result: [(relation: Relationship, source: Int)] = []
        for (index, proposed) in proposal.relations.enumerated() {
            switch relationship(from: proposed, at: "/relations/\(index)", itemIDs: itemIDs) {
            case .success(let relation):
                result.append((relation, index))
            case .failure(let problem):
                record("/relations/\(index)/\(problem.field)", "\(problem.problem); the relation was dropped")
                droppedRelations.append(index)
            }
        }
        return result
    }

    /// Why a proposed relation was dropped, at a field of it.
    private struct Rejection: Error {
        var field: String
        var problem: String
    }

    private mutating func relationship(
        from proposed: ProposedRelation,
        at path: String,
        itemIDs: Set<String>
    ) -> Result<Relationship, Rejection> {
        guard let tag = Relationship.Tag(rawValue: proposed.kind) else {
            return .failure(Rejection(field: "kind", problem: "is '\(proposed.kind)', not a known relation"))
        }
        func item() throws(Rejection) -> String {
            guard itemIDs.contains(proposed.item) else {
                throw Rejection(field: "item", problem: unknownItem(proposed.item))
            }
            return proposed.item
        }
        func items() throws(Rejection) -> [String] {
            guard !proposed.items.isEmpty else { throw Rejection(field: "items", problem: "is empty") }
            for (position, id) in proposed.items.enumerated() where !itemIDs.contains(id) {
                throw Rejection(field: "items/\(position)", problem: unknownItem(id))
            }
            return proposed.items
        }
        func target() throws(Rejection) -> FocalPoint {
            switch reference(
                kind: proposed.targetKind, id: proposed.target, offset: proposed.targetOffset, itemIDs: itemIDs)
            {
            case .resolved(let point):
                return point
            case .none:
                throw Rejection(field: "targetKind", problem: "is none, but \(tag.rawValue) needs a target")
            case .unresolved(let field, let problem):
                let name = field == "kind" ? "targetKind" : field == "offset" ? "targetOffset" : "target"
                throw Rejection(field: name, problem: problem)
            }
        }
        func targetItem(_ what: String) throws(Rejection) -> String {
            guard itemIDs.contains(proposed.target) else {
                throw Rejection(field: "target", problem: "\(unknownItem(proposed.target)) as the \(what)")
            }
            return proposed.target
        }
        /// A distance bound, checked: nil when absent.
        func distance(_ field: String, _ value: Double?) throws(Rejection) -> Double? {
            guard let value else { return nil }
            guard value.isFinite && value >= 0 && value <= diagonal else {
                throw Rejection(
                    field: field,
                    problem:
                        "is \(value) m, outside 0 to \(format(diagonal)) m, the diagonal of the room's bounding box")
            }
            return value
        }
        var notes: [(String, String)] = []
        func range() throws(Rejection) -> LengthRange? {
            let minimum = try distance("minimum", proposed.minimum)
            let maximum = try distance("maximum", proposed.maximum)
            switch (minimum, maximum) {
            case (nil, nil):
                return nil
            case (let minimum?, let maximum?) where minimum > 0 && minimum <= maximum:
                return LengthRange(min: minimum, max: maximum)
            case (let minimum?, let maximum?) where minimum > maximum:
                notes.append(("minimum", "is above the maximum; the range was left out, so the default applies"))
            case (let minimum?, _) where minimum == 0:
                notes.append(
                    ("minimum", "is 0, which a range cannot start at; the range was left out, so the default applies"))
            default:
                notes.append(
                    (
                        proposed.minimum == nil ? "minimum" : "maximum",
                        "is absent, so the range has one bound; the range was left out, so the default applies"
                    ))
            }
            return nil
        }
        func required(_ field: String, _ value: Double?) throws(Rejection) -> Double {
            guard let value = try distance(field, value), value > 0 else {
                throw Rejection(field: field, problem: "must be a distance above 0 for \(tag.rawValue)")
            }
            return value
        }

        let relation: Relationship
        do throws(Rejection) {
            switch tag {
            case .faces:
                relation = .faces(item: try item(), target: try target(), distanceRange: try range())
            case .againstWall:
                guard proposed.walls.count <= 1 else {
                    throw Rejection(
                        field: "walls", problem: "names \(proposed.walls.count) walls; againstWall takes one or none")
                }
                if let wallID = proposed.walls.first, room.wall(wallID) == nil {
                    throw Rejection(field: "walls/0", problem: "names unknown wall '\(wallID)'")
                }
                relation = .againstWall(item: try item(), wallID: proposed.walls.first)
            case .centeredOn:
                relation = .centeredOn(item: try item(), target: try target())
            case .inFrontOf:
                relation = .inFrontOf(item: try item(), target: try target(), gapRange: try range())
            case .beside:
                guard let side = Relationship.Side(rawValue: proposed.side.isEmpty ? "either" : proposed.side) else {
                    throw Rejection(field: "side", problem: "is '\(proposed.side)', not left, right or either")
                }
                relation = .beside(item: try item(), target: try target(), side: side, gapRange: try range())
            case .flanking:
                relation = .flanking(items: try items(), target: try target())
            case .onRug:
                guard let legs = Relationship.RugLegs(rawValue: proposed.legs) else {
                    throw Rejection(field: "legs", problem: "is '\(proposed.legs)', not all, front or off")
                }
                relation = .onRug(items: try items(), rug: try targetItem("rug"), legs: legs)
            case .near:
                relation = .near(
                    item: try item(), target: try target(), maxDistance: try required("maximum", proposed.maximum))
            case .awayFrom:
                relation = .awayFrom(
                    item: try item(), target: try target(), minDistance: try required("minimum", proposed.minimum))
            case .around:
                guard proposed.targetKind == "item" else {
                    throw Rejection(
                        field: "targetKind", problem: "is '\(proposed.targetKind)', but around's target is a table item"
                    )
                }
                relation = .around(items: try items(), target: try target())
            case .inRoom:
                relation = .inRoom(item: try item())
            case .inCorner:
                guard proposed.walls.isEmpty || proposed.walls.count == 2 else {
                    throw Rejection(
                        field: "walls", problem: "names \(proposed.walls.count) walls; inCorner takes two or none")
                }
                for (position, wallID) in proposed.walls.enumerated() where room.wall(wallID) == nil {
                    throw Rejection(field: "walls/\(position)", problem: "names unknown wall '\(wallID)'")
                }
                relation = .inCorner(item: try item(), wallIDs: proposed.walls.isEmpty ? nil : proposed.walls)
            case .facesFocalPoint:
                relation = .facesFocalPoint(item: try item(), distanceRange: try range())
            case .seatedAt:
                relation = .seatedAt(item: try item(), desk: try targetItem("desk"))
            }
        } catch {
            return .failure(error)
        }
        for (field, problem) in notes { record("\(path)/\(field)", problem) }
        return .success(relation)
    }
}

private func format(_ meters: Double) -> String {
    String(format: "%.2f", meters)
}
