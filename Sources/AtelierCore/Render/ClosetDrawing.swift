import Foundation

/// A room's closets in the blueprint look (decision 1318): each one's floor and outline, its label, and the room the
/// wall labels and dimension lines leave for it. The classic look draws neither a closet nor an item standing in one.
extension SceneBuilder {
    /// A closet's outline in scene units.
    struct ClosetShape {
        var id: String
        var polygon: Polygon
    }

    // MARK: The classic look

    /// What the classic look draws of `layout` and `report`: the room's items alone, and no finding about a closet.
    /// The report's verdict and score are read apart from this, so the line under the title stays the whole layout's,
    /// as a plan made from `ClosetItemsNote`'s layout and report has it (decision 1317).
    static func withoutClosets(
        _ layout: Layout?, _ report: RuleReport?, in room: Room
    ) -> (layout: Layout?, report: RuleReport?) {
        guard let closets = room.closets, !closets.isEmpty else { return (layout, report) }
        let closetItemIDs = Set((layout.map { ClosetRegions.closetItems(of: $0, in: room) } ?? []).map(\.id))
        // A finding about a closet's door or its walkway names no item; its message starts with the closet
        // (decision 1315).
        let prefixes = closets.map { ClosetRegions.messagePrefix($0.id) }
        var shown = report
        shown?.findings.removeAll { finding in
            (!finding.itemIDs.isEmpty && finding.itemIDs.allSatisfy(closetItemIDs.contains))
                || prefixes.contains { finding.message.hasPrefix($0) }
        }
        return (layout.map { ClosetRegions.split($0, in: room).room }, shown)
    }

    // MARK: The space

    /// Draws each closet's floor just over the room's and its outline under the walls, open at each doorway. The strip
    /// between the room's wall and the closet stays page. No label may cross the outline, as none may cross a wall, nor
    /// go through a doorway: the barriers are the whole closed outline (decision 1435).
    mutating func addClosets() {
        for closet in closets {
            let outline = closet.outline.map(px)
            closetShapes.append(ClosetShape(id: closet.id, polygon: Polygon(vertices: outline)))
            layers.floor.append(
                PlanScene.Element(.polygon(outline.map(point)), style: .closetFloor, subject: closet.id))
            let shapes: [PlanScene.Shape] =
                closet.outlineBetweenDoorways(in: room)?.map { .polyline($0.map(px).map(point)) }
                ?? [.polygon(outline.map(point))]
            layers.closetWalls += shapes.map { PlanScene.Element($0, style: .closetWall, subject: closet.id) }
            placer.barriers += polygonEdges(outline)
        }
    }

    /// The closet a leader starts in: its own when `subject` is a closet, else the one holding `start`, in scene units.
    /// Its leader may cross that closet's outline, which a narrow closet's labels cannot do without.
    func closetShape(of subject: String, at start: Vec2) -> ClosetShape? {
        closetShapes.first { $0.id == subject } ?? closetShapes.first { $0.polygon.contains(start) }
    }

    /// How far outside `wall` the part of `closet` straight out from it starts and ends, in meters; `nil` when none of
    /// it is there, or it starts too far away (`Closet.maximumWallGap`) to be behind this wall.
    func reach(of closet: Closet, beyond wall: Wall) -> (near: Double, far: Double)? {
        let outward = -wall.inwardNormal
        // Farther out than any room is wide.
        let away = outward * 1000
        let part = closet.polygon.clipped(toConvex: [wall.start, wall.end, wall.end + away, wall.start + away])
        guard part.area > 1e-6 else { return nil }
        let distances = part.vertices.map { ($0 - wall.start).dot(outward) }
        guard let near = distances.min(), let far = distances.max(), near <= Closet.maximumWallGap + 1e-6 else {
            return nil
        }
        return (near, far)
    }

    /// How far the closets behind `wall` reach outside it, in meters, for something drawn over `band` beyond that: 0
    /// with none. A closet is ignored when the band moved past it would enter the room, as past a closet standing in a
    /// bay of the room, whose side walls face each other across it.
    func closetReach(beyond wall: Wall, for band: ClosedRange<Double>) -> Double {
        closets.compactMap { reach(of: $0, beyond: wall)?.far }
            .filter { isOutsideRoom(beyond: wall, from: $0 + band.lowerBound, to: $0 + band.upperBound) }
            .max() ?? 0
    }

    /// Whether the strip as long as `wall`, `from` to `to` meters outside it, holds none of the room.
    func isOutsideRoom(beyond wall: Wall, from: Double, to: Double) -> Bool {
        let outward = -wall.inwardNormal
        let strip = ConvexShape(vertices: [
            wall.start + outward * from, wall.end + outward * from, wall.end + outward * to,
            wall.start + outward * to,
        ])
        return !room.outlinePolygon.overlaps(strip)
    }

