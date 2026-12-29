import AtelierCore
import Foundation

/// A catalog piece put into a layout straight from the sidebar (decisions 490 to 493): dropped on the plan, where it
/// goes on the item of its kind under the drop or stands as a new item at the drop, or added where the rules find room
/// for it.
public enum PiecePlacing {
    /// What a drop does.
    public enum Drop: Sendable, Equatable {
        /// Put the piece on this item of its kind, as the inspector's Piece row does (`setPiece`).
        case setPiece(itemID: String)
        /// Add this new item, sized to the piece and naming it (`place`).
        case place(PlacedItem)
    }

    /// Why a drop does nothing.
    public enum Refusal: Error, Sendable, Equatable, CustomStringConvertible {
        /// The item of the piece's kind under the drop is locked, or carries a locked item.
        case locked(itemID: String)
        /// The drop is outside the room's outline and its closets.
        case outsideRoom
        /// A lamp or TV dropped where nothing meant as a surface stands.
        case noSupport(FurnitureKind)
        /// The piece's size is not a finite, positive size.
        case badSize(pieceID: String)
        /// The piece cannot stand where Option asks; why, in words (decision 1835).
        case cannotStand(String)

        public var description: String {
            switch self {
            case .locked(let itemID):
                "\(itemID) is locked. Unlock it in the inspector to put a piece on it."
            case .outsideRoom:
                "Drop the piece inside the room."
            case .noSupport(let kind):
                ItemFactory.MountedRefusal.noSupport(kind).description.replacingOccurrences(
                    of: "Click on", with: "Drop it on")
            case .badSize(let pieceID):
                "\(pieceID) has no usable size. Open the piece and give it one."
            case .cannotStand(let reason): reason
            }
        }
    }

    /// What the canvas shows while a piece is dragged over it: the item it would go on, or the new item's footprint
    /// at the drop, or why the drop would do nothing.
    public enum Preview: Sendable, Equatable {
        case target(itemID: String, footprint: [Vec2])
        case newItem(footprint: [Vec2])
        /// A new item standing on `supportID`: that piece's footprint and the new item's.
        case standing(supportID: String, support: [Vec2], footprint: [Vec2])
        case refused(String)
    }

    /// The topmost item of the piece's kind whose footprint holds `point` (`ItemHitTest` among those items alone), so
    /// a lamp dropped on another lamp's table finds that lamp, and a sofa dropped over a rug under a sofa finds the
    /// sofa. Compatible means of the piece's kind, as the piece picker reads it (`PieceFit.target`).
    public static func target(for piece: Piece, at point: Vec2, in layout: Layout) -> String? {
        var same = layout
        same.items = layout.items.filter { $0.kind == piece.kind }
        return ItemHitTest.item(at: point, in: same)
    }

    /// What dropping `piece` at `point` does: put it on the item of its kind under the point, refused when that item
    /// is locked or carries a locked item; else add a new item there (`item(for:at:in:room:)`).
    public static func drop(_ piece: Piece, at point: Vec2, in layout: Layout, room: PreparedRoom)
        -> Result<Drop, Refusal>
    {
        guard hasUsableSize(piece) else { return .failure(.badSize(pieceID: piece.id)) }
        if let itemID = target(for: piece, at: point, in: layout) {
            if isLocked(itemID, in: layout, tolerance: room.constants.restingTolerance) {
                return .failure(.locked(itemID: itemID))
            }
            return .success(.setPiece(itemID: itemID))
        }
        return item(for: piece, at: point, in: layout, room: room).map { .place($0) }
    }

    /// The new item a drop of `piece` at `point` adds, sized to the piece and naming it, with the ID, name, lock and
    /// `placedBy` Add Item gives (`ItemFactory.item(kind:at:in:)`). A floor item is centered at the point and turned
    /// with its back to the nearest wall (`MountedPlacement.nearestWall`, `RoomDirections.yaw(backTo:)`), so it faces
    /// into the room, then to the room's allowed yaw nearest that; a wall, surface or ceiling kind goes where a click
    /// of Add Item puts it (`ItemFactory.mountedItem`, decision 314), at the piece's size. In a closet, the walls and
    /// directions are the closet's (`ItemFactory.region(at:in:)`, decision 1325).
    public static func item(for piece: Piece, at point: Vec2, in layout: Layout, room: PreparedRoom)
        -> Result<PlacedItem, Refusal>
    {
        guard hasUsableSize(piece) else { return .failure(.badSize(pieceID: piece.id)) }
        let region = ItemFactory.region(at: point, in: room.room)
        guard region.outlinePolygon.contains(point) else { return .failure(.outsideRoom) }
        var item: PlacedItem
        if ItemFactory.mountedKinds.contains(piece.kind) {
            switch ItemFactory.mountedItem(kind: piece.kind, at: point, in: layout, room: room, size: piece.size) {
            case .failure(.noSupport(let kind)): return .failure(.noSupport(kind))
            case .success(let mounted): item = mounted
            }
        } else {
            item = ItemFactory.item(kind: piece.kind, at: point, in: layout)
            item.size = piece.size
            let wall = MountedPlacement.nearestWall(to: point, in: region)
            item.yawDegrees = RoomDirections(region).nearest(to: RoomDirections.yaw(backTo: wall)).yaw
        }
        item.pieceID = piece.id
        return .success(item)
    }

