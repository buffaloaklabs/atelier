import AtelierCore
import Foundation

/// What a covering is drawn as: its own cloth or slats, and the parts that are never see-through or are another color.
struct CoveringShape: Equatable, Sendable {
    /// The cloth, or a wood blind's slats and rails.
    var body = MeshData()
    /// What stays solid when the cloth is see-through, in the covering's color: a sheer blind's vanes and rails, and a
    /// sheer shade's rails, cassette and hem bar. Empty when the cloth is solid too, and `body` has it all.
    var solids = MeshData()
    /// The rod a drapery hangs from.
    var rod = MeshData()
}

/// How a window covering is drawn (decisions 884 and 2129), in room coordinates, from drawing values that are working
/// figures, changeable, and not a maker's. No rule reads them.
///
/// - A shade or blind mounted inside (or with no mount said, or on a door's glass) fills the opening's frame, a
///   centimeter in from each side and the top; one mounted outside takes the opening plus `outsideSideAllowance` each
///   side and `outsideTopAllowance` above, the house project's rule of thumb, kept to the wall's ends and its height.
/// - A honeycomb, roller or Roman shade is lowered by `shadeLowered` of the way from its top to the sill: cells one over
///   another, a flat cloth from a cassette to a hem bar, or a cloth whose folds gather at the bottom.
/// - A wood blind is all the way down with its slats tilted open, between a valance and a bottom rail. A sheer blind is
///   all the way down too: two see-through cloths with solid vanes between them.
/// - A drapery is two pleated panels on the wall beside the opening, each `draperyStackRatio` of the opening's width (at
///   least `draperyMinimumStack`), from the outside mount's top down to its length: the floor (also when unsaid), the
///   sill, or `apronDrop` below the sill. A rod runs through both.
/// - `none` draws nothing.
///
/// A drapery over a covering (decision 902) is drawn the same way, `layeredDraperyOffset` from the wall, which is past
/// every part of the covering under it, so the two never share a surface.
///
/// An inside mount sits in the wall's thickness, behind the wall line; an outside mount, a door's and a drapery's sit
/// in front of it, in the room.
enum CoveringGeometry {
    /// 3″ each side of an outside mount (the house project's rule of thumb).
    static let outsideSideAllowance = CoveringExtent.outsideSideAllowance
    /// 4″ above an outside mount.
    static let outsideTopAllowance = CoveringExtent.outsideTopAllowance
    /// How far a honeycomb, roller or Roman shade is lowered, from its top toward the sill.
    static let shadeLowered = 0.5
    /// A drapery panel's width per side, as a share of the opening's width: a made-up stack ratio.
    static let draperyStackRatio = CoveringExtent.draperyStackRatio
    /// The narrowest drapery panel.
    static let draperyMinimumStack = CoveringExtent.draperyMinimumStack
    /// How far an apron-length drapery falls below the sill: 4″.
    static let apronDrop = CoveringExtent.apronDrop
    /// How deep a drapery's pleats are drawn.
    static let draperyDepth = 0.05
    /// How wide one pleat is, about.
    static let pleatWidth = 0.09
    static let rodRadius = 0.011
    /// How far the rod runs past the panels.
    static let rodOverhang = 0.04
    /// How far an inside mount stands in from the frame.
    static let insideInset = 0.01
    /// How far a drapery stops above the floor.
    static let floorClearance = 0.01
    /// How far from the wall's face a drapery over another covering starts: past the deepest one (0.01 + 0.055).
    static let layeredDraperyOffset = 0.07

    /// A 2″ slat, as most wood blinds have, and how far apart and how tilted they are drawn.
    static let slatDepth = 0.0508
    static let slatSpacing = 0.044
    static let slatThickness = 0.003
    static let slatTilt = 25.0
    static let valanceHeight = 0.065
    /// A honeycomb's cell, 3/4″.
    static let cellHeight = 0.019
    static let clothThickness = 0.002

    /// How deep a shade or blind of `type` is.
    static func depth(of type: CoveringType) -> Double {
        switch type {
        case .honeycomb: 0.02
        case .roller, .roman: 0.05
        case .woodBlind, .sheerBlind: 0.055
        case .drapery: draperyDepth
        case .none: 0
        }
    }

    /// `covering` in `room`, `nil` for `none` or an opening the room lacks.
    static func shape(for covering: OpeningCovering, in room: Room) -> CoveringShape? {
        shape(of: covering.covering, openingID: covering.openingID, in: room, draperyNear: 0.01)
    }

