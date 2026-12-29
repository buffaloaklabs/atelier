import Foundation

/// A room's cabinets on the plan (decision 1366): which are drawn hung, and one label for each run.
extension SceneBuilder {
    /// The one label a run of cabinets gets.
    struct CabinetRunLabel {
        var run: CabinetRun
        /// The members the label counts and names: those standing on the floor, else those hung, in run order.
        var counted: [FixedFeature]
    }

    /// The runs of two or more cabinets. One with a single member on the floor is here too, so the wall cabinets over
    /// it get no label. The room's own first, then each of `closets`', found apart: no run goes through a wall.
    static func cabinetRunLabels(in room: Room, closets: [Closet]) -> [CabinetRunLabel] {
        cabinetRunLabels(among: room.fixedFeatures, walls: room.walls)
            + closets.flatMap { closet in
                cabinetRunLabels(
                    among: closet.fixedFeatures ?? [], walls: closet.asRoom(in: room)?.walls ?? [])
            }
    }

    private static func cabinetRunLabels(among all: [FixedFeature], walls: [Wall]) -> [CabinetRunLabel] {
        guard all.contains(where: \.kind.isCabinetry) else { return [] }
        let features = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return CabinetRuns.find(among: all, walls: walls).filter { $0.memberIDs.count > 1 }.map { run in
            let members = run.memberIDs.compactMap { features[$0] }
            let standing = members.filter { !$0.hangs }
            return CabinetRunLabel(run: run, counted: standing.isEmpty ? members : standing)
        }
    }

    /// The front edges of the features drawn overhead, in scene units. Over a base cabinet one runs along the middle
    /// of the cabinet, where a line of its label would sit on it and read as struck through.
    var overheadFronts: [Segment] {
        features.filter(\.hangs).map {
            let front = $0.footprint.frontEdge
            return Segment(a: px(front.a), b: px(front.b))
        }
    }

    /// Whether one of `segments` runs through a line of the candidate's text; between two lines it does not.
    static func strikes(_ candidate: LabelPlacer.Candidate, _ segments: [Segment]) -> Bool {
        let box = candidate.textBox
        if candidate.vertical { return segments.contains { LabelPlacer.crosses($0, box) } }
        let height = PlanScene.lineHeight * candidate.fontSize
        return candidate.lines.indices.contains { index in
            let middle = box.minY + (Double(index) + 0.5) * height
            let line = PlanScene.Rect(
                minX: box.minX, minY: middle - candidate.fontSize * 0.45, maxX: box.maxX,
                maxY: middle + candidate.fontSize * 0.45)
            return segments.contains { LabelPlacer.crosses($0, line) }
        }
    }

    /// Labels a run where its longest straight stretch is, or, with a single cabinet to count, that cabinet as any
    /// feature is.
    mutating func addLabel(for label: CabinetRunLabel) {
        guard label.counted.count > 1 else {
            if let cabinet = label.counted.first { addFeatureLabel(cabinet, subject: label.run.id) }
            return
        }
        let word = SceneBuilder.pluralWords(for: SceneBuilder.mostCommonKind(of: label.counted))
        let length = Length.feetAndInches(label.run.length)
        let name = "\(word) ×\(label.counted.count)"
        // The length first: wherever it does not fit, the name alone may.
        let variants =
            isBlueprint
            ? [["\(word.lowercased()) · \(length)"], [word.lowercased(), length], [word.lowercased()]]
            : [[name, length], ["\(name) · \(length)"], [name]]
        let stretch = SceneBuilder.longestStretch(of: label.counted)
        let box = SceneBuilder.enclosing(stretch)
        if placeInside(variants, subject: label.run.id, box: box, hasFrontMarker: false, clearOf: overheadFronts) {
            return
        }
        // The leader starts on a cabinet: the middle of an even run is a joint, which would hide it.
        let start = stretch.min { $0.center.distance(to: box.center) < $1.center.distance(to: box.center) - 1e-6 }
        placeLeader(
            variants[0], shorter: Array(variants.dropFirst()), subject: label.run.id, box: box,
            start: start.map { px($0.center) })
    }

    /// The kind most of the features have; on a tie, the first feature's when it is one of those, else the first of
    /// them in order.
    static func mostCommonKind(of features: [FixedFeature]) -> FixedFeature.Kind {
        let counts = Dictionary(grouping: features, by: \.kind).mapValues(\.count)
        let most = counts.values.max() ?? 0
        return features.first { counts[$0.kind] == most }?.kind ?? .baseCabinet
    }

    static func pluralWords(for kind: FixedFeature.Kind) -> String {
        kind == .shelving ? words(for: kind) : words(for: kind) + "S"
    }

    /// The widest straight stretch of a run, the first of two as wide: cabinets that follow one another in run order
    /// facing the same way, touching, with their backs in line. A box around a run that turns a corner would hold the
    /// floor inside the corner, and its center could lie there.
    static func longestStretch(of features: [FixedFeature]) -> [OrientedBox] {
        var stretches: [[OrientedBox]] = []
        for box in features.map(\.footprint) {
            // Any stretch, not the last alone: two rows back to back alternate in run order.
            if let index = stretches.firstIndex(where: { continues($0[$0.count - 1], with: box) }) {
                stretches[index].append(box)
            } else {
                stretches.append([box])
            }
        }
        return stretches.dropFirst().reduce(stretches[0]) {
            enclosing($1).width > enclosing($0).width + 1e-6 ? $1 : $0
        }
    }

    private static func continues(_ box: OrientedBox, with next: OrientedBox) -> Bool {
        let mostSine = sin(CabinetRuns.wallAngleTolerance * .pi / 180)
        return box.forward.dot(next.forward) > 0 && abs(box.right.cross(next.right)) <= mostSine
            && abs((next.backEdge.midpoint - box.backEdge.midpoint).dot(box.forward)) <= CabinetRuns.wallTolerance
            && box.shape.distance(to: next.shape) <= CabinetRuns.joinTolerance + 1e-9
    }

    /// The box around `boxes`, turned as the first is.
    static func enclosing(_ boxes: [OrientedBox]) -> OrientedBox {
        let first = boxes[0]
        guard boxes.count > 1 else { return first }
        let corners = boxes.flatMap(\.corners).map { $0 - first.center }
        let across = corners.map { $0.dot(first.right) }
        let along = corners.map { $0.dot(first.forward) }
        let (left, right) = (across.min()!, across.max()!)
        let (back, front) = (along.min()!, along.max()!)
        return OrientedBox(
            center: first.center + first.right * ((left + right) / 2) + first.forward * ((back + front) / 2),
            width: right - left, depth: front - back, yawDegrees: first.yawDegrees)
    }
}
