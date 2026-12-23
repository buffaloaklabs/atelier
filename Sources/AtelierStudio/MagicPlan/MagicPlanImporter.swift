import AtelierCore
import Foundation

/// MagicPlan's `plan.xml` to one found room per room, floor by floor (decisions 354 to 358).
///
/// A room's vertices in its floor's frame are its origin plus its points; `rotation` is ignored, since the points are
/// already in floor axes. Each opening is placed on its own wall by its center (`u`) and width; one a neighbor's wall
/// does not list is added to that neighbor too. Heights and sills come from the edited values of the floor-level symbol
/// instance whose `id` the item names, else from `MagicPlanDefaults`, recorded as unconfirmed. Nothing is inferred in a
/// person's place: every door is imported without a swing and every room `unspecified`; MagicPlan's hinge, swing and
/// room type are kept beside the room as proposals. A floor type a person chose in MagicPlan is the room's floor finish
/// (decision 1385). A room that does not validate is kept with its problems, never clamped to fit, and the rest of the
/// plan imports.
public struct MagicPlanImporter: Sendable {
    /// Meters beyond the plan's thicker wall width within which an opening one room lists stands in another room's
    /// edge (interpretation).
    public static let neighborMargin = 0.05
    /// Degrees: an opening's wall and another room's edge may differ by this much and still share it (interpretation).
    public static let parallelTolerance = 5.0
    /// Meters: an opening already listed in a room within this distance of the same center is the same opening
    /// (interpretation).
    public static let sameOpeningTolerance = 0.05
    /// Meters: an opening may run past an end of its wall by this much and be clamped to it, with a warning
    /// (interpretation).
    public static let overhangTolerance = 0.05

    /// MagicPlan's single doors, which `orientation` describes or which propose a style.
    static let doorFamily: Set<String> = ["doorhinged", "doorglass", "doorpocket", "doordoublehinged", "doorfrench"]
    /// MagicPlan room types that are outdoors, whose ceiling is not something to measure (decision 356).
    static let outdoorTypes: Set<String> = ["Deck", "Balcony", "Patio", "Terrace", "Porch"]

    public var capturedAt: Date

    public init(capturedAt: Date) {
        self.capturedAt = capturedAt
    }

    /// `url` is a `plan.xml` or a folder holding one.
    public func importPlan(at url: URL) throws(MagicPlanImportError) -> MagicPlanImport {
        try importPlan(planXML: Self.planData(at: url))
    }