    /// The drapery over `covering`, `nil` when it has none.
    static func overShape(for covering: OpeningCovering, in room: Room) -> CoveringShape? {
        guard let over = covering.over, over.type == .drapery, covering.covering.type != .none else { return nil }
        return shape(of: over, openingID: covering.openingID, in: room, draperyNear: layeredDraperyOffset)
    }

    private static func shape(
        of covering: WindowCovering, openingID: String, in room: Room, draperyNear near: Double
    ) -> CoveringShape? {
        guard covering.type != .none, let opening = room.opening(openingID),
            let wall = room.wall(opening.wallID)
        else { return nil }
        let wallTop = min(wall.height, room.ceilingHeight)
        let left = opening.offset
        let right = opening.offset + opening.width
        let sill = opening.sillHeight
        let frameTop = min(opening.sillHeight + opening.height, wallTop)
        let outsideTop = min(frameTop + outsideTopAllowance, wallTop)
        /// A box on the wall, kept to the wall's ends; `nil` when nothing is left of it.
        func box(from start: Double, to end: Double, near: Double, bottom: Double, top: Double) -> CoveringBox? {
            let start = max(0, start)
            let end = min(wall.length, end)
            guard end - start > 1e-6, top - bottom > 1e-6 else { return nil }
            return CoveringBox(
                origin: wall.start + wall.segment.direction * start + wall.inwardNormal * near,
                along: wall.segment.direction, inward: wall.inwardNormal, width: end - start,
                depth: depth(of: covering.type), bottom: bottom, top: top)
        }

        var shape = CoveringShape()
        if covering.type == .drapery {
            let stack = max(draperyMinimumStack, opening.width * draperyStackRatio)
            let bottom: Double =
                switch covering.length {
                case .sill: sill
                case .apron: max(floorClearance, sill - apronDrop)
                case .floor, nil: floorClearance
                }
            for (start, end) in [(left - stack, left), (right, right + stack)] {
                guard let panel = box(from: start, to: end, near: near, bottom: bottom, top: outsideTop) else {
                    continue
                }
                panel.addPleats(to: &shape.body)
            }
            // The rod's height keeps it inside the panels, which hang from it by their tops.
            let height = outsideTop - 0.03
            if !shape.body.isEmpty,
                let rod = box(
                    from: left - stack - rodOverhang, to: right + stack + rodOverhang, near: near,
                    bottom: height - rodRadius, top: height + rodRadius)
            {
                rod.addRod(to: &shape.rod)
            }
            return shape
        }

        let isOutside = covering.mount == .outside
        let top = isOutside ? outsideTop : frameTop - insideInset
        let isFullyDown = covering.type == .woodBlind || covering.type == .sheerBlind
        let side = isOutside ? -outsideSideAllowance : insideInset
        let front = covering.mount == .outside || covering.mount == .onDoor
        guard
            let space = box(
                from: left + side, to: right - side, near: front ? 0.01 : -0.03 - depth(of: covering.type),
                bottom: isFullyDown ? max(sill, floorClearance) : top - shadeLowered * (top - sill), top: top)
        else { return nil }
        switch covering.type {
        case .honeycomb: space.addHoneycomb(to: &shape.body, rails: &shape.solids)
        case .roller: space.addRoller(to: &shape.body, hardware: &shape.solids)
        case .roman: space.addRoman(to: &shape.body)
        case .woodBlind: space.addSlats(to: &shape.body)
        case .sheerBlind: space.addSheer(cloth: &shape.body, solids: &shape.solids)
        case .drapery, .none: break
        }
        if Palette.Look(covering).opacity == 1 {
            shape.body.append(shape.solids)
            shape.solids = MeshData()
        }
        return shape
    }
}

/// The space one covering, or one drapery panel, is drawn in: `width` along the wall from `origin`, `depth` into the
/// room and from `bottom` to `top`. Everything drawn is kept inside it.
struct CoveringBox: Equatable, Sendable {
    var origin: Vec2
    var along: Vec2
    var inward: Vec2
    var width: Double
    var depth: Double
    var bottom: Double
    var top: Double

    private var height: Double { top - bottom }