    /// What the canvas draws for a drop of `piece` at `point`: cheap, with no rule run, so it can follow the pointer.
    /// With `standing`, Option held, a drop over a piece stands a new item on it.
    public static func preview(
        _ piece: Piece, at point: Vec2, standing: Bool = false, in layout: Layout, room: PreparedRoom
    ) -> Preview {
        if standing, let stood = self.standing(piece, at: point, in: layout, room: room) {
            switch stood {
            case .failure(let refusal): return .refused(refusal.description)
            case .success(let (item, supportID)):
                return .standing(
                    supportID: supportID,
                    support: Stacking.footprint(of: supportID, in: layout, room: room.room)?.corners ?? [],
                    footprint: item.footprint.corners)
            }
        }
        switch drop(piece, at: point, in: layout, room: room) {
        case .failure(let refusal):
            return .refused(refusal.description)
        case .success(.setPiece(let itemID)):
            return .target(itemID: itemID, footprint: layout.item(itemID)?.footprint.corners ?? [])
        case .success(.place(let item)):
            return .newItem(footprint: item.footprint.corners)
        }
    }

    // MARK: Standing a new item on a piece (decision 1835)

    /// Whether a new item of `kind` can stand on a piece: one that goes on the floor, a lamp or a TV.
    public static func canStand(_ kind: FurnitureKind) -> Bool {
        kind != .rug && (Stacking.needsSupport.contains(kind) || !ItemFactory.mountedKinds.contains(kind))
    }

    /// The new item a drop of `piece` with Option held stands on the piece under `point`, and that piece; `nil` when
    /// nothing is under it, or the kind stands on nothing, and the drop is an ordinary one.
    public static func standing(_ piece: Piece, at point: Vec2, in layout: Layout, room: PreparedRoom)
        -> Result<(item: PlacedItem, supportID: String), Refusal>?
    {
        guard canStand(piece.kind) else { return nil }
        guard hasUsableSize(piece) else { return .failure(.badSize(pieceID: piece.id)) }
        let item = template(piece, at: point, in: layout)
        switch Stacking.target(at: point, for: item, centeredAt: point, among: layout.items, in: room.room) {
        case .nothingUnder: return nil
        case .unsuitable(let reason): return .failure(.cannotStand(reason))
        case .support(let id):
            return standing(piece, on: id, at: point, in: layout, room: room).map { (item: $0, supportID: id) }
        }
    }

    /// The new item of `piece` standing on `supportID` at `point`, or at the support's center with `nil` or when the
    /// point is not over it, turned as the support is, to the nearest yaw the room allows; judged by `EditApplier`'s
    /// `stand`, so a locked support and the ceiling refuse it as they refuse an item.
    public static func standing(
        _ piece: Piece, on supportID: String, at point: Vec2? = nil, in layout: Layout, room: PreparedRoom
    ) -> Result<PlacedItem, Refusal> {
        guard hasUsableSize(piece) else { return .failure(.badSize(pieceID: piece.id)) }
        guard canStand(piece.kind) else {
            return .failure(.cannotStand("\(piece.name) stands on nothing."))
        }
        guard let support = Stacking.footprint(of: supportID, in: layout, room: room.room) else {
            return .failure(.cannotStand("\(supportID) is no longer in the layout."))
        }
        let position = Stacking.landing(at: point ?? support.center, on: support)
        var item = template(piece, at: position, in: layout)
        let region = ItemFactory.region(at: position, in: room.room)
        item.yawDegrees = RoomDirections(region).nearest(to: support.yawDegrees).yaw
        let result = EditApplier.apply(
            [.place(item: item), .stand(itemID: item.id, on: supportID)], to: layout, in: room, placesInClosets: true)
        if let refusal = result.refused.first { return .failure(.cannotStand(refusal.message)) }
        guard let stood = result.layout?.item(item.id) else {
            return .failure(.cannotStand("\(piece.name) can't stand on \(supportID)."))
        }
        return .success(stood)
    }