    /// The strip a dimension line takes, with the label riding it, in meters beyond the wall or its closet.
    var dimensionBand: ClosedRange<Double> {
        let half = SceneBuilder.breakHeight * textScale / 2 / scale
        return dimensionOffset - half...dimensionOffset + half
    }

    /// Where a wall's label goes when it does not ride its line: how far its closet moves it, and the offsets to try
    /// from there, none of which puts it in the room. With no closet behind the wall, or none it can go beyond, it is
    /// placed from the wall, at `offsets` unchecked. `behind` is the closets to clear, every one when `nil`.
    func wallLabelPlaces(
        _ lines: [String], beyond wall: Wall, offsets: [Double], behind: [Closet]? = nil
    ) -> (reach: Double, offsets: [Double]) {
        let closets = behind ?? closets
        guard !closets.isEmpty, let size = labelSizes.first else { return (0, offsets) }
        let box = textBox(lines: lines, at: PlanScene.Point(x: 0, y: 0), anchor: .middle, fontSize: size)
        let isBesideWall = abs(wall.inwardNormal.x) > 0.5
        let extent = (isBesideWall ? box.maxX - box.minX : box.maxY - box.minY) / scale
        for reach in closets.compactMap({ reach(of: $0, beyond: wall)?.far }).sorted(by: >) {
            let clear = offsets.filter {
                isOutsideRoom(beyond: wall, from: reach + $0, to: reach + $0 + extent)
            }
            if !clear.isEmpty { return (reach, clear) }
        }
        return (0, offsets)
    }

    /// Where the label of an opening into a closet may sit, in meters outside its wall: `standard` past the closet's
    /// near face, inside it, then `standard` past its far one, and 0.1 m more for a small plan, whose text needs more
    /// room; neither of those when it is in the room. `nil` for an opening that leads into no closet.
    func closetLabelOffsets(for opening: Opening, standard: Double) -> [Double]? {
        guard let closet = closets.first(where: { $0.openingIDs.contains(opening.id) }),
            let wall = room.wall(opening.wallID), let reach = reach(of: closet, beyond: wall)
        else { return nil }
        let beyond = [standard, standard + 0.1].filter {
            isOutsideRoom(beyond: wall, from: reach.far, to: reach.far + $0 + standard)
        }
        return [reach.near + standard] + beyond.map { reach.far + $0 }
    }

    /// Where the label of an opening into a closet goes when none of `closetLabelOffsets`' places is clear: out
    /// from that closet's far face; `nil` for an opening that leads into no closet.
    func closetLabelPlaces(_ lines: [String], for opening: Opening) -> (reach: Double, offsets: [Double])? {
        guard let closet = closets.first(where: { $0.openingIDs.contains(opening.id) }),
            let wall = room.wall(opening.wallID)
        else { return nil }
        return wallLabelPlaces(lines, beyond: wall, offsets: SceneBuilder.outsideOffsets, behind: [closet])
    }

    // MARK: The label

    /// The closet's name, else its ID, and its inside size along and across its door's wall.
    static func closetLabel(_ closet: Closet, in room: Room) -> (name: String, size: String?) {
        (closet.name ?? closet.id, closet.sizeText(in: room))
    }

    /// Labels each closet inside itself where the text fits clear of its items and every label, on one line, turned
    /// when it does not fit level, then on two; else beside it with a leader.
    mutating func addClosetLabels() {
        for (closet, shape) in zip(closets, closetShapes) {
            let label = SceneBuilder.closetLabel(closet, in: room)
            let line = ([label.name] + [label.size].compactMap { $0 }).joined(separator: " · ")
            let variants = [[line]] + (label.size.map { [[label.name, $0]] } ?? [])
            let spots = SceneBuilder.interiorSpots(of: shape.polygon)
            if placeInside(closet, shape: shape, variants: variants, spots: spots) { continue }
            // The leader starts on the closet's floor, not on an item or a label, so it points at the closet.
            let bounds = closet.polygon.boundingBox
            let box = OrientedBox(center: bounds.center, width: bounds.width, depth: bounds.depth, yawDegrees: 0)
            let bare = spots.filter(isBareFloor).map { Vec2(x: $0.x, z: $0.y) }
            let start =
                bare.first { leaderIsClear([line], subject: closet.id, box: box, start: $0) } ?? bare.first
                ?? spots.first.map { Vec2(x: $0.x, z: $0.y) } ?? shape.polygon.centroid
            placeLeader([line], subject: closet.id, box: box, start: start)
        }
    }

    /// Whether the leader `placeLeader` would draw from `start` crosses no label.
    private func leaderIsClear(_ lines: [String], subject: String, box: OrientedBox, start: Vec2) -> Bool {
        let shared = sharedLeaderDirection(at: px(box.center))
        for size in labelSizes {
            let candidates = leaderCandidates(
                lines, subject: subject, box: box, size: size, from: start, avoiding: shared
            ).usable
            guard let chosen = placer.choose(candidates, owner: subject) else { continue }
            let leader = Segment(a: start, b: SceneBuilder.nearestPoint(on: chosen.box, to: start))
            return !placer.placed.contains { LabelPlacer.crosses(leader, $0.expanded(by: 1)) }
        }
        return false
    }