    /// The room's point `across` the box, `out` from its back and at height `y`, kept inside the box.
    private func point(_ across: Double, _ out: Double, _ y: Double) -> Vec3 {
        let across = min(max(across, 0), width)
        let out = min(max(out, 0), depth)
        return Vec3(origin + along * across + inward * out, y: min(max(y, bottom), top))
    }

    private func direction(_ across: Double, _ out: Double, _ up: Double) -> Vec3 {
        let plan = along * across + inward * out
        let length = (across * across + out * out + up * up).squareRoot()
        return Vec3(x: plan.x / length, y: up / length, z: plan.z / length)
    }

    private func addBox(
        _ mesh: inout MeshData, across: ClosedRange<Double>, out: ClosedRange<Double>, y: ClosedRange<Double>
    ) {
        func plan(_ across: Double, _ out: Double) -> Vec2 {
            let point = point(across, out, bottom)
            return Vec2(x: point.x, z: point.z)
        }
        mesh.addPrism(
            Prism(
                base: [
                    plan(across.lowerBound, out.lowerBound), plan(across.upperBound, out.lowerBound),
                    plan(across.upperBound, out.upperBound), plan(across.lowerBound, out.upperBound),
                ], bottom: max(y.lowerBound, bottom), top: min(y.upperBound, top)))
    }

    /// Adds a cloth `thickness` thick whose cross-section follows `line`, given from top to bottom as distances out from
    /// the back and heights, across the whole width. Its shading is smooth along the line unless `isCreased`.
    private func addCloth(
        _ mesh: inout MeshData, line: [(out: Double, y: Double)], thickness: Double, isCreased: Bool = false
    ) {
        let points = line.map { Vec2(x: $0.out, z: $0.y) }
        addSheet(&mesh, line: points, thickness: thickness, isCreased: isCreased, ends: (0, width)) {
            point($2, $0, $1)
        } direction: {
            direction(0, $0, $1)
        } endDirection: {
            direction($0, 0, 0)
        }
    }

    /// Adds a sheet that follows `line` in a plane and is swept between `ends` across it. `place` gives the room's point
    /// for the plane's two coordinates and the sweep's, `direction` the room's direction for one in the plane.
    private func addSheet(
        _ mesh: inout MeshData, line: [Vec2], thickness: Double, isCreased: Bool, ends: (Double, Double),
        place: (Double, Double, Double) -> Vec3, direction: (Double, Double) -> Vec3,
        endDirection: (Double) -> Vec3
    ) {
        guard line.count >= 2 else { return }
        let segments = zip(line, line.dropFirst()).map { a, b -> Vec2 in
            let edge = (b - a).normalized
            return Vec2(x: -edge.z, z: edge.x)
        }
        let normals = line.indices.map { index -> Vec2 in
            let before = segments[max(index - 1, 0)]
            let after = segments[min(index, segments.count - 1)]
            let sum = before + after
            return sum.length > 1e-6 ? sum.normalized : after
        }
        let half = thickness / 2
        for side in [1.0, -1.0] {
            for index in segments.indices {
                let (a, b) = (
                    line[index] + normals[index] * (half * side), line[index + 1] + normals[index + 1] * (half * side)
                )
                let ends = [
                    place(a.x, a.z, ends.0), place(b.x, b.z, ends.0), place(b.x, b.z, ends.1), place(a.x, a.z, ends.1),
                ]
                let flat = segments[index] * side
                // A sharp fold is a crease: a normal shared across it would point nearly along the cloth.
                func shading(_ normal: Vec2) -> Vec2 {
                    isCreased || normal.dot(segments[index]) < 0.5 ? flat : normal * side
                }
                let (na, nb) = (shading(normals[index]), shading(normals[index + 1]))
                mesh.addFace(
                    ends, facing: direction(flat.x, flat.z),
                    normals: [
                        direction(na.x, na.z), direction(nb.x, nb.z), direction(nb.x, nb.z), direction(na.x, na.z),
                    ])
            }
        }
        // The cut edges: the line's two ends, then the sheet's two sides.
        for (index, sign) in [(0, -1.0), (line.count - 1, 1.0)] {
            let segment = segments[min(index, segments.count - 1)]
            let edge = Vec2(x: segment.z, z: -segment.x) * sign
            let (a, b) = (line[index] + normals[index] * half, line[index] - normals[index] * half)
            mesh.addFace(
                [place(a.x, a.z, ends.0), place(b.x, b.z, ends.0), place(b.x, b.z, ends.1), place(a.x, a.z, ends.1)],
                normal: direction(edge.x, edge.z))
        }
        for (end, sign) in [(ends.0, -1.0), (ends.1, 1.0)] {
            for index in segments.indices {
                let (a, b) = (line[index], line[index + 1])
                let (na, nb) = (normals[index] * half, normals[index + 1] * half)
                mesh.addFace(
                    [a + na, b + nb, b - nb, a - na].map { place($0.x, $0.z, end) }, normal: endDirection(sign))
            }
        }
    }