    /// The edits that add `item`, which `standing` stood on `supportID`: one `place`, and on a seat or bed a
    /// `stand` after it, which gives the seat its height in the same step and stands the item clear of its back
    /// (decisions 1873 and 1880). With `keepingPlace`, for a piece dropped at a point, the `stand` names the item's
    /// place; without, it is put clear of what is on the seat already (decision 1922).
    public static func adding(
        _ item: PlacedItem, on supportID: String, in layout: Layout, keepingPlace: Bool = false
    ) -> [EditOperation] {
        guard let support = layout.item(supportID), Stacking.seatKinds.contains(support.kind) else {
            return [.place(item: item)]
        }
        return [
            .place(item: item),
            .stand(itemID: item.id, on: supportID, position: keepingPlace ? item.position : nil),
        ]
    }

    /// The pieces a new item of `piece` could stand on, each at its center, in layout order: for the row's menu. A
    /// locked one, or one too near the ceiling, says so when chosen.
    public static func standingChoices(for piece: Piece, in layout: Layout) -> [String] {
        guard canStand(piece.kind), hasUsableSize(piece) else { return [] }
        return layout.items.filter { support in
            Stacking.isOffered(support, to: template(piece, at: support.position, in: layout), at: support.position)
        }.map(\.id)
    }

    /// The built-ins of the room and its closets a new item of `piece` could stand on, each at its center, in the room's
    /// order (decision 1843).
    public static func builtInChoices(for piece: Piece, in layout: Layout, room: Room) -> [String] {
        guard canStand(piece.kind), hasUsableSize(piece) else { return [] }
        return room.allFixedFeatures.filter { feature in
            let center = feature.footprint.center
            return layout.item(feature.id) == nil
                && Stacking.isOffered(feature, to: template(piece, at: center, in: layout), at: center, in: room)
        }.map(\.id)
    }

    /// A new item of `piece` on the floor at `point`.
    private static func template(_ piece: Piece, at point: Vec2, in layout: Layout) -> PlacedItem {
        var item = ItemFactory.item(kind: piece.kind, at: point, in: layout)
        item.size = piece.size
        item.pieceID = piece.id
        return item
    }

    // MARK: Add to Room

    /// What Add to Room found.
    public enum Found: Sendable, Equatable {
        /// The new item, standing where the layout with it fails no hard rule the layout did not fail before, and
        /// scores best of the places checked; the layout with it.
        case placed(PlacedItem, layout: Layout)
        /// No place was found; why, for a person.
        case noRoom(String)
        /// `shouldStop` said to stop before the search ended.
        case stopped
    }

    /// How far Add to Room looks.
    public struct SearchOptions: Sendable, Equatable {
        /// The most poses the solver's proposer offers for each way the item may be mounted.
        public var poseLimit: Int
        /// The search stops after this many places that fail no new hard rule, and keeps the best scored of them.
        public var acceptedLimit: Int
        /// The proposer's seed, so the same layout and piece always land in the same place.
        public var seed: UInt64

        public init(poseLimit: Int, acceptedLimit: Int, seed: UInt64) {
            self.poseLimit = poseLimit
            self.acceptedLimit = acceptedLimit
            self.seed = seed
        }

        public static let standard = SearchOptions(poseLimit: 24, acceptedLimit: 8, seed: 1)
    }

    /// The ways a kind is mounted when Add to Room places it, tried in order: art, mirrors and wall lamps on a wall; a TV on a
    /// piece, then on a wall; a table lamp on a piece; a ceiling light under the ceiling; every other kind on the
    /// floor.
    public static func mounts(for kind: FurnitureKind) -> [Mount] {
        switch kind {
        case .wallArt, .mirror, .wallLamp: [.wall]
        case .tv: [.surface, .wall]
        case .tableLamp, .ceilingLight: [.surface]
        default: [.floor]
        }
    }

