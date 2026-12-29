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
        // A pass-through always says so, whatever its ID (decision 631).
        let passThrough = opening.kind == .passage && !opening.isWayIn()
        let name = first == said && !passThrough ? opening.id : "\(words(for: opening)) \(opening.id)"
        return "\(name) · \(Length.feetAndInches(opening.width))"
    }

    // MARK: Openings

    mutating func addBlueprintOpeningLabels() {
        for opening in room.openings {
            guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { continue }
            let outward = -inward
            let orientation = SceneBuilder.orientation(of: span.direction)
            // An opening into a closet is labeled inside the closet, or beyond it, clear of what stands there, and
            // without the kind's word, which the closet around the label says (decision 1318).
            let standard =
                orientation == .angled ? SceneBuilder.angledOpeningLabelOffset : SceneBuilder.openingLabelOffset
            let closetOffsets = closetLabelOffsets(for: opening, standard: standard)
            let text =
                closetOffsets == nil
                ? SceneBuilder.openingText(opening) : "\(opening.id) · \(Length.feetAndInches(opening.width))"
            let offsets = closetOffsets ?? [standard]
            let overhead = overheadFronts
            // Into a closet, clear of a door's swing first, then over one.
            let passes = closetOffsets == nil ? [false] : [false, true]
            let tries = passes.flatMap { hardOnly in offsets.map { (hardOnly: hardOnly, offset: $0) } }
            var placed = false
            tries: for (hardOnly, offset) in tries {
                for size in labelSizes {
                    let candidates: [LabelPlacer.Candidate]
                    if orientation == .angled {
                        candidates = outsideCandidates(
                            [text], size: size, middle: span.midpoint, along: span.direction, outward: outward,
                            slides: [0, 0.25, -0.25, 0.5, -0.5], offsets: [offset])
                    } else {
                        candidates = [0, 0.25, -0.25, 0.5, -0.5].map { slide in
                            let center = px(span.midpoint + span.direction * slide + outward * offset)
                            return LabelPlacer.Candidate(
                                lines: [text], position: point(center), anchor: .middle, fontSize: size, cost: 0,
                                monospaced: true, vertical: orientation == .vertical)
                        }
                    }
                    // The first clear spot, nearest first.
                    if let chosen = candidates.first(where: {
                        placer.isFree($0.box)
                            && (closetOffsets == nil
                                // Off the dashed front of what hangs in the closet (decision 2089).
                                || placer.penalty(for: $0.box, ignoring: nil, hardOnly: hardOnly) == 0
                                    && !SceneBuilder.strikes($0, overhead))
                    }) {
                        addLabel(chosen, subject: opening.id, style: .dimension)
                        placed = true
                        break tries
                    }
                }
            }
            if !placed {
                // Out from the closet's far face, or from the wall when there is no closet or the room is past it.
                let places = closetLabelPlaces([text], for: opening) ?? (0, SceneBuilder.outsideOffsets)
                placeOutside(
                    [text], subject: opening.id, middle: span.midpoint + outward * places.reach,
                    along: span.direction, outward: outward,
                    slides: [0, 0.25, -0.25, 0.5, -0.5, 0.8, -0.8, 1.2, -1.2], offsets: places.offsets,
                    style: .dimension)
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
            let lines = options.showDimensions ? [wall.id, length] : [wall.id]
            // Beyond the closet behind the wall, when there is one (decision 1318).
            let places = wallLabelPlaces(
                lines, beyond: wall,
                offsets: options.showDimensions ? SceneBuilder.beyondDimensionOffsets : SceneBuilder.outsideOffsets)
            let limit = wall.length / 2
            let slides = [0, 0.3, -0.3, 0.6, -0.6, 0.9, -0.9, 1.3, -1.3, 1.8, -1.8].filter { abs($0) <= limit }
            let nearby = self
            placeOutside(
                lines, subject: wall.id, middle: wall.segment.midpoint + outward * places.reach,
                along: wall.segment.direction, outward: outward, slides: slides, offsets: places.offsets,
                lastResort: { nearby.clearSpot(near: wall, text: lines.joined(separator: "  ")) })
        }
    }

    /// How far around a wall's middle `clearSpot` looks, and its step, in meters.
    static let clearSpotReach = 1.6
    static let clearSpotStep = 0.1

    /// The clear spot outside the room nearest `wall`'s middle for `text` on one line, at the largest size that has one
    /// (decision 1751): for a jog a few inches long, whose neighbor runs right where its own label would go. `nil` when
    /// nothing near it is clear.
    func clearSpot(near wall: Wall, text: String) -> LabelPlacer.Candidate? {
        let middle = px(wall.segment.midpoint)
        let center = Segment(a: middle, b: middle)
        let count = Int((SceneBuilder.clearSpotReach / SceneBuilder.clearSpotStep).rounded())
        let outline = Polygon(vertices: room.outlinePolygon.vertices.map(px))
        for size in labelSizes {
            var best: (distance: Double, candidate: LabelPlacer.Candidate)?
            for row in -count...count {
                for column in -count...count {
                    let step = Vec2(x: Double(column), z: Double(row)) * (SceneBuilder.clearSpotStep * scale)
                    let candidate = LabelPlacer.Candidate(
                        lines: [text], position: point(middle + step), anchor: .middle, fontSize: size, cost: 0,
                        monospaced: true)
                    let distance = LabelPlacer.distance(center, candidate.box)
                    guard distance < best?.distance ?? .infinity, placer.isFree(candidate.box),
                        placer.penalty(for: candidate.box, ignoring: nil) == 0,
                        !outline.overlaps(candidate.box.shape)
                    else { continue }
                    best = (distance, candidate)
                }
            }
            if let best { return best.candidate }
        }
        return nil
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
            let total = idWidth + SceneBuilder.pairGap * textScale + lengthWidth
            guard line.length >= total + 12 * textScale else { continue }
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
                let half = (total / 2 + SceneBuilder.breakMargin * textScale)
                let across = SceneBuilder.breakHeight * textScale / 2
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
            lengthStart = Vec2(x: center.x, z: center.z + total / 2 - idWidth - SceneBuilder.pairGap * textScale)
        } else {
            idStart = Vec2(x: center.x - total / 2, z: center.z)
            lengthStart = Vec2(x: center.x - total / 2 + idWidth + SceneBuilder.pairGap * textScale, z: center.z)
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
    /// The texts of `variants` are tried in order at each size. Returns whether it did.
    mutating func placeBeside(_ item: PlacedItem, _ variants: [[String]]) -> Bool {
        let corners = drawnBox(of: item).corners.map(px)
        let minX = corners.map(\.x).min() ?? 0
        let maxX = corners.map(\.x).max() ?? 0
        let minZ = corners.map(\.z).min() ?? 0
        let maxZ = corners.map(\.z).max() ?? 0
        let gap = SceneBuilder.besideGap * textScale
        for (size, lines) in labelSizes.flatMap({ size in variants.map { (size, $0) } }) {
            let height = PlanScene.lineHeight * size * Double(lines.count)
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

    // MARK: Failure tags (decision 410)

    /// How far a tag's box reaches past its text: 6 scene units across, 3 up and down.
    static let tagPadding = PlanScene.Point(x: 6, y: 3)
    /// How far a failing item's outline is grown outward: half its 2.5-unit stroke.
    static let outlineGrowth = 1.25
    /// The most soft rules tagged on one plan.
    static let softTagLimit = 3

    /// Queues one tag per failing soft rule, not deferred, beside the rule's first failing finding that yields a tag,
    /// for at most three rules in catalog order.
    mutating func addSoftTags(_ report: RuleReport) {
        var count = 0
        for summary in report.summaries where summary.severity != .hard {
            guard count < SceneBuilder.softTagLimit else { return }
            let failing = report.findings.filter { $0.ruleID == summary.ruleID && $0.status == .fail }
            var found: (text: String, subject: String, box: OrientedBox)?
            for finding in failing where found == nil { found = tag(for: finding) }
            guard let tag = found else { continue }
            tags.append(BlueprintTag(text: tag.text, subject: tag.subject, box: tag.box, hard: false))
            count += 1
        }
    }

    /// Places a tag: its text bold over a box, joined by a leader from the box's nearest edge to its subject's box,
    /// every element carrying the subject. The leader goes with the leaders, and the box just before its text, so
    /// no later halo paints over it.
    mutating func placeTag(_ tag: BlueprintTag) {
        let style: PlanScene.StyleClass = tag.hard ? .violationTag : .softViolationTag
        let center = px(tag.box.center)
        var fallback: LabelPlacer.Candidate?
        var chosen: LabelPlacer.Candidate?
        for size in labelSizes {
            let (candidates, unfiltered) = leaderCandidates(
                [tag.text], subject: tag.subject, box: tag.box, size: size, from: center, avoiding: nil,
                padding: PlanScene.Point(
                    x: SceneBuilder.tagPadding.x * textScale, y: SceneBuilder.tagPadding.y * textScale))
            fallback = fallback ?? candidates.min { $0.cost < $1.cost } ?? unfiltered.first
            if let free = placer.choose(candidates, owner: tag.subject) {
                chosen = free
                break
            }
        }
        // A soft tag with no clean spot is left out rather than drawn over other labels: the inspector carries the
        // finding, and the plan keeps its dashed outline. A hard tag is always drawn.
        if chosen == nil && !tag.hard { return }
        if chosen == nil { unplacedLabels.append(tag.subject) }
        guard let label = chosen ?? fallback else { return }
        let box = label.box
        placer.claim(box)
        let end = SceneBuilder.nearestPoint(on: box, to: center)
        // The leader starts where the line from the subject's center leaves the subject's box.
        let own = ConvexShape(vertices: tag.box.corners.map(px))
        var start = center
        if own.contains(center) {
            var inside = center
            var outside = end
            for _ in 0..<20 {
                let middle = (inside + outside) * 0.5
                if own.contains(middle) { inside = middle } else { outside = middle }
            }
            start = outside
        }
        placer.leaders.append(Segment(a: center, b: end))
        if start.distance(to: end) > 0.5 {
            layers.leaders.append(
                PlanScene.Element(.polyline([point(start), point(end)]), style: style, subject: tag.subject))
        }
        layers.text.append(
            PlanScene.Element(
                .polygon(box.corners), style: style, subject: tag.subject,
                halo: PlanScene.HaloSurface.none))
        layers.text.append(
            PlanScene.Element(
                .text(
                    lines: label.lines, position: label.position, anchor: .middle, fontSize: label.fontSize, bold: true),
                style: style, subject: tag.subject, halo: PlanScene.HaloSurface.none))
    }
}

/// A failure tag the blueprint look draws: its text, the subject it goes beside, and whether it is a hard failure's.
struct BlueprintTag {
    var text: String
    var subject: String
    var box: OrientedBox
    var hard: Bool
}
