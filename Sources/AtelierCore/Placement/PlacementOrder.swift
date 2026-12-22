import Foundation

/// The order the placement guide proposes for a layout's pieces (decision 1295). It is a suggestion: the owner may make
/// any piece active.
public enum PlacementOrder {
    /// Item IDs in the order to place them (spec, "Order"), each tie broken by the targets' order, the layout's:
    ///
    /// 1. Ceiling pieces.
    /// 2. Rugs, largest footprint area first.
    /// 3. Floor pieces with a `wallID`, largest area first.
    /// 4. The other floor pieces, largest area first.
    /// 5. Surface pieces, in the order their supports took; one whose support is not yet placed in the order, is not a
    ///    target or is missing comes last among them, in the targets' order.
    /// 6. Wall pieces, by their wall's index in `room.walls` (a wall piece with no wall last), then by the distance of
    ///    the ghost's center along the wall from its start.
    ///
    /// When an item is emitted, the rest of its twin group (`groupID`) follows at once, in the group's own order.
    public static func order(_ targets: [PlacementTarget], in room: Room) -> [String] {
        let indexed = Array(targets.enumerated())
        var emitted: [String] = []
        var done = Set<String>()
        var groups: [String: [String]] = [:]
        for target in targets { groups[target.groupID, default: []].append(target.itemID) }

        func emit(_ target: PlacementTarget) {
            guard !done.contains(target.itemID) else { return }
            for id in [target.itemID] + (groups[target.groupID] ?? []) where !done.contains(id) {
                done.insert(id)
                emitted.append(id)
            }
        }

        func byArea(_ entries: [(offset: Int, element: PlacementTarget)]) -> [PlacementTarget] {
            entries.sorted { a, b in
                let areaA = a.element.size.width * a.element.size.depth
                let areaB = b.element.size.width * b.element.size.depth
                if abs(areaA - areaB) > 1e-12 { return areaA > areaB }
                return a.offset < b.offset
            }.map(\.element)
        }

        for entry in indexed where entry.element.placementClass == .ceiling { emit(entry.element) }
        let floor = indexed.filter { $0.element.placementClass == .floor }
        byArea(floor.filter { $0.element.kind == .rug }).forEach(emit)
        byArea(floor.filter { $0.element.kind != .rug && $0.element.wallID != nil }).forEach(emit)
        byArea(floor.filter { $0.element.kind != .rug && $0.element.wallID == nil }).forEach(emit)

        // Each step takes the surface piece whose support came earliest, so a piece standing on another surface piece
        // follows it; what is left once no support is in the order goes last.
        var surface = indexed.filter { $0.element.placementClass == .surface }.map(\.element)
        while !surface.isEmpty {
            let position = Dictionary(emitted.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let ready = surface.enumerated().compactMap { index, target -> (rank: Int, index: Int)? in
                guard let support = target.supportID, let rank = position[support] else { return nil }
                return (rank, index)
            }
            guard let next = ready.min(by: { ($0.rank, $0.index) < ($1.rank, $1.index) }) else {
                surface.forEach(emit)
                break
            }
            emit(surface[next.index])
            surface.removeAll { done.contains($0.itemID) }
        }

        let wallIndex = Dictionary(room.walls.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let walls = indexed.filter { $0.element.placementClass == .wall }.map { entry in
            let wall = entry.element.wallID.flatMap { id in room.walls.first { $0.id == id } }
            let along = wall.map { (entry.element.pose.center - $0.start).dot($0.segment.direction) } ?? 0
            let index = entry.element.wallID.flatMap { wallIndex[$0] } ?? Int.max
            return (target: entry.element, wall: index, along: along, offset: entry.offset)
        }
        let sortedWalls = walls.sorted { a, b in
            if a.wall != b.wall { return a.wall < b.wall }
            if abs(a.along - b.along) > 1e-9 { return a.along < b.along }
            return a.offset < b.offset
        }
        for entry in sortedWalls { emit(entry.target) }

        return emitted
    }
}

/// Measured instances of a twin group matched to its targets (decision 1295). The real pieces of a group are
/// interchangeable, so each reading goes to the target that makes the total slide least.
public enum TwinAssignment {
    /// Every assignment is tried while both the readings and the targets number at most this; beyond, nearest pairs
    /// first. Six is the spec's (six dining chairs, 720 assignments).
    public static let exhaustiveLimit = 6

    /// For each measured center, the target it is assigned, minimizing the total distance: every assignment is tried
    /// while the readings and the targets both number `exhaustiveLimit` or fewer; with more of either, nearest-first.
    ///
    /// With more readings than targets, the readings left over get nil: those that make the total least when left out,
    /// or nearest-first those still unpaired once every target is taken. With more targets than readings, no element
    /// names the targets left over.
    ///
    /// As many pairs are made as the fewer of the two; each target takes at most one reading. Equal totals go to the
    /// assignment that gives the earlier reading the earlier target, so the answer is the same every time.
    /// Nearest-first takes the closest remaining pair each step, the earlier reading and then the earlier target on a
    /// tie.
    public static func assign(measured: [Vec2], to targets: [(itemID: String, center: Vec2)]) -> [String?] {
        guard !measured.isEmpty, !targets.isEmpty else { return Array(repeating: nil, count: measured.count) }
        let indices =
            measured.count <= exhaustiveLimit && targets.count <= exhaustiveLimit
            ? exhaustive(measured: measured, targets: targets.map(\.center))
            : nearestFirst(measured: measured, targets: targets.map(\.center))
        return indices.map { $0.map { targets[$0].itemID } }
    }

    private static func exhaustive(measured: [Vec2], targets: [Vec2]) -> [Int?] {
        let pairs = min(measured.count, targets.count)
        var current: [Int?] = Array(repeating: nil, count: measured.count)
        var used = Array(repeating: false, count: targets.count)
        var best: (total: Double, assignment: [Int?])?

        func search(_ reading: Int, made: Int, total: Double) {
            if let best, total > best.total + 1e-12 { return }
            // Readings left must still be enough to make every pair.
            guard made + (measured.count - reading) >= pairs else { return }
            if reading == measured.count {
                if best.map({ total < $0.total - 1e-12 }) ?? true { best = (total, current) }
                return
            }
            if made < pairs {
                for target in targets.indices where !used[target] {
                    used[target] = true
                    current[reading] = target
                    search(reading + 1, made: made + 1, total: total + measured[reading].distance(to: targets[target]))
                    current[reading] = nil
                    used[target] = false
                }
            }
            search(reading + 1, made: made, total: total)
        }

        search(0, made: 0, total: 0)
        return best?.assignment ?? current
    }

    private static func nearestFirst(measured: [Vec2], targets: [Vec2]) -> [Int?] {
        var candidates: [(distance: Double, reading: Int, target: Int)] = []
        for reading in measured.indices {
            for target in targets.indices {
                candidates.append((measured[reading].distance(to: targets[target]), reading, target))
            }
        }
        candidates.sort { a, b in
            if a.distance != b.distance { return a.distance < b.distance }
            return (a.reading, a.target) < (b.reading, b.target)
        }
        var result: [Int?] = Array(repeating: nil, count: measured.count)
        var used = Array(repeating: false, count: targets.count)
        for candidate in candidates where result[candidate.reading] == nil && !used[candidate.target] {
            result[candidate.reading] = candidate.target
            used[candidate.target] = true
        }
        return result
    }
}