    /// The `plan.xml` at `url`, or in the folder at `url`.
    static func planURL(at url: URL) throws(MagicPlanImportError) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { throw .missing("Nothing exists at \(url.path).") }
        guard SourceFile.isFolder(url) else { return url }
        let plan = url.appending(path: "plan.xml")
        guard FileManager.default.fileExists(atPath: plan.path) else { throw .missing("The folder holds no plan.xml.") }
        return plan
    }

    /// The `plan.xml` at `url`, or in the folder at `url`, read through `SourceFile`: the real file, regular, at most
    /// 32 MB.
    static func planFile(at url: URL) throws(MagicPlanImportError) -> (url: URL, data: Data) {
        let plan = try planURL(at: url)
        do {
            return try SourceFile.read(plan)
        } catch {
            throw .missing(error.description)
        }
    }

    /// The bytes of the `plan.xml` at `url`, or in the folder at `url`.
    public static func planData(at url: URL) throws(MagicPlanImportError) -> Data {
        try planFile(at: url).data
    }

    public func importPlan(planXML: Data) throws(MagicPlanImportError) -> MagicPlanImport {
        let file: MagicPlanPlanFile
        do {
            file = try MagicPlanPlanFile(data: planXML)
        } catch {
            throw .notAPlan(error.description)
        }
        var log = ExtractionLog()
        log.entries.append(.info("plan", "MagicPlan plan.xml, version \(file.mpVersion)."))
        log.entries += file.problems.map { .warning("plan", $0) }
        var found: [MagicPlanImport.Found] = []
        for floor in file.floors {
            let name = Self.floorName(floor)
            log.entries.append(.info("floor", "\(name): MagicPlan floor type \(floor.floorType)."))
            let first = found.count
            found += importFloor(floor, named: name, file: file, log: &log)
            ClosetAdjacency.connect(&found, in: first..<found.count, reach: Self.wallReach(file: file, floor: floor))
        }
        return MagicPlanImport(rooms: found, log: log)
    }

    // MARK: - Names

    /// The most characters of a floor's name or a room's label or type that a name takes (decision 580).
    public static let maximumNameLength = 100

    /// A floor's name: its `floorName`, else "Floor <position>" in file order (decision 358), at most
    /// `maximumNameLength` characters (decision 580).
    static func floorName(_ floor: MagicPlanPlanFile.Floor) -> String {
        floor.name.map(capped) ?? "Floor \(floor.position)"
    }

    /// `text` cut to `maximumNameLength` characters, trailing spaces dropped.
    static func capped(_ text: String) -> String {
        guard text.count > maximumNameLength else { return text }
        return String(text.prefix(maximumNameLength)).trimmingCharacters(in: .whitespaces)
    }

    /// Each room's name on `floor`, in file order: its label, else its type, else "Room", a second of the same name
    /// numbered " 2", " 3" (decision 358), the label or type cut to `maximumNameLength` characters first (decision 580).
    /// The furniture import names rooms the same way (decision 574).
    static func roomNames(_ floor: MagicPlanPlanFile.Floor) -> [String] {
        var counts: [String: Int] = [:]
        return floor.rooms.map { room in
            let base = capped(room.label ?? (room.type.isEmpty ? "Room" : room.type))
            counts[base, default: 0] += 1
            return counts[base]! == 1 ? base : "\(base) \(counts[base]!)"
        }
    }

    // MARK: - A floor

    /// One room in the floor's frame, in the file's order, before it becomes a `Room`.
    private struct Draft {
        var name: String
        /// The `floorRoom`'s `uid`, when not empty (decision 1040).
        var sourceUID: String?
        var sourceType: String
        var sourceLabel: String?
        var proposedType: RoomType?
        var vertices: [Vec2]
        var ceiling: Double
        var ceilingUnconfirmed: Bool
        var ceilingSource: String
        var openings: [DraftOpening]
        var log: ExtractionLog
        /// What keeps the room from being added, found while reading it: a value that could not be read, an opening
        /// left out (decision 365).
        var problems: [String] = []
        var ceilingProblem: String?
        /// MagicPlan's floor type, in its words (decision 1385).
        var floorTypeWord: String?

        func edge(_ index: Int) -> Segment {
            Segment(a: vertices[index], b: vertices[(index + 1) % vertices.count])
        }
    }

    private struct DraftOpening {
        var kind: Opening.Kind
        var wallIndex: Int
        /// From the wall's start, in file order.
        var offset: Double
        var width: Double
        var sill: Double
        var height: Double
        /// Runs from its sill to the room's ceiling.
        var toCeiling: Bool
        var sillUnconfirmed: Bool
        var heightUnconfirmed: Bool
        var proposal: DoorSwing?
        /// Listed by this room in the file, rather than added from a neighbor's listing.
        var listed: Bool
        var symbol: String
        /// The floor-level `<symbolInstance>`'s `uid` its wall item names, when it has one (decision 895).
        var sourceUID: String?
    }

    private func importFloor(
        _ floor: MagicPlanPlanFile.Floor, named floorName: String, file: MagicPlanPlanFile, log: inout ExtractionLog
    ) -> [MagicPlanImport.Found] {
        var drafts: [Draft] = []
        for (room, name) in zip(floor.rooms, Self.roomNames(floor)) {
            drafts.append(draft(of: room, named: name, floor: floor))
        }
        // Shared openings: each listed opening reaches every other room whose edge it stands in.
        let reach = Self.wallReach(file: file, floor: floor)
        let listed = drafts.map { $0.openings.filter(\.listed) }
        for (source, openings) in listed.enumerated() {
            for opening in openings {
                let wall = drafts[source].edge(opening.wallIndex)
                let center = wall.point(at: opening.offset + opening.width / 2)
                for target in drafts.indices where target != source {
                    add(opening, at: center, along: wall, from: drafts[source].name, to: &drafts[target], reach: reach)
                }
            }
        }
        return drafts.map { finish($0, floor: floorName) }
    }

    /// How far from an opening's center a neighbor's edge may run and still hold it: the plan's thicker wall width,
    /// or the floor's own interior width when thicker, plus `neighborMargin`.
    static func wallReach(file: MagicPlanPlanFile, floor: MagicPlanPlanFile.Floor) -> Double {
        // A width past a meter is not a wall's; it would let an opening reach every parallel edge of the floor.
        let widths = [file.interiorWallWidth, file.exteriorWallWidth, floor.interiorWallWidth ?? 0].map {
            $0.isFinite && $0 <= 1 ? $0 : 0
        }
        return widths.max()! + neighborMargin
    }

    /// The widest `wallReach` of any floor of `planXML`, for finding later which rooms of the plan adjoin
    /// (`ClosetAdjacency`); `nil` when it is not a plan or has no floor.
    public static func wallReach(planXML: Data) -> Double? {
        guard let file = try? MagicPlanPlanFile(data: planXML) else { return nil }
        return file.floors.map { wallReach(file: file, floor: $0) }.max()
    }

    private func draft(of room: MagicPlanPlanFile.Room, named name: String, floor: MagicPlanPlanFile.Floor) -> Draft {
        var log = ExtractionLog()
        let vertices = room.points.map { Self.round(room.origin + $0) }
        let ceiling: Double
        let source: String
        var unconfirmed = false
        if let own = room.ceilingHeight {
            (ceiling, source) = (own, "from the room")
            log.entries.append(.info("ceiling", "The room's own ceiling height.", value: own))
        } else if let floorCeiling = floor.ceilingHeight {
            (ceiling, source) = (floorCeiling, "the floor's")
            unconfirmed = true
            log.entries.append(.info("ceiling", "No ceiling height of its own: the floor's.", value: floorCeiling))
        } else {
            (ceiling, source) = (MagicPlanDefaults.ceilingHeight, "a default")
            unconfirmed = true
            log.entries.append(
                .info("ceiling", "No ceiling height for the room or its floor: MagicPlan's default.", value: ceiling))
        }
        if Self.outdoorTypes.contains(room.type) { unconfirmed = false }
        // An unreadable ceiling on the chain is listed, never a silent fallback; the ceiling editor fixes it.
        let ceilingProblem = room.ceilingProblem ?? (room.ceilingHeight == nil ? floor.ceilingProblem : nil)
        let uid = room.uid.trimmingCharacters(in: .whitespacesAndNewlines)
        var draft = Draft(
            name: name, sourceUID: uid.isEmpty ? nil : room.uid, sourceType: Self.capped(room.type),
            sourceLabel: room.label.map(Self.capped), proposedType: Self.proposedType(room.type),
            vertices: vertices, ceiling: ceiling,
            ceilingUnconfirmed: unconfirmed, ceilingSource: source, openings: [], log: log, problems: room.problems,
            ceilingProblem: ceilingProblem, floorTypeWord: room.floorTypeWord)
        var skipped = 0
        var defaulted = 0
        for item in room.items {
            guard let kind = kind(of: item, log: &draft.log) else {
                skipped += 1
                continue
            }
            guard item.wallIndex >= 0, item.wallIndex < vertices.count, vertices.count >= 3 else {
                draft.problems.append(
                    "A \(item.symbolID) names wall \(item.wallIndex), which the room does not have, so it was left out."
                )
                continue
            }
            let wall = draft.edge(item.wallIndex)
            guard wall.length > 1e-6 else {
                draft.problems.append("A \(item.symbolID) stands on a wall of no length, so it was left out.")
                continue
            }
            guard item.width > 0 else {
                draft.problems.append("A \(item.symbolID) has no width, or a negative one, so it was left out.")
                continue
            }
            guard let span = span(center: item.u * wall.length, width: item.width, wall: wall.length, item, &draft.log)
            else {
                draft.problems.append(
                    "A \(item.symbolID) on wall \(item.wallIndex + 1) runs past the end of its wall, so it was left out."
                )
                continue
            }
            var opening = DraftOpening(
                kind: kind, wallIndex: item.wallIndex, offset: span.offset, width: span.width, sill: 0, height: 0,
                toCeiling: false, sillUnconfirmed: false, heightUnconfirmed: false,
                proposal: proposal(for: item), listed: true, symbol: item.symbolID,
                sourceUID: item.symbolInstanceID.flatMap { floor.instances[$0]?.uid }.flatMap { $0.isEmpty ? nil : $0 })
            let values = item.symbolInstanceID.flatMap { floor.symbolValues[$0] } ?? [:]
            // An edited value that is present but not a finite number ("nan", "inf"), or a negative sill, is a problem.
            let editedHeight = values["wallItemHeight"].flatMap(MagicPlanPlanFile.finite)
            let editedSill = values["wallItemDistanceToFloor"].flatMap(MagicPlanPlanFile.finite)
            if values["wallItemHeight"] != nil && editedHeight == nil
                || values["wallItemDistanceToFloor"] != nil && editedSill == nil || (editedSill ?? 0) < 0
            {
                draft.problems.append(
                    "A \(item.symbolID) on wall \(item.wallIndex + 1) has an edited height or sill that is not a "
                        + "length, so it was left out.")
                continue
            }
            let isWindow = kind == .window
            if item.element == .wideOpening || (editedHeight.map { $0 <= 0 } ?? false) {
                opening.sill = editedSill ?? 0
                opening.toCeiling = true
                opening.height = ceiling - opening.sill
            } else {
                if let editedHeight {
                    opening.height = editedHeight
                } else {
                    opening.height = isWindow ? MagicPlanDefaults.windowHeight : MagicPlanDefaults.doorHeight
                    opening.heightUnconfirmed = true
                    defaulted += 1
                }
                if let editedSill {
                    opening.sill = editedSill
                } else if isWindow {
                    opening.sill = MagicPlanDefaults.windowSill
                    opening.sillUnconfirmed = true
                    defaulted += 1
                } else {
                    // A door or passage stands on the floor: MagicPlan writes no sill for nearly every door, and 0 is
                    // what it means, so this is not a value to measure (decision 356).
                    opening.sill = MagicPlanDefaults.doorSill
                }
            }
            guard opening.height > 0 else {
                draft.problems.append(
                    "A \(item.symbolID) on wall \(item.wallIndex + 1) runs to the ceiling from a sill at or above it, so "
                        + "it was left out.")
                continue
            }
            draft.openings.append(opening)
        }
        if skipped > 0 {
            draft.log.entries.append(
                .info(
                    "wall items",
                    "\(skipped) wall item\(skipped == 1 ? "" : "s") that are not openings (outlets, switches, "
                        + "paintings, cabinets) left out."))
        }
        if defaulted > 0 {
            draft.log.entries.append(
                .info(
                    "defaults",
                    "\(defaulted) opening height\(defaulted == 1 ? "" : "s") or sill\(defaulted == 1 ? "" : "s") never "
                        + "edited in MagicPlan: its default, to measure."))
        }
        return draft
    }

    /// Clamps an opening's span to its wall when it runs past an end by up to `overhangTolerance`; drops it, with a
    /// warning, past that.
    private func span(
        center: Double, width: Double, wall length: Double, _ item: MagicPlanPlanFile.WallItem,
        _ log: inout ExtractionLog
    ) -> (offset: Double, width: Double)? {
        var start = center - width / 2
        var end = center + width / 2
        let overhang = max(-start, end - length, 0)
        if overhang > Self.overhangTolerance {
            log.entries.append(
                .warning(
                    item.symbolID,
                    "Runs \(Length.feetAndInches(overhang)) past the end of its wall; left out.", value: overhang))
            return nil
        }
        if overhang > 0 {
            start = max(start, 0)
            end = min(end, length)
            log.entries.append(
                .warning(
                    item.symbolID,
                    "Ran past the end of its wall: \(Length.feetAndInches(width)) wide in MagicPlan, clamped to "
                        + "\(Length.feetAndInches(end - start)).", value: overhang))
        }
        return (start, end - start)
    }

    private func kind(of item: MagicPlanPlanFile.WallItem, log: inout ExtractionLog) -> Opening.Kind? {
        let symbol = item.symbolID
        if item.element == .wideOpening || symbol == "dooropening" { return .passage }
        if Self.doorFamily.contains(symbol) { return .door }
        if symbol.hasPrefix("window") { return .window }
        if symbol.hasPrefix("door") {
            log.entries.append(.warning(symbol, "A door symbol this importer does not know; imported as a door."))
            return .door
        }
        return nil
    }

    /// MagicPlan's hinge and swing for a single hinged door (`orientation`: bit 0 out of the room, bit 1 the hinge at
    /// the wall's end vertex, in the file's wall order), and the style of a pocket door. A double hinged or French door
    /// is proposed as a hinged pair with no direction: what its `orientation` means is not known, so the person says
    /// which way it opens (decision 860).
    private func proposal(for item: MagicPlanPlanFile.WallItem) -> DoorSwing? {
        switch item.symbolID {
        case "doorhinged", "doorglass":
            DoorSwing(
                style: .hinged, hinge: item.orientation & 2 != 0 ? .nearEnd : .nearStart,
                direction: item.orientation & 1 != 0 ? .outward : .inward)
        case "doordoublehinged", "doorfrench":
            DoorSwing(style: .hinged, leaves: .pair)
        case "doorpocket":
            DoorSwing(style: .pocket)
        default:
            nil
        }
    }

    /// Adds `opening`, listed by the room `source`, to `target` when it stands in one of `target`'s edges and `target`
    /// lists no opening of its kind there.
    private func add(
        _ opening: DraftOpening, at center: Vec2, along wall: Segment, from source: String, to target: inout Draft,
        reach: Double
    ) {
        guard target.vertices.count >= 3 else { return }
        let cosine = cos(Self.parallelTolerance * .pi / 180)
        for index in target.vertices.indices {
            let edge = target.edge(index)
            guard edge.length > 1e-6 else { continue }
            guard abs(edge.direction.dot(wall.direction)) >= cosine else { continue }
            let along = (center - edge.a).dot(edge.direction)
            guard along >= 0, along <= edge.length else { continue }
            guard edge.distance(to: center) <= reach else { continue }
            let projected = edge.point(at: along)
            let sameKind = { (kind: Opening.Kind) -> Bool in
                (kind == .window) == (opening.kind == .window) && (kind == .passage) == (opening.kind == .passage)
            }
            let present = target.openings.contains { other in
                guard sameKind(other.kind) else { return false }
                let otherCenter = target.edge(other.wallIndex).point(at: other.offset + other.width / 2)
                return otherCenter.distance(to: projected) <= Self.sameOpeningTolerance
            }
            guard !present else { return }
            let start = max(along - opening.width / 2, 0)
            let end = min(along + opening.width / 2, edge.length)
            var added = opening
            added.wallIndex = index
            added.offset = start
            added.width = end - start
            added.listed = false
            added.proposal = nil
            if added.toCeiling { added.height = target.ceiling - added.sill }
            target.openings.append(added)
            target.log.entries.append(
                .info(opening.symbol, "Listed only in \(source); added to \(target.name)."))
            return
        }
    }

    // MARK: - A room

    private func finish(_ draft: Draft, floor: String) -> MagicPlanImport.Found {
        var log = draft.log
        let minimum = Vec2(x: draft.vertices.map(\.x).min() ?? 0, z: draft.vertices.map(\.z).min() ?? 0)
        let vertices = draft.vertices.map { Self.round($0 - minimum) }
        let count = vertices.count
        var walls: [Wall] = []
        var wallIDs: [Int: String] = [:]
        for index in 0..<count {
            let start = vertices[index]
            let end = vertices[(index + 1) % count]
            guard start.distance(to: end) > 1e-6 else { continue }
            let id = "w\(index)"
            wallIDs[index] = id
            walls.append(Wall(id: id, start: start, end: end, height: draft.ceiling, origin: .detected))
        }
        var openings: [Opening] = []
        var tags: [String: (DraftOpening)] = [:]
        for (index, opening) in draft.openings.enumerated() {
            guard let wallID = wallIDs[opening.wallIndex] else { continue }
            let id = "o\(index)"
            tags[id] = opening
            openings.append(
                Opening(
                    id: id, kind: opening.kind, wallID: wallID, offset: opening.offset, width: opening.width,
                    sillHeight: opening.sill, height: opening.height, swing: opening.proposal, origin: .detected))
        }
        let slug = Slug.base(of: draft.name, fallback: "room")
        let room = Room(
            id: slug, name: draft.name, roomType: .unspecified, outline: vertices, ceilingHeight: draft.ceiling,
            walls: walls, openings: openings, fixedFeatures: [],
            provenance: CaptureProvenance(
                source: .magicPlan, capturedAt: capturedAt, notes: "Imported from MagicPlan plan.xml, \(floor).",
                worldFromRoom: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, minimum.x, 0, minimum.z, 1]),
            surfaces: draft.floorTypeWord.map { RoomSurfaces(floor: MagicPlanFloorTypes.finish(for: $0)) },
            sourceUID: draft.sourceUID)
        // Normalizing turns the room counterclockwise and moves each opening, and its proposed hinge, with its wall.
        var (normalized, _) = room.normalized()
        // Walls are numbered around the normalized room, openings by wall then along it.
        var wallNames: [String: String] = [:]
        for index in normalized.walls.indices {
            let name = "wall-\(index + 1)"
            wallNames[normalized.walls[index].id] = name
            normalized.walls[index].id = name
        }
        let wallOrder = Dictionary(uniqueKeysWithValues: normalized.walls.enumerated().map { ($1.id, $0) })
        var renamed = normalized.openings.map { opening -> Opening in
            var opening = opening
            opening.wallID = wallNames[opening.wallID] ?? opening.wallID
            return opening
        }
        renamed.sort {
            (wallOrder[$0.wallID] ?? 0, $0.offset) < (wallOrder[$1.wallID] ?? 0, $1.offset)
        }
        var numbers: [Opening.Kind: Int] = [:]
        var proposals = MagicPlanProposals(roomType: draft.proposedType, swings: [:])
        var unconfirmed: [UnconfirmedValue] = []
        for index in renamed.indices {
            let kind = renamed[index].kind
            numbers[kind, default: 0] += 1
            let tag = renamed[index].id
            let id = "\(kind.rawValue)-\(numbers[kind]!)"
            renamed[index].id = id
            if let swing = renamed[index].swing { proposals.swings[id] = swing }
            renamed[index].swing = nil
            if let source = tags[tag] {
                renamed[index].sourceUID = source.sourceUID
                if source.sillUnconfirmed { unconfirmed.append(.sill(openingID: id)) }
                if source.heightUnconfirmed { unconfirmed.append(.height(openingID: id)) }
            }
        }
        normalized.openings = renamed
        if draft.ceilingUnconfirmed { unconfirmed.insert(.ceiling, at: 0) }
        let (final, validation) = normalized.normalized()
        // Problems found while reading come first; an opening validation could not place is one too.
        var problems = draft.problems.map { ValidationIssue(path: "/import", problem: $0) }
        if final.openings.count < openings.count {
            problems.append(
                ValidationIssue(
                    path: "/import",
                    problem: "\(openings.count - final.openings.count) opening(s) could not be placed on their walls, "
                        + "so they were left out."))
        }
        if let ceilingProblem = draft.ceilingProblem {
            problems.append(
                ValidationIssue(
                    path: "/ceilingHeight",
                    problem: ceilingProblem + " Imported at \(Length.feetAndInches(draft.ceiling)); give the ceiling."))
        }
        let issues = problems + validation
        for issue in issues {
            log.entries.append(.warning("room", "Does not validate yet: \(issue.description)"))
        }
        let extracted = ExtractedRoom(room: final, log: log)
        return MagicPlanImport.Found(
            floor: floor, extracted: extracted, issues: issues, proposals: proposals, unconfirmed: unconfirmed,
            ceilingSource: draft.ceilingSource, sourceType: draft.sourceType, sourceLabel: draft.sourceLabel,
            ceilingUnconfirmed: draft.ceilingUnconfirmed)
    }

    /// MagicPlan's room type as a proposed `RoomType`, where one fits (decision 355).
    static func proposedType(_ type: String) -> RoomType? {
        switch type {
        case "Living Room": .livingRoom
        case "Bedroom", "Children Bedroom", "Master Bedroom", "Guest Bedroom": .bedroom
        case "Dining Room": .diningRoom
        case "Office", "Home Office", "Study": .homeOffice
        default: nil
        }
    }

    /// To 0.1 mm.
    static func round(_ point: Vec2) -> Vec2 {
        Vec2(x: (point.x * 10_000).rounded() / 10_000, z: (point.z * 10_000).rounded() / 10_000)
    }
}

