import Foundation

/// Keeps track of where labels may go: the canvas, lines they must not cross, things they should not cover, and the
/// labels already placed.
struct LabelPlacer {
    struct Obstacle {
        var shape: ConvexShape
        /// The ID of the thing this is, so its own label may cover it.
        var owner: String?
        var weight: Double
        /// The shape's bounding box, to skip the exact test for shapes nowhere near.
        let bounds: PlanScene.Rect

        init(shape: ConvexShape, owner: String?, weight: Double) {
            self.shape = shape
            self.owner = owner
            self.weight = weight
            let box = shape.boundingBox
            self.bounds = PlanScene.Rect(minX: box.min.x, minY: box.min.z, maxX: box.max.x, maxY: box.max.z)
        }
    }

    struct Candidate {
        var lines: [String]
        var position: PlanScene.Point
        var anchor: PlanScene.TextAnchor
        var fontSize: Double
        var cost: Double
        /// Measured as the blueprint look's monospaced text.
        var monospaced = false
        /// Turned a quarter turn counterclockwise, along a vertical wall (decision 408).
        var vertical = false
        /// Room around the text, each way across and up and down: a tag's box (decision 410).
        var padding = PlanScene.Point(x: 0, y: 0)

        var box: PlanScene.Rect { textBox.padded(by: padding) }

        /// The text's own box, without the padding.
        var textBox: PlanScene.Rect {
            vertical
                ? PlanScene.verticalTextBox(
                    lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: monospaced)
                : PlanScene.textBox(
                    lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: monospaced)
        }

        /// The text element this candidate draws.
        func shape(bold: Bool) -> PlanScene.Shape {
            vertical
                ? .verticalText(lines: lines, position: position, anchor: anchor, fontSize: fontSize, bold: bold)
                : .text(lines: lines, position: position, anchor: anchor, fontSize: fontSize, bold: bold)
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
        let padded = box.expanded(by: 1)
        let shape = padded.shape
        return obstacles.reduce(0) { total, obstacle in
            guard obstacle.owner == nil || obstacle.owner != owner else { return total }
            guard !hardOnly || obstacle.weight >= 100 else { return total }
            guard obstacle.bounds.intersects(padded) else { return total }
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
        guard max(segment.a.x, segment.b.x) >= rect.minX, min(segment.a.x, segment.b.x) <= rect.maxX,
            max(segment.a.z, segment.b.z) >= rect.minY, min(segment.a.z, segment.b.z) <= rect.maxY
        else { return false }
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
    /// The rectangle grown by `padding.x` each way across and `padding.y` up and down.
    func padded(by padding: PlanScene.Point) -> PlanScene.Rect {
        PlanScene.Rect(
            minX: minX - padding.x, minY: minY - padding.y, maxX: maxX + padding.x, maxY: maxY + padding.y)
    }

    var shape: ConvexShape {
        ConvexShape(vertices: corners.map { Vec2(x: $0.x, z: $0.y) })
    }
}