    /// Cells one over another between two rails: two creased cloths that come close at each crease and part between them.
    func addHoneycomb(to mesh: inout MeshData, rails: inout MeshData) {
        let rail = min(0.025, height / 4)
        addBox(&rails, across: 0...width, out: 0...depth, y: (top - rail)...top)
        addBox(&rails, across: 0...width, out: 0...depth, y: bottom...(bottom + rail / 2))
        let (high, low) = (top - rail, bottom + rail / 2)
        let cells = max(1, Int(((high - low) / CoveringGeometry.cellHeight).rounded()))
        let step = (high - low) / Double(cells * 2)
        let middle = depth / 2
        let reach = middle - CoveringGeometry.clothThickness
        for side in [1.0, -1.0] {
            let line = (0...(cells * 2)).map { index in
                (out: middle + side * (index.isMultiple(of: 2) ? 0.003 : reach), y: high - Double(index) * step)
            }
            addCloth(&mesh, line: line, thickness: CoveringGeometry.clothThickness, isCreased: true)
        }
    }

    /// A cassette, a flat cloth and a hem bar.
    func addRoller(to mesh: inout MeshData, hardware: inout MeshData) {
        let cassette = min(0.07, height / 3)
        let hem = min(0.025, height / 6)
        addBox(&hardware, across: 0...width, out: 0...depth, y: (top - cassette)...top)
        let middle = depth / 2
        let inset = min(0.012, width / 10)
        addBox(
            &mesh, across: inset...(width - inset), out: (middle - 0.0015)...(middle + 0.0015),
            y: (bottom + hem)...(top - cassette))
        addBox(
            &hardware, across: inset...(width - inset), out: (middle - 0.006)...(middle + 0.006),
            y: bottom...(bottom + hem)
        )
    }

    /// A cloth that falls nearly flat in wide, shallow folds, and gathers in four deep ones at the bottom.
    func addRoman(to mesh: inout MeshData) {
        let gathered = min(0.22, height * 0.45)
        let flat = height - gathered
        let shallow = max(1, Int((flat / 0.2).rounded()))
        let back = CoveringGeometry.clothThickness
        var line: [(out: Double, y: Double)] = []
        func fold(from high: Double, to low: Double, reach: Double) {
            // Out slowly to the fold's edge near its bottom, then back under it.
            for step in 0..<12 {
                let along = Double(step) / 12
                let out = along < 0.85 ? pow(along / 0.85, 1.6) : cos((along - 0.85) / 0.15 * .pi / 2)
                line.append((back + reach * out, high - (high - low) * along))
            }
        }
        for index in 0..<shallow {
            let step = flat / Double(shallow)
            fold(from: top - Double(index) * step, to: top - Double(index + 1) * step, reach: min(0.007, step / 4))
        }
        // Four deep folds, fewer in a small window, and none deeper than it is high, or the cloth would cut itself.
        let folds = max(1, min(4, Int(gathered / 0.045)))
        for index in 0..<folds {
            let step = gathered / Double(folds)
            let high = bottom + gathered - Double(index) * step
            fold(from: high, to: high - step, reach: min(depth - 2 * back, step))
        }
        line.append((back, bottom))
        addCloth(&mesh, line: line, thickness: CoveringGeometry.clothThickness)
    }

