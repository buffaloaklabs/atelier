import Foundation

/// The blueprint look's labels on walls and openings (decision 408): a wall's ID and length ride its dimension line,
/// and an opening's ID and width sit between the wall and that line.
extension SceneBuilder {
    /// How far a wall may turn from the page's axes and still have its label ride its dimension line: 1°.
    static let axisTolerance = sin(1 * Double.pi / 180)
    /// Scene units between a wall's ID and its length on the dimension line.
    static let pairGap = 8.0
    /// How far the dimension break reaches past the pair along the line, and its height across it, in scene units.
    static let breakMargin = 8.0
    static let breakHeight = 16.0
    /// Where an opening's label sits: 0.2 m out on a wall along an axis, 0.25 m on an angled one.
    static let openingLabelOffset = 0.2
    static let angledOpeningLabelOffset = 0.25
    /// Where a wall's label goes when it cannot ride its line: beyond it, from 0.6 m out.
    static let beyondDimensionOffsets = [0.6, 0.8, 1.0, 1.25, 1.5]

    enum Orientation {
        case horizontal
        case vertical
        case angled
    }

    static func orientation(of direction: Vec2) -> Orientation {
        if abs(direction.z) <= axisTolerance { return .horizontal }
        if abs(direction.x) <= axisTolerance { return .vertical }
        return .angled
    }

    /// An opening's label: its ID and width, the kind's word first unless the ID already says it.
    static func openingText(_ opening: Opening) -> String {
        let said: String
        switch opening.kind {
        case .door: said = "door"
        case .window: said = "window"
        case .passage: said = "passage"
        case .closetDoor: said = "closet"
        }
        let first = opening.id.split(separator: "-").first.map(String.init)?.lowercased()
        let name = first == said ? opening.id : "\(words(for: opening.kind)) \(opening.id)"
        return "\(name) · \(Length.feetAndInches(opening.width))"
    }

    // MARK: Openings

    mutating func addBlueprintOpeningLabels() {
        for opening in room.openings {
            guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { continue }
            let text = SceneBuilder.openingText(opening)
            let outward = -inward
            let orientation = SceneBuilder.orientation(of: span.direction)
            var placed = false
            sizes: for size in labelSizes {
                let candidates: [LabelPlacer.Candidate]
                if orientation == .angled {
                    candidates = outsideCandidates(
                        [text], size: size, middle: span.midpoint, along: span.direction, outward: outward,
                        slides: [0, 0.25, -0.25, 0.5, -0.5], offsets: [SceneBuilder.angledOpeningLabelOffset])
                } else {
                    candidates = [0, 0.25, -0.25, 0.5, -0.5].map { slide in
                        let center = px(
                            span.midpoint + span.direction * slide + outward * SceneBuilder.openingLabelOffset)
                        return LabelPlacer.Candidate(
                            lines: [text], position: point(center), anchor: .middle, fontSize: size, cost: 0,
                            monospaced: true, vertical: orientation == .vertical)
                    }
                }
                // The first clear spot, nearest first.
                if let chosen = candidates.first(where: { placer.isFree($0.box) }) {
                    addLabel(chosen, subject: opening.id, style: .dimension)
                    placed = true
                    break sizes
                }
            }
            if !placed {
                placeOutside(
                    [text], subject: opening.id, middle: span.midpoint, along: span.direction, outward: outward,
                    slides: [0, 0.25, -0.25, 0.5, -0.5, 0.8, -0.8, 1.2, -1.2], style: .dimension)
            }
        }
    }

    // MARK: Walls

    mutating func addBlueprintWallLabels() {
        guard options.showWallIDs else { return }
        for wall in room.walls {
            let outward = -wall.inwardNormal
            let length = Length.feetAndInches(wall.length)
            if options.showDimensions, let line = dimensionLineByWall[wall.id], ridesItsLine(wall, line: line) {
                continue
            }
            let limit = wall.length / 2
            let slides = [0, 0.3, -0.3, 0.6, -0.6, 0.9, -0.9, 1.3, -1.3, 1.8, -1.8].filter { abs($0) <= limit }
            placeOutside(
                options.showDimensions ? [wall.id, length] : [wall.id], subject: wall.id,
                middle: wall.segment.midpoint, along: wall.segment.direction, outward: outward, slides: slides,
                offsets: options.showDimensions ? SceneBuilder.beyondDimensionOffsets : SceneBuilder.outsideOffsets)
        }
    }