    /// Finds a place for a new item of `piece` in `layout` with the solver's own pose proposer
    /// (`PoseProposer.propose`, for an item with no relations: free wall runs, then a seeded sample of open floor;
    /// for a lamp or TV, the tops of the pieces that hold things; for a ceiling light, the middle of the room), each
    /// pose built as the proposer builds it (`PoseProposer.placedItem`) and put in through `EditApplier`'s `place`.
    /// A place is accepted when the layout with the item fails no hard rule the layout did not already fail (the same
    /// rule naming the same items, openings and features), so a layout that already fails elsewhere still takes a
    /// piece; nothing else moves. Of the first `acceptedLimit` accepted places, the one with the highest soft score
    /// (without deferrals) under `profile` is kept, the earlier on a tie. `shouldStop` is asked before each pose is
    /// judged, and the search ends with `stopped` when it says so (decision 496). It is the kind overload with the
    /// piece's kind, size and ID, no zone and no `near` (decision 1209).
    public static func findRoom(
        for piece: Piece, in layout: Layout, room: PreparedRoom, profile: DesignProfile?,
        options: SearchOptions = .standard, shouldStop: () -> Bool = { false }
    ) -> Found {
        guard hasUsableSize(piece) else { return .noRoom(Refusal.badSize(pieceID: piece.id).description) }
        return findRoom(
            kind: piece.kind, size: piece.size, pieceID: piece.id, zoneID: "", nearAny: [], pieceName: piece.name,
            in: layout, room: room, profile: profile, options: options, shouldStop: shouldStop)
    }

    /// The piece overload's search for an item of `kind` at `size` in `zoneID`, with `pieceID` set when given
    /// (decision 1209). The new item's ID, name, lock and `placedBy` are Add Item's (`ItemFactory.item(kind:at:in:)`),
    /// and its zone `zoneID` (none when empty), which the proposer reads to set a lamp on a piece of its own zone
    /// first. With `near`, an item the layout holds, the place is sought near it (`nearAny`, with it alone). The piece
    /// overload calls this one with no zone and no `near`, and its results are unchanged.
    public static func findRoom(
        kind: FurnitureKind, size: ItemSize, pieceID: String?, zoneID: String, near: String?,
        in layout: Layout, room: PreparedRoom, profile: DesignProfile?,
        options: SearchOptions = .standard, shouldStop: () -> Bool = { false }
    ) -> Found {
        findRoom(
            kind: kind, size: size, pieceID: pieceID, zoneID: zoneID, nearAny: near.map { [$0] } ?? [], in: layout,
            room: room, profile: profile, options: options, shouldStop: shouldStop)
    }

