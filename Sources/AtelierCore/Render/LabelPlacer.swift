import Foundation

/// Keeps track of where labels may go: the canvas, lines they must not cross, things they should not cover, and the
/// labels already placed.
struct LabelPlacer {
    struct Obstacle {
        var shape: ConvexShape
        /// The ID of the thing this is, so its own label may cover it.
        var owner: String?
        var weight: Double
    }

    struct Candidate {
        var lines: [String]
        var position: PlanScene.Point
        var anchor: PlanScene.TextAnchor
        var fontSize: Double
        var cost: Double

        var box: PlanScene.Rect {
            PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize)
        }
    }

    let canvas: PlanScene.Rect
    var placed: [PlanScene.Rect] = []
    /// Walls, the outline and dimension lines, which no label may cross.
    var barriers: [Segment] = []
    var obstacles: [Obstacle] = []
    /// The wall dimension lines, also in `barriers`; leaders keep off them and labels outside the room keep away.
    var dimensionLines: [Segment] = []
    /// Leader lines already drawn: no label box may cover one, and a new leader that crosses one costs more.
    var leaders: [Segment] = []

    init(canvas: PlanScene.Rect) {
        self.canvas = canvas
    }

    mutating func claim(_ box: PlanScene.Rect) {
        placed.append(box)
    }

    /// Inside the canvas, clear of every placed label, and crossing no barrier.
    func isFree(_ box: PlanScene.Rect) -> Bool {
        let padded = box.expanded(by: 2)
        guard canvas.contains(box) else { return false }
        guard !placed.contains(where: { $0.intersects(padded) }) else { return false }
        guard !barriers.contains(where: { LabelPlacer.crosses($0, box.expanded(by: PlanScene.wallThickness / 2 + 2)) })
        else { return false }
        return !leaders.contains { LabelPlacer.crosses($0, box.expanded(by: 1)) }
    }

    /// The summed weight of the obstacles the box covers, other than `owner`'s own. With `hardOnly`, only obstacles
    /// of weight 100 (items and features) count.
    func penalty(for box: PlanScene.Rect, ignoring owner: String?, hardOnly: Bool = false) -> Double {
        let shape = box.expanded(by: 1).shape
        return obstacles.reduce(0) { total, obstacle in
            guard obstacle.owner == nil || obstacle.owner != owner else { return total }
            guard !hardOnly || obstacle.weight >= 100 else { return total }
            return obstacle.shape.overlaps(shape) ? total + obstacle.weight : total
        }
    }

    /// The free candidate with the lowest cost plus penalty, or `nil` when none is free.
    func choose(_ candidates: [Candidate], owner: String?) -> Candidate? {
        var best: (score: Double, candidate: Candidate)?
        for candidate in candidates where isFree(candidate.box) {
            let score = candidate.cost + penalty(for: candidate.box, ignoring: owner)
            if best == nil || score < best!.score {
                best = (score, candidate)
            }
        }
        return best?.candidate
    }

    /// The distance from `segment` to the rectangle, 0 when it touches or enters it.
    static func distance(_ segment: Segment, _ rect: PlanScene.Rect) -> Double {
        if crosses(segment, rect) { return 0 }
        let corners = rect.corners.map { Vec2(x: $0.x, z: $0.y) }
        return corners.indices.map { index in
            segment.distance(to: Segment(a: corners[index], b: corners[(index + 1) % corners.count]))
        }.min() ?? 0
    }

    static func crosses(_ segment: Segment, _ rect: PlanScene.Rect) -> Bool {
        let inside = { (point: Vec2) in
            point.x > rect.minX && point.x < rect.maxX && point.z > rect.minY && point.z < rect.maxY
        }
        if inside(segment.a) || inside(segment.b) { return true }
        let corners = rect.corners.map { Vec2(x: $0.x, z: $0.y) }
        for index in corners.indices {
            if segment.intersects(Segment(a: corners[index], b: corners[(index + 1) % corners.count])) { return true }
        }
        return false
    }
}

extension PlanScene.Rect {
    var shape: ConvexShape {
        ConvexShape(vertices: corners.map { Vec2(x: $0.x, z: $0.y) })
    }
}