    /// Places the wall's ID and length on its dimension line, sliding along it, and breaks the line under them;
    /// `false` when the wall is angled, the line too short, or no spot is clear.
    mutating func ridesItsLine(_ wall: Wall, line: Segment) -> Bool {
        let orientation = SceneBuilder.orientation(of: wall.segment.direction)
        guard orientation != .angled else { return false }
        let length = Length.feetAndInches(wall.length)
        // The barrier this line set, set aside while its own label is tried on it.
        let barrierIndex = placer.barriers.firstIndex(of: line)
        let dimensionIndex = placer.dimensionLines.firstIndex(of: line)
        if let barrierIndex { placer.barriers.remove(at: barrierIndex) }
        // Along the line in scene units, from its start, and the line's direction on the page.
        let along = line.direction
        for size in labelSizes {
            let idWidth = PlanScene.estimatedWidth(wall.id, fontSize: size, monospaced: true)
            let lengthWidth = PlanScene.estimatedWidth(length, fontSize: size, monospaced: true)
            let total = idWidth + SceneBuilder.pairGap + lengthWidth
            guard line.length >= total + 12 else { continue }
            for slide in [0, 0.3, -0.3, 0.6, -0.6, 0.9, -0.9] {
                let center = line.midpoint + along * (slide * scale)
                let fromStart = (center - line.a).dot(along)
                guard fromStart - total / 2 >= 0, fromStart + total / 2 <= line.length else { continue }
                let pair = pairCandidates(
                    wall.id, length, size: size, center: center, idWidth: idWidth, total: total,
                    vertical: orientation == .vertical)
                let box = pair.0.box.union(pair.1.box)
                guard placer.isFree(box) else { continue }
                // The break, the board's size: the pair's box widened by 8 each way along the line, 16 across.
                let half = (total / 2 + SceneBuilder.breakMargin)
                let across = SceneBuilder.breakHeight / 2
                let normal = Vec2(x: -along.z, z: along.x)
                let corners = [
                    center - along * half - normal * across, center + along * half - normal * across,
                    center + along * half + normal * across, center - along * half + normal * across,
                ]
                layers.dimensions.append(
                    PlanScene.Element(.polygon(corners.map(point)), style: .dimensionBreak, subject: wall.id))
                addLabel(pair.0, subject: wall.id, style: .dimension, halo: .ground)
                addLabel(pair.1, subject: wall.id, style: .label, bold: true, halo: .ground)
                // The line's barrier, split around the box the pair claims.
                let pieces = [
                    Segment(a: line.a, b: line.a + along * max(fromStart - half, 0)),
                    Segment(a: line.a + along * min(fromStart + half, line.length), b: line.b),
                ].filter { $0.length > 0.5 }
                placer.barriers += pieces
                if let dimensionIndex {
                    placer.dimensionLines.remove(at: dimensionIndex)
                    placer.dimensionLines += pieces
                }
                return true
            }
        }
        if let barrierIndex { placer.barriers.insert(line, at: barrierIndex) }
        return false
    }

    /// The ID and the length, side by side and centered on `center`: left to right on a horizontal line, bottom to
    /// top on a vertical one.
    func pairCandidates(
        _ id: String, _ length: String, size: Double, center: Vec2, idWidth: Double, total: Double, vertical: Bool
    ) -> (LabelPlacer.Candidate, LabelPlacer.Candidate) {
        let idStart: Vec2
        let lengthStart: Vec2
        if vertical {
            // Read bottom to top: the text runs toward -z on the page.
            idStart = Vec2(x: center.x, z: center.z + total / 2)
            lengthStart = Vec2(x: center.x, z: center.z + total / 2 - idWidth - SceneBuilder.pairGap)
        } else {
            idStart = Vec2(x: center.x - total / 2, z: center.z)
            lengthStart = Vec2(x: center.x - total / 2 + idWidth + SceneBuilder.pairGap, z: center.z)
        }
        return (
            LabelPlacer.Candidate(
                lines: [id], position: point(idStart), anchor: .start, fontSize: size, cost: 0, monospaced: true,
                vertical: vertical),
            LabelPlacer.Candidate(
                lines: [length], position: point(lengthStart), anchor: .start, fontSize: size, cost: 0,
                monospaced: true, vertical: vertical)
        )
    }

    // MARK: Items beside themselves (decision 409)

    /// Scene units between an item's drawn box and a label placed beside it.
    static let besideGap = 4.0

    /// Labels a small item just outside its drawn box, with no leader: below, above, right and left of it (a ceiling
    /// light: right, left, below, above), at each size, the first spot clear of every label, line and other item.
    /// Returns whether it did.
    mutating func placeBeside(_ item: PlacedItem) -> Bool {
        let corners = drawnBox(of: item).corners.map(px)
        let minX = corners.map(\.x).min() ?? 0
        let maxX = corners.map(\.x).max() ?? 0
        let minZ = corners.map(\.z).min() ?? 0
        let maxZ = corners.map(\.z).max() ?? 0
        let gap = SceneBuilder.besideGap
        let lines = [item.id]
        for size in labelSizes {
            let height = PlanScene.lineHeight * size
            let below = LabelPlacer.Candidate(
                lines: lines, position: PlanScene.Point(x: (minX + maxX) / 2, y: maxZ + gap + height / 2),
                anchor: .middle, fontSize: size, cost: 0, monospaced: true)
            let above = LabelPlacer.Candidate(
                lines: lines, position: PlanScene.Point(x: (minX + maxX) / 2, y: minZ - gap - height / 2),
                anchor: .middle, fontSize: size, cost: 0, monospaced: true)
            let right = LabelPlacer.Candidate(
                lines: lines, position: PlanScene.Point(x: maxX + gap, y: (minZ + maxZ) / 2), anchor: .start,
                fontSize: size, cost: 0, monospaced: true)
            let left = LabelPlacer.Candidate(
                lines: lines, position: PlanScene.Point(x: minX - gap, y: (minZ + maxZ) / 2), anchor: .end,
                fontSize: size, cost: 0, monospaced: true)
            let order = item.kind == .ceilingLight ? [right, left, below, above] : [below, above, right, left]
            if let chosen = order.first(where: { candidate in
                placer.isFree(candidate.box)
                    && placer.penalty(for: candidate.box, ignoring: item.id, hardOnly: true) == 0
                    && !placer.obstacles.contains { $0.owner == item.id && $0.shape.overlaps(candidate.box.shape) }
            }) {
                addLabel(chosen, subject: item.id)
                return true
            }
        }
        return false
    }
}