    /// The kind overload's search, near any of several items (decision 1209). With `nearAny`, a floor item is first
    /// offered the proposer's poses beside each of them (`Relationship.beside`, either side), then the plain search's
    /// poses, the nearest to any of them first; accepted places rank by the gap from the new footprint to the nearest
    /// of theirs, then by score. IDs the layout does not hold are passed over, and with none left the places rank by
    /// score alone. With `under`, a rug is instead first offered the middle of the rectangle those items want under them
    /// (`SizeChooser.rugFrame`), squared to it both ways, and the nearest place to it inside the room's bounding box;
    /// places then rank by how far the rug's center is from that middle. Decision 492's acceptance stands either way.
    /// A table lamp is offered only the tops `MountedPlacement.takesLamp` allows, and is told when none is free. A size
    /// that is not finite and positive finds no room, in the piece's bad-size words when `pieceID` is given;
    /// `pieceName` names the piece in the other words. The new item takes no ID among `avoiding` (decision 1500).
    public static func findRoom(
        kind: FurnitureKind, size: ItemSize, pieceID: String?, zoneID: String, nearAny: [String],
        under served: [String] = [], pieceName: String? = nil, in layout: Layout, room: PreparedRoom,
        profile: DesignProfile?, avoiding: Set<String> = [],
        options: SearchOptions = .standard, shouldStop: () -> Bool = { false }
    ) -> Found {
        guard isUsable(size) else {
            return .noRoom(
                pieceID.map { Refusal.badSize(pieceID: $0).description } ?? noRoomWords(kind: kind))
        }
        var template = ItemFactory.item(
            kind: kind, at: room.room.outlinePolygon.centroid, in: layout, avoiding: avoiding)
        template.zoneID = zoneID.isEmpty ? nil : zoneID
        let anchors = nearAny.compactMap { layout.item($0) }
        let middle = kind == .rug ? rugMiddle(under: served.compactMap { layout.item($0) }, size: size) : nil
        let gapToAnchors = { (item: PlacedItem) -> Double in
            if let middle { return item.position.distance(to: middle.position) }
            return anchors.map { item.footprint.shape.distance(to: $0.footprint.shape) }.min() ?? 0
        }
        let before = Set(hardFailures(in: layout, room: room, profile: profile))
        let directions = RoomDirections(room.room)
        let range = { (value: Double) in LengthRange(min: value, max: value) }
        var best: (item: PlacedItem, layout: Layout, score: Double, gap: Double)?
        var accepted = 0
        var foundLampSurface = false
        search: for mount in mounts(for: kind) {
            let intent = ItemIntent(
                id: template.id, kind: kind, zoneID: zoneID, widthRange: range(size.width),
                depthRange: range(size.depth), heightRange: range(size.height), required: false, isAnchor: false,
                mount: mount)
            if shouldStop() { return .stopped }
            var generator = SeededGenerator(seed: options.seed)
            var poses = PoseProposer.propose(
                for: intent, size: size, relationships: [], placed: layout.items, in: room, directions: directions,
                generator: &generator, limit: options.poseLimit, profile: profile
            ).poses
            if kind == .tableLamp {
                poses.removeAll { pose in
                    !MountedPlacement.takesLamp(
                        at: pose.position, among: layout.items, tolerance: room.constants.restingTolerance)
                }
                foundLampSurface = !poses.isEmpty
            }
            if !anchors.isEmpty || middle != nil {
                // Nearest first, so the search does not end on far places before it judges the near ones.
                let gaps = poses.map { pose in
                    PoseProposer.placedItem(intent, size: size, at: pose, placed: layout.items, in: room)
                        .map(gapToAnchors) ?? .infinity
                }
                poses = poses.indices.sorted { (gaps[$0], $0) < (gaps[$1], $1) }.map { poses[$0] }
            }
            if mount == .floor {
                // The poses beside each anchor first, then the plain search's, each once. `beside` alone offers no pose
                // elsewhere, and a pose that breaks it is not offered at all, so the plain search's follow.
                var beside: [Pose] = []
                for anchor in anchors {
                    if shouldStop() { return .stopped }
                    var besideGenerator = SeededGenerator(seed: options.seed)
                    beside += PoseProposer.propose(
                        for: intent, size: size,
                        relationships: [
                            .beside(item: template.id, target: .item(id: anchor.id), side: .either, gapRange: nil)
                        ], placed: layout.items, in: room, directions: directions, generator: &besideGenerator,
                        limit: options.poseLimit, profile: profile
                    ).poses.filter { !beside.contains($0) }
                }
                if let middle { beside += rugPoses(at: middle, size: size, room: room.room, directions: directions) }
                poses = beside + poses.filter { !beside.contains($0) }
            }
            for pose in poses {
                if shouldStop() { return .stopped }
                guard
                    let proposed = PoseProposer.placedItem(
                        intent, size: size, at: pose, placed: layout.items, in: room)
                else { continue }
                var item = template
                item.size = size
                item.position = proposed.position
                item.yawDegrees = proposed.yawDegrees
                item.elevation = proposed.elevation
                item.mount = proposed.mount
                item.pieceID = pieceID
                let applied = EditApplier.apply([.place(item: item)], to: layout, in: room, profile: profile)
                guard applied.refused.isEmpty, let placed = applied.layout, let landed = placed.item(item.id) else {
                    continue
                }
                guard Set(hardFailures(in: placed, room: room, profile: profile)).isSubset(of: before) else {
                    continue
                }
                let report = RuleCatalog.standard.evaluate(
                    prepared: room, layout: placed, mode: .scores, profile: profile)
                let score = PieceFit.plainScore(report)
                let gap = gapToAnchors(landed)
                if let current = best {
                    if gap < current.gap - 1e-6 || (abs(gap - current.gap) <= 1e-6 && score > current.score + 1e-9) {
                        best = (landed, placed, score, gap)
                    }
                } else {
                    best = (landed, placed, score, gap)
                }
                accepted += 1
                if accepted >= options.acceptedLimit { break search }
            }
        }
        guard let best else {
            if kind == .tableLamp, !foundLampSurface { return .noRoom(noLampSurfaceWords(pieceName)) }
            return .noRoom(pieceName.map { noRoomWords($0) } ?? noRoomWords(kind: kind))
        }
        return .placed(best.item, layout: best.layout)
    }