    /// A valance, slats tilted open on two or more pairs of cords, and a bottom rail.
    func addSlats(to mesh: inout MeshData) {
        let valance = min(CoveringGeometry.valanceHeight, height / 4)
        let rail = min(0.018, height / 8)
        // The slats hang below the valance, a little nearer the wall than the middle.
        let middle = depth / 2 - 0.002
        addBox(&mesh, across: 0...width, out: (depth - 0.012)...depth, y: (top - valance)...top)
        addBox(&mesh, across: 0...width, out: 0...(depth - 0.012), y: (top - valance * 0.7)...top)
        addBox(&mesh, across: 0...width, out: (middle - 0.0254)...(middle + 0.0254), y: bottom...(bottom + rail))
        let (high, low) = (top - valance, bottom + rail)
        let count = max(1, Int(((high - low) / CoveringGeometry.slatSpacing).rounded(.down)))
        let step = (high - low) / Double(count)
        let tilt = CoveringGeometry.slatTilt * .pi / 180
        let half = CoveringGeometry.slatDepth / 2
        for index in 0..<count {
            let y = high - (Double(index) + 0.5) * step
            // The room's edge is the lower one.
            addCloth(
                &mesh,
                line: [
                    (middle - half * cos(tilt), y + half * sin(tilt)),
                    (middle + half * cos(tilt), y - half * sin(tilt)),
                ],
                thickness: CoveringGeometry.slatThickness, isCreased: true)
        }
        let inset = min(0.15, width / 4)
        let spans = max(1, Int(((width - 2 * inset) / 0.6).rounded(.up)))
        for index in 0...spans {
            let across = inset + (width - 2 * inset) * Double(index) / Double(spans)
            for out in [middle - half * cos(tilt), middle + half * cos(tilt)] {
                addBox(
                    &mesh, across: (across - 0.0015)...(across + 0.0015), out: (out - 0.001)...(out + 0.001),
                    y: low...high)
            }
        }
    }

    /// Two see-through cloths with solid vanes between them, under a cassette and over a bottom rail.
    func addSheer(cloth: inout MeshData, solids: inout MeshData) {
        let cassette = min(0.07, height / 3)
        let rail = min(0.02, height / 8)
        addBox(&solids, across: 0...width, out: 0...depth, y: (top - cassette)...top)
        addBox(&solids, across: 0...width, out: 0...depth, y: bottom...(bottom + rail))
        let (high, low) = (top - cassette, bottom + rail)
        for out in [0.001, depth - 0.001] {
            addBox(&cloth, across: 0...width, out: (out - 0.0005)...(out + 0.0005), y: low...high)
        }
        let count = max(1, Int(((high - low) / 0.065).rounded(.down)))
        let step = (high - low) / Double(count)
        for index in 0..<count {
            let y = high - (Double(index) + 0.5) * step
            addCloth(
                &solids, line: [(0.003, y + 0.01), (depth - 0.003, y - 0.01)],
                thickness: CoveringGeometry.clothThickness, isCreased: true)
        }
    }

    /// Cloth in even pleats, its front and back edges on the box's.
    func addPleats(to mesh: inout MeshData) {
        let pleats = max(2, Int((width / CoveringGeometry.pleatWidth).rounded()))
        let samples = pleats * 12
        let half = CoveringGeometry.clothThickness / 2
        let reach = (depth - 2 * half) / 2
        let line = (0...samples).map { index -> Vec2 in
            let part = Double(index) / Double(samples)
            return Vec2(x: part * width, z: half + reach * (1 - cos(part * Double(pleats) * 2 * .pi)))
        }
        addSheet(
            &mesh, line: line, thickness: CoveringGeometry.clothThickness, isCreased: false, ends: (bottom, top)
        ) {
            point($0, $1, $2)
        } direction: {
            direction($0, $1, 0)
        } endDirection: {
            Vec3(x: 0, y: $0, z: 0)
        }
    }

    /// A round rod along the middle of the box's depth, as thick as the box is high.
    func addRod(to mesh: inout MeshData) {
        let sides = 12
        let radius = height / 2
        let corners = (0..<sides).map { index -> (out: Double, up: Double) in
            let angle = Double(index) / Double(sides) * 2 * .pi
            return (cos(angle), sin(angle))
        }
        func at(_ corner: (out: Double, up: Double), _ across: Double) -> Vec3 {
            point(across, depth / 2 + corner.out * radius, bottom + radius + corner.up * radius)
        }
        for index in corners.indices {
            let (a, b) = (corners[index], corners[(index + 1) % sides])
            let (na, nb) = (direction(0, a.out, a.up), direction(0, b.out, b.up))
            mesh.addFace(
                [at(a, 0), at(b, 0), at(b, width), at(a, width)], facing: direction(0, a.out + b.out, a.up + b.up),
                normals: [na, nb, nb, na])
        }
        mesh.addFace(corners.map { at($0, 0) }, normal: direction(-1, 0, 0))
        mesh.addFace(corners.map { at($0, width) }, normal: direction(1, 0, 0))
    }
}