    /// Whether nothing stands at `spot` and no label covers it, with room for a leader's dot.
    private func isBareFloor(_ spot: PlanScene.Point) -> Bool {
        let dot = PlanScene.Rect(minX: spot.x, minY: spot.y, maxX: spot.x, maxY: spot.y).expanded(by: 4)
        return placer.penalty(for: dot, ignoring: nil, hardOnly: true) == 0
            && !placer.placed.contains { $0.intersects(dot) }
    }

    /// Points of the polygon on a grid over its bounding box, nearest the box's center first.
    static func interiorSpots(of polygon: Polygon) -> [PlanScene.Point] {
        let box = polygon.boundingBox
        let steps = [0.0, 0.2, -0.2, 0.4, -0.4, 0.6, -0.6, 0.8, -0.8]
        let spots = steps.flatMap { u in
            steps.map { v in
                box.center + Vec2(x: u * box.width / 2, z: v * box.depth / 2)
            }
        }
        return spots.filter(polygon.contains).enumerated()
            .sorted {
                let first = $0.element.distance(to: box.center)
                let second = $1.element.distance(to: box.center)
                return first != second ? first < second : $0.offset < $1.offset
            }
            .map { PlanScene.Point(x: $0.element.x, y: $0.element.z) }
    }

    private mutating func placeInside(
        _ closet: Closet, shape: ClosetShape, variants: [[String]], spots: [PlanScene.Point]
    ) -> Bool {
        // Clear of a door's swing first, then over one.
        for hardOnly in [false, true] {
            if let candidate = insideCandidate(
                closet, shape: shape, variants: variants, spots: spots, hardOnly: hardOnly)
            {
                addLabel(candidate, subject: closet.id)
                return true
            }
        }
        return false
    }

    private func insideCandidate(
        _ closet: Closet, shape: ClosetShape, variants: [[String]], spots: [PlanScene.Point], hardOnly: Bool
    ) -> LabelPlacer.Candidate? {
        // The label stands off the dashed front of what hangs in the closet (decision 2089).
        let overhead = overheadFronts
        for lines in variants {
            for size in labelSizes {
                for vertical in [false, true] {
                    for spot in spots {
                        let candidate = LabelPlacer.Candidate(
                            lines: lines, position: spot, anchor: .middle, fontSize: size, cost: 0, monospaced: true,
                            vertical: vertical)
                        // `isFree` keeps the box off the outline, so a box whose center is inside is inside.
                        guard placer.isFree(candidate.box), !SceneBuilder.strikes(candidate, overhead),
                            shape.polygon.contains(
                                Vec2(x: candidate.box.center.x, z: candidate.box.center.y)),
                            placer.penalty(for: candidate.box, ignoring: closet.id, hardOnly: hardOnly) == 0
                        else { continue }
                        return candidate
                    }
                }
            }
        }
        return nil
    }
}

extension Closet {
    /// The outline without its doorways, in room meters (decision 1435): one line from the end of each doorway around
    /// to the start of the next, each of its ends carried in to the room's wall line as the doorway's jamb. `nil` when
    /// the doorways cannot be read (`doorways(in:)`).
    func outlineBetweenDoorways(in room: Room) -> [[Vec2]]? {
        guard let doorways = doorways(in: room)?.sorted(by: { ($0.edge, $0.start) < ($1.edge, $1.start) }),
            !doorways.isEmpty
        else { return nil }
        let edges = polygon.normalized().edges
        return doorways.indices.map { index in
            let from = doorways[index]
            let isLast = index == doorways.count - 1
            let to = doorways[isLast ? 0 : index + 1]
            // The corners passed on the way, the whole way around when one doorway is both ends.
            let corners = to.edge - from.edge + (isLast ? edges.count : 0)
            var line = [from.wallEnd, edges[from.edge].point(at: from.end)]
            line += (0..<corners).map { edges[(from.edge + $0) % edges.count].b }
            line += [edges[to.edge].point(at: to.start), to.wallStart]
            // A doorway that ends at a corner, or a closet right on the wall line, repeats a point.
            return line.reduce(into: [Vec2]()) { kept, point in
                if kept.last.map({ $0.distance(to: point) > 1e-9 }) ?? true { kept.append(point) }
            }
        }
    }

    /// "9′ 10″ × 6′ 6½″": its inside size along by across its door's wall, as its label on the plan says it; `nil` when
    /// its first opening is unknown. The studio's words read it too, so the two never differ (decision 1322).
    public func sizeText(in room: Room) -> String? {
        size(in: room).map { "\(Length.feetAndInches($0.along)) × \(Length.feetAndInches($0.across))" }
    }
}