/// What MagicPlan says about a room that a person confirms before it counts (decision 355): its hinges and swings, and
/// its type. Kept beside the room, never in `room.json`.
public struct MagicPlanProposals: Codable, Sendable, Equatable {
    public var roomType: RoomType?
    /// By opening ID of the validated room.
    public var swings: [String: DoorSwing]

    public init(roomType: RoomType? = nil, swings: [String: DoorSwing] = [:]) {
        self.roomType = roomType
        self.swings = swings
    }

    public static let none = MagicPlanProposals()
}

/// A value MagicPlan never had, taken from `MagicPlanDefaults` or the floor (decision 356).
public enum UnconfirmedValue: Codable, Sendable, Hashable {
    /// From the floor or the default.
    case ceiling
    case sill(openingID: String)
    case height(openingID: String)
    /// An attached closet's ceiling, by the closet's ID in its house room (decision 1322). Never stored: it is read
    /// from `ClosetAttachment.ceilingUnconfirmed`.
    case closetCeiling(closetID: String)
}

/// A MagicPlan plan's rooms, found.
public struct MagicPlanImport: Sendable {
    public struct Found: Sendable {
        public var floor: String
        /// The room, validated when `issues` is empty, else as `Room.normalized()` leaves it (decision 357).
        public var extracted: ExtractedRoom
        public var issues: [ValidationIssue]
        public var proposals: MagicPlanProposals
        public var unconfirmed: [UnconfirmedValue]
        /// Where the ceiling height came from, in words: "from the room", "the floor's", "a default".
        public var ceilingSource: String
        /// MagicPlan's own room type, "Closet", and the room's label when it has one, each at most
        /// `MagicPlanImporter.maximumNameLength` characters.
        public var sourceType: String
        public var sourceLabel: String?
        /// The ceiling is the floor's or the default, to measure.
        public var ceilingUnconfirmed: Bool
        /// The rooms of the same floor that a door or passage of this one opens into, each as a closet of this one
        /// (decision 1321), in the order of `foundIndex`. Importing attaches none: the room itself has no closets.
        public var adjoining: [ClosetProposal] = []

        /// Whether MagicPlan's type or label says this room is a closet.
        public var isCloset: Bool {
            MagicPlanClosetTypes.isCloset(type: sourceType, label: sourceLabel)
        }
    }

    /// Floor by floor in file order, rooms in file order.
    public var rooms: [Found]
    /// Plan-wide: the version and each floor's MagicPlan type.
    public var log: ExtractionLog
}

public enum MagicPlanImportError: Error, Equatable, CustomStringConvertible {
    /// "The folder holds no plan.xml."
    case missing(String)
    case notAPlan(String)

    public var description: String {
        switch self {
        case .missing(let reason): reason
        case .notAPlan(let reason): reason
        }
    }
}