    /// "I found no place for <what> among the ones I tried. Drag it onto the plan to place it by hand, or make room
    /// first.": the search tries at most `SearchOptions.poseLimit` poses for each mount.
    static func noRoomWords(_ what: String) -> String {
        "I found no place for \(what) among the ones I tried. Drag it onto the plan to place it by hand, or make room "
            + "first."
    }

    /// "I found no place for a new armchair among the ones I tried. Make room first.": no piece to drag.
    static func noRoomWords(kind: FurnitureKind) -> String {
        "I found no place for a new \(kind.lowercaseWords.joined(separator: " ")) among the ones I tried. "
            + "Make room first."
    }

    /// "I found no free spot for Paper Shade Lamp on a table, dresser, desk, nightstand or sideboard. Make room on one, or
    /// add one first.", or "… for a new table lamp" with no piece. The proposer tries the middle of each top.
    static func noLampSurfaceWords(_ pieceName: String?) -> String {
        "I found no free spot for \(pieceName ?? "a new table lamp") on a table, dresser, desk, nightstand or sideboard. "
            + "Make room on one, or add one first."
    }

    // MARK: Helpers

    /// The middle and yaw of the rectangle `items` want under them: a table whole, a seat's or a bed's front.
    private static func rugMiddle(under items: [PlacedItem], size: ItemSize) -> Pose? {
        let range = { (value: Double) in LengthRange(min: value, max: value) }
        let rug = ItemIntent(
            id: "rug", kind: .rug, zoneID: "", widthRange: range(size.width), depthRange: range(size.depth),
            heightRange: range(size.height), required: false, isAnchor: false, mount: .floor)
        let members = items.map { item in
            (item: item, legs: item.kind.isSeating || item.kind == .bed ? Relationship.RugLegs.front : .all)
        }
        return SizeChooser.rugFrame(for: rug, serving: members).map {
            Pose(position: $0.center, yawDegrees: $0.yawDegrees)
        }
    }

    /// A rug at `middle`, turned as its rectangle and a quarter more, each there and as near there as keeps it inside
    /// the room's bounding box.
    private static func rugPoses(at middle: Pose, size: ItemSize, room: Room, directions: RoomDirections) -> [Pose] {
        let bounds = room.outlinePolygon.boundingBox
        let yaws = [0.0, 90.0].map { directions.nearest(to: Angle.normalized(middle.yawDegrees + $0)).yaw }
        let there = yaws.map { Pose(position: middle.position, yawDegrees: $0) }
        let inside = there.compactMap { pose -> Pose? in
            let box = OrientedBox(
                center: pose.position, width: size.width, depth: size.depth, yawDegrees: pose.yawDegrees)
            let extent = BoundingBox(enclosing: box.corners)
            guard extent.width <= bounds.width, extent.depth <= bounds.depth else { return nil }
            let x = min(max(pose.position.x, bounds.min.x + extent.width / 2), bounds.max.x - extent.width / 2)
            let z = min(max(pose.position.z, bounds.min.z + extent.depth / 2), bounds.max.z - extent.depth / 2)
            return Pose(position: Vec2(x: x, z: z), yawDegrees: pose.yawDegrees)
        }
        return there + inside.filter { !there.contains($0) }
    }

    /// Each failing hard finding as one string: its rule and the items, openings and features it names.
    static func hardFailures(in layout: Layout, room: PreparedRoom, profile: DesignProfile?) -> [String] {
        RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly, profile: profile).findings
            .filter { $0.severity == .hard && $0.status == .fail }
            .map { finding in
                [
                    finding.ruleID.rawValue, finding.itemIDs.sorted().joined(separator: ","),
                    finding.openingIDs.sorted().joined(separator: ","),
                    finding.featureIDs.sorted().joined(separator: ","),
                ].joined(separator: "|")
            }
    }

    static func hasUsableSize(_ piece: Piece) -> Bool {
        isUsable(piece.size)
    }

    private static func isUsable(_ size: ItemSize) -> Bool {
        [size.width, size.depth, size.height].allSatisfy { $0.isFinite && $0 > 0 }
    }

    /// Whether the item is locked, or carries a locked item (`Resting.riders`, as `EditApplier` reads it), which
    /// `EditApplier` refuses.
    static func isLocked(_ itemID: String, in layout: Layout, tolerance: Double) -> Bool {
        if layout.item(itemID)?.locked == true { return true }
        let riders = Set(Resting.riders(of: itemID, in: layout, tolerance: tolerance))
        return layout.items.contains { riders.contains($0.id) && $0.locked }
    }
}
