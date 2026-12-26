import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// A class, so each test's temporary directory is removed when the test's instance goes away.
@Suite(.usesUSD)
final class USDExporterTests {
    /// Where this test writes; removed in `deinit`.
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Exports `room` and `layout` into this test's directory, under a new name, and reads the file back.
    private func exported(
        _ room: Room, _ layout: Layout?, options: USDExportOptions = .standard
    ) throws -> (url: URL, geometry: StageGeometry) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return (url, try StageGeometry(url: url))
    }

    /// The flattened text of a USD file, without the line the framework stamps with the file's own path.
    private func flattenedText(of url: URL) throws -> String {
        let stage = try USDStage.open(url)
        let flat = url.deletingPathExtension().appendingPathExtension("flat.usda")
        try stage.exportFlattened(to: flat)
        return try String(contentsOf: flat, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.contains("Generated from Composed Stage of root layer") }
            .joined(separator: "\n")
    }

    @Test func exportedStageHasMetersAndYUp() throws {
        let room = try catalog.room("living-rect")
        let (_, geometry) = try exported(room, try catalog.layout(room: "living-rect", variant: "good"))
        #expect(geometry.stage.upAxis == USDToken("Y"))
        #expect(geometry.stage.hasAuthoredMetersPerUnit)
        #expect(geometry.stage.metersPerUnit == 1)
        #expect(geometry.stage.defaultPrim?.path == USDLayer.Path("/Room"))
    }

    @Test(arguments: catalog.rooms())
    func boundsMatchTheRoom(roomName: String) throws {
        let room = try catalog.room(roomName)
        // The outline and every closet together, grown by the walls' thickness (decision 1437).
        let box = BoundingBox(enclosing: room.outline + (room.closets ?? []).flatMap(\.outline))
        let thickness = USDExporter.wallThickness
        var expected = Bounds3()
        expected.add(Point3(x: box.min.x - thickness, y: 0, z: box.min.z - thickness))
        expected.add(Point3(x: box.max.x + thickness, y: room.ceilingHeight, z: box.max.z + thickness))
        for layout in [nil, try catalog.layout(room: roomName, variant: "good")] {
            let bounds = try exported(room, layout).geometry.bounds()
            #expect(bounds.matches(expected, within: 0.001), "\(roomName): \(bounds) is not \(expected)")
        }
        // The ceiling adds nothing outside the walls.
        let withCeiling = try exported(room, nil, options: USDExportOptions(includeCeiling: true)).geometry.bounds()
        #expect(withCeiling.matches(expected, within: 0.001))
    }

    @Test(arguments: catalog.rooms())
    func everyItemIsAPrimNamedByItsID(roomName: String) throws {
        let room = try catalog.room(roomName)
        let layout = try catalog.layout(room: roomName, variant: "good")
        let (_, geometry) = try exported(room, layout)
        let items = geometry.stage.prim(at: USDLayer.Path("/Room/Items"))
        #expect(items.children.count == layout.items.count)
        let names = USDNames.primNames(for: layout.items.map(\.id))
        for (item, name) in zip(layout.items, names) {
            let path = USDLayer.Path("/Room/Items/\(name)")
            let prim = geometry.stage.prim(at: path)
            #expect(prim.isValid, "\(item.id) has no prim")
            #expect(prim.displayName == item.id)
            var expected = Bounds3()
            let height = item.kind == .rug ? USDExporter.rugHeight : item.size.height
            for corner in item.footprint.corners {
                expected.add(Point3(x: corner.x, y: item.elevation, z: corner.z))
                expected.add(Point3(x: corner.x, y: item.elevation + height, z: corner.z))
            }
            let bounds = geometry.bounds(under: path)
            #expect(bounds.matches(expected, within: 0.001), "\(item.id): \(bounds) is not \(expected)")
            // The front strip is on the item's front: its middle is by the front edge, not the back edge.
            let front = geometry.bounds(under: path.appending(child: USDToken("Front")))
            if item.kind.hasFront {
                let middle = Vec2(x: (front.min.x + front.max.x) / 2, z: (front.min.z + front.max.z) / 2)
                let box = item.footprint
                #expect(
                    middle.distance(to: box.frontEdge.midpoint) + 0.01 < middle.distance(to: box.backEdge.midpoint),
                    "\(item.id): the front strip is not at its front")
                #expect(abs(front.max.y - (item.elevation + height)) < 0.001, "\(item.id): the strip is not at the top")
            } else {
                #expect(front.min.x == .infinity, "\(item.id) has a front strip")
            }
        }
    }

    @Test func primNamesAreValidAndUnique() {
        #expect(
            USDNames.primNames(for: ["sofa-1", "sofa_1", "2-chairs", "tv"]) == [
                "sofa_1", "sofa_1_2", "_2_chairs", "tv",
            ])
    }

    @Test(arguments: catalog.rooms())
    func wallsHaveGapsAtOpenings(roomName: String) throws {
        let room = try catalog.room(roomName)
        let (_, geometry) = try exported(room, nil)
        #expect(gapProblems(in: geometry, for: room) == [])
    }

    /// A passage set above the floor, a pass-through, keeps its wall from the floor to its sill, and is open from its
    /// sill to its head; a passage on the floor beside it is open from the floor (decision 630). The room is made up.
    @Test func aRaisedPassageKeepsTheWallBelowItsSill() throws {
        var room = try catalog.room("living-rect")
        let wall = try #require(room.walls.first { wall in !room.openings.contains { $0.wallID == wall.id } })
        room.openings += [
            Opening(
                id: "passage-1", kind: .passage, wallID: wall.id, offset: 0.4, width: 1.48, sillHeight: 0.871,
                height: 1.281),
            Opening(
                id: "passage-2", kind: .passage, wallID: wall.id, offset: 2.2, width: 0.9, sillHeight: 0, height: 2.03),
        ]
        room = try room.validated()
        let (_, geometry) = try exported(room, nil)
        #expect(gapProblems(in: geometry, for: room) == [])
        let triangles = geometry.triangles(under: USDLayer.Path("/Room/Walls"))
        func hits(at height: Double, along: Double) -> Bool {
            let point = wall.segment.point(at: along)
            let inside = point + wall.inwardNormal * 0.3
            let outside = point - wall.inwardNormal * (USDExporter.wallThickness + 0.3)
            return geometry.segmentHits(
                from: Point3(x: inside.x, y: height, z: inside.z), to: Point3(x: outside.x, y: height, z: outside.z),
                triangles: triangles)
        }
        for along in [0.45, 1.14, 1.83] {
            for height in [0.05, 0.4, 0.86] {
                #expect(hits(at: height, along: along), "no wall under passage-1 at \(height) m, \(along) m along")
            }
            #expect(!hits(at: 1.5, along: along), "passage-1 is closed at 1.5 m, \(along) m along")
        }
        for height in [0.05, 1.0] {
            #expect(!hits(at: height, along: 2.65), "passage-2 is closed at \(height) m")
        }
    }

    /// The gap checks fail for a gap cut 1.1 cm too wide or too narrow at either end, too high or too low at its head,
    /// or too low or too high at a window's sill: the room is exported with every opening moved so, and checked
    /// against the room as it is.
    @Test(arguments: ["living-rect", "bedroom-bay", "living-dining-open"])
    func gapChecksCatchAGapOffByMoreThanOneCentimeter(roomName: String) throws {
        let room = try catalog.room(roomName)
        let error = 0.011
        let faults: [(String, (inout Opening) -> Void)] = [
            (
                "wider at its start",
                {
                    $0.offset -= error
                    $0.width += error
                }
            ),
            ("wider at its end", { $0.width += error }),
            (
                "narrower at its start",
                {
                    $0.offset += error
                    $0.width -= error
                }
            ),
            ("narrower at its end", { $0.width -= error }),
            ("head too high", { $0.height += error }),
            ("head too low", { $0.height -= error }),
            (
                "sill too low",
                {
                    if $0.kind == .window {
                        $0.sillHeight -= error
                        $0.height += error
                    }
                }
            ),
            (
                "sill too high",
                {
                    if $0.kind == .window {
                        $0.sillHeight += error
                        $0.height -= error
                    }
                }
            ),
        ]
        for (fault, apply) in faults {
            var wrong = room
            for index in wrong.openings.indices { apply(&wrong.openings[index]) }
            let problems = gapProblems(in: try exported(wrong, nil).geometry, for: room)
            let affected = room.openings.filter { !fault.hasPrefix("sill") || $0.kind == .window }
            for opening in affected {
                // A gap at the very start or end of its wall cannot be seen wider there; the wall ends.
                let wall = try #require(room.wall(opening.wallID))
                if fault == "wider at its start", opening.offset < 0.02 { continue }
                if fault == "wider at its end", opening.offset + opening.width > wall.length - 0.02 { continue }
                #expect(
                    problems.contains { $0.hasPrefix("\(opening.id):") },
                    "\(roomName) \(opening.id) \(fault): not caught")
            }
        }
    }

    /// What is wrong with the walls' gaps, one line per failed ray, each starting with the opening's ID.
    ///
    /// Each gap must be open from 0.9 cm inside each end, and from 0.9 cm above its sill (the floor for a sill of 0) to
    /// 0.9 cm below its head; and the wall must be solid 0.9 cm past each end, where the wall goes on and no other
    /// opening is, above the head and below a sill of any kind of opening (decision 630). So a gap cut 1 cm off anywhere fails.
    private func gapProblems(in geometry: StageGeometry, for room: Room) -> [String] {
        let triangles = geometry.triangles(under: USDLayer.Path("/Room/Walls"))
        guard !triangles.isEmpty else { return ["no walls"] }
        let margin = 0.009
        var problems: [String] = []
        for opening in room.openings {
            guard let wall = room.wall(opening.wallID) else { continue }
            let head = opening.sillHeight + opening.height
            let bottom = opening.sillHeight
            // From 0.3 m inside the room to 0.3 m past the wall's outer face, at `along` meters from the wall's start.
            func hits(at height: Double, along: Double) -> Bool {
                let point = wall.segment.point(at: along)
                let inside = point + wall.inwardNormal * 0.3
                let outside = point - wall.inwardNormal * (USDExporter.wallThickness + 0.3)
                return geometry.segmentHits(
                    from: Point3(x: inside.x, y: height, z: inside.z),
                    to: Point3(x: outside.x, y: height, z: outside.z),
                    triangles: triangles)
            }
            let start = opening.offset
            let end = opening.offset + opening.width
            var heights = Array(stride(from: bottom + margin, to: head - margin, by: 0.1))
            heights.append(head - margin)
            for height in heights {
                for along in [start + margin, (start + end) / 2, end - margin] where hits(at: height, along: along) {
                    problems.append("\(opening.id): blocked at \(height) m high, \(along) m along \(wall.id)")
                }
            }
            let middle = (bottom + head) / 2
            let others = room.openings.filter { $0.wallID == wall.id && $0.id != opening.id }
            for along in [start - margin, end + margin] where along > 0 && along < wall.length {
                let inOther = others.contains { along > $0.offset - margin && along < $0.offset + $0.width + margin }
                if !inOther, !hits(at: middle, along: along) {
                    problems.append("\(opening.id): open at \(along) m along \(wall.id), past its end")
                }
            }
            if head + margin < wall.height, !hits(at: head + margin, along: (start + end) / 2) {
                problems.append("\(opening.id): open above its head")
            }
            if opening.sillHeight > margin,
                !hits(at: opening.sillHeight - margin, along: (start + end) / 2)
            {
                problems.append("\(opening.id): open below its sill")
            }
        }
        // Every wall is solid at a point clear of its openings.
        for wall in room.walls {
            let spans = room.openings.filter { $0.wallID == wall.id }.map { ($0.offset, $0.offset + $0.width) }
            let clear = stride(from: 0.05, through: wall.length - 0.05, by: 0.05).first { along in
                spans.allSatisfy { along < $0.0 - 0.05 || along > $0.1 + 0.05 }
            }
            guard let clear else { continue }
            let point = wall.segment.point(at: clear)
            let inside = point + wall.inwardNormal * 0.3
            let outside = point - wall.inwardNormal * (USDExporter.wallThickness + 0.3)
            if !geometry.segmentHits(
                from: Point3(x: inside.x, y: 1, z: inside.z), to: Point3(x: outside.x, y: 1, z: outside.z),
                triangles: triangles)
            {
                problems.append("\(wall.id): open at \(clear) m")
            }
        }
        return problems
    }

    /// Every face faces out: its right-hand normal (USD's default orientation) agrees with the normal written for it
    /// and points away from the middle of the box it belongs to. The file is read back; a box is written as its top,
    /// its bottom and its sides in a row, and the floor and ceiling as triangles facing up and down.
    @Test(arguments: catalog.rooms())
    func facesPointOutward(roomName: String) throws {
        let room = try catalog.room(roomName)
        let layout = try catalog.layout(room: roomName, variant: "good")
        let (_, geometry) = try exported(room, layout, options: USDExportOptions(includeCeiling: true))
        var checked = 0
        for mesh in geometry.meshFaces() {
            // The room's floor and ceiling, each closet's, and the floor through each closet's doorway.
            let up = "\(mesh.path)".hasSuffix("/Floor") || "\(mesh.path)".contains("/Threshold_")
            if up || "\(mesh.path)".hasSuffix("/Ceiling") {
                for face in mesh.faces {
                    let normal = (face.points[1] - face.points[0]).cross(face.points[2] - face.points[0])
                    #expect(up ? normal.y > 0 : normal.y < 0, "\(mesh.path): a face points the wrong way")
                    checked += 1
                }
                continue
            }
            // Each box, or wall piece cut to another shape, starts with its top (decision 1510).
            let starts = mesh.faces.indices.filter { mesh.faces[$0].normal.y > 0.5 }
            #expect(starts.first == 0, "\(mesh.path)")
            for (start, end) in zip(starts, starts.dropFirst() + [mesh.faces.count]) {
                let box = mesh.faces[start..<end]
                #expect(box.count == mesh.faces[start].points.count + 2, "\(mesh.path)")
                let corners = box.flatMap(\.points)
                let center = corners.reduce(Point3(x: 0, y: 0, z: 0), +) * (1 / Double(corners.count))
                for face in box {
                    let rightHanded = (face.points[1] - face.points[0]).cross(face.points[2] - face.points[0])
                    let middle = face.points.reduce(Point3(x: 0, y: 0, z: 0), +) * (1 / Double(face.points.count))
                    #expect(rightHanded.dot(middle - center) > 0, "\(mesh.path): a face points into its box")
                    #expect(
                        rightHanded.dot(face.normal) > 0, "\(mesh.path): a face's normal disagrees with its winding")
                    checked += 1
                }
            }
        }
        #expect(checked > 0)
    }

    @Test(arguments: catalog.rooms())
    func cornersAreClosedAndWallsStayOutsideTheRoom(roomName: String) throws {
        let room = try catalog.room(roomName)
        let (_, geometry) = try exported(room, nil)
        let triangles = geometry.triangles(under: USDLayer.Path("/Room/Walls"))
        // No wall reaches into the room: every corner of every wall face is on or outside the outline.
        let outline = room.outlinePolygon
        for point in triangles.joined() {
            let plan = Vec2(x: point.x, z: point.z)
            #expect(
                !outline.contains(plan) || outline.distanceToBoundary(from: plan) < 1e-6,
                "\(roomName): a wall reaches into the room at \(plan)")
        }
        // A ray out from just past each convex corner, along the bisector of its two walls, meets a wall: without the
        // bands running on past the corner, it would leave through the open square between their ends.
        let count = room.outline.count
        for index in 0..<count {
            let previous = room.outline[(index + count - 1) % count]
            let corner = room.outline[index]
            let next = room.outline[(index + 1) % count]
            let incoming = (corner - previous).normalized
            let outgoing = (next - corner).normalized
            guard incoming.cross(outgoing) < -1e-9 else { continue }
            let outward = (incoming - outgoing).normalized
            let inside = corner + outward * 0.001
            let outside = corner + outward * (USDExporter.wallThickness * 2 + 0.2)
            #expect(
                geometry.segmentHits(
                    from: Point3(x: inside.x, y: 1, z: inside.z), to: Point3(x: outside.x, y: 1, z: outside.z),
                    triangles: triangles),
                "\(roomName): the corner at \(corner) is open")
        }
    }

    /// A stack of three stands in 3D as it does in the layout, on the phone too, which shows this file (decision 1830).
    @Test func aStackStandsAtItsElevations() throws {
        let room = try catalog.room("living-rect")
        let stood = EditApplier.apply(
            [.stand(itemID: "side-table-1", on: "coffee-table-1")],
            to: try catalog.layout(room: "living-rect", variant: "good"), in: try PreparedRoom(room))
        let layout = try #require(stood.layout)
        let (_, geometry) = try exported(room, layout)
        let names = USDNames.primNames(for: layout.items.map(\.id))
        let bottoms = ["coffee-table-1": 0, "side-table-1": 0.43, "table-lamp-1": 1.03]
        for (item, name) in zip(layout.items, names) {
            guard let bottom = bottoms[item.id] else { continue }
            let bounds = geometry.bounds(under: USDLayer.Path("/Room/Items/\(name)"))
            #expect(abs(bounds.min.y - bottom) < 0.001, "\(item.id) \(bounds)")
            #expect(abs(ItemPose(item: item).translation.y - bottom) < 0.001)
        }
    }

    /// A sofa something stands on is drawn with its seat below its back, so what stands on it shows (decision 1877).
    @Test func aCushionOnASofaShowsOverItsSeat() throws {
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        layout.items.append(
            PlacedItem(
                id: "cushion-1", kind: .other, name: "Cushion", size: ItemSize(width: 0.45, depth: 0.2, height: 0.4),
                position: Vec2(x: 2.6, z: 2.2), yawDegrees: 0, elevation: 0, mount: .floor, locked: false,
                placedBy: .user))
        let stood = EditApplier.apply(
            [.stand(itemID: "cushion-1", on: "sofa-1")], to: layout, in: try PreparedRoom(room))
        let (_, geometry) = try exported(room, try #require(stood.layout))
        let cushion = geometry.bounds(under: USDLayer.Path("/Room/Items/cushion_1"))
        #expect(abs(cushion.min.y - Stacking.seatHeight) < 0.001)
        let sofa = geometry.bounds(under: USDLayer.Path("/Room/Items/sofa_1"))
        #expect(abs(sofa.max.y - 0.85) < 0.001 && abs(sofa.max.x - sofa.min.x - 2.2) < 0.001)
        // The front band is the seat's: nothing of the sofa's front is above it.
        let front = geometry.bounds(under: USDLayer.Path("/Room/Items/sofa_1/Front"))
        #expect(abs(front.max.y - Stacking.seatHeight) < 0.001)
    }

    @Test func exportIsDeterministic() throws {
        let room = try catalog.room("living-l-shaped")
        let layout = try catalog.layout(room: "living-l-shaped", variant: "tv-over-fireplace")
        let first = try flattenedText(of: try exported(room, layout).url)
        let second = try flattenedText(of: try exported(room, layout).url)
        #expect(first.contains("sofa_1"))
        #expect(first == second)
    }

    @Test func wallOpacityChangesOnlyTheWallMaterial() throws {
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let opaque = try flattenedText(of: try exported(room, layout).url)
        let translucent = try flattenedText(
            of: try exported(room, layout, options: USDExportOptions(wallOpacity: 0.4)).url)
        let changed = zip(opaque.split(separator: "\n"), translucent.split(separator: "\n")).filter { $0 != $1 }
        #expect(opaque.split(separator: "\n").count == translucent.split(separator: "\n").count)
        #expect(changed.count == 1)
        #expect(changed.first?.1.contains("inputs:opacity = 0.4") == true)
    }

    @Test func aPathThatIsNotUSDZOrAnOpacityOutOfRangeIsRefused() throws {
        let room = try catalog.room("living-rect")
        #expect(throws: USDExportError.notUSDZ(directory.appendingPathComponent("room.usda").path)) {
            try USDExporter.export(room: room, layout: nil, to: directory.appendingPathComponent("room.usda"))
        }
        for opacity in [0, 1.5, .nan] {
            #expect(throws: USDExportError.self) {
                try USDExporter.export(
                    room: room, layout: nil, to: directory.appendingPathComponent("room.usdz"),
                    options: USDExportOptions(wallOpacity: opacity))
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func anOutputThatCannotBeWrittenIsReportedByItsPath() throws {
        let room = try catalog.room("living-rect")
        let missing = directory.appendingPathComponent("no-such-folder/room.usdz")
        #expect(
            throws: USDExportError.writeFailed(
                missing.path, "the folder \(missing.deletingLastPathComponent().path) does not exist")
        ) {
            try USDExporter.export(room: room, layout: nil, to: missing)
        }
        let locked = directory.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let unwritable = locked.appendingPathComponent("room.usdz")
        #expect(throws: USDExportError.writeFailed(unwritable.path, "the folder \(locked.path) is not writable")) {
            try USDExporter.export(room: room, layout: nil, to: unwritable)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: locked.path).isEmpty)
    }

    /// The exporter places an item at `ItemPose` and its model at `ModelFit.fill`, the functions the headset uses too
    /// (decision 522).
    @Test func theExporterPlacesModelsAsModelFitSays() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = folder.appending(path: "chair.usdz")
        try SyntheticPieceModel.write(
            SyntheticPieceModel.chair, turnedBy: 0, movedBy: SIMD3(0.35, 0.04, -0.2), to: model)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].pieceID = "made-up-chair"
        let item = layout.items[index]
        let exported = folder.appending(path: "room.usdz")
        let result = try USDExporter.export(
            room: room, layout: layout, to: exported, options: USDExportOptions(pieceModels: ["made-up-chair": model]))
        #expect(result.notes.isEmpty, "\(result.notes)")

        let stage = try USDStage.open(exported)
        let path = USDLayer.Path("/Room/Items/armchair_1")
        let prim = stage.prim(at: path)
        let pose = ItemPose(item: item)
        let translate: USDValue.Vec3d = try #require(prim.attribute(named: USDToken("xformOp:translate")).value())
        let yaw: Double = try #require(prim.attribute(named: USDToken("xformOp:rotateY")).value())
        #expect(SIMD3(translate.x, translate.y, translate.z) == pose.translation)
        #expect(yaw == pose.yawDegrees)

        let measured = try PieceModelCheck.measure(modelAt: model)
        let fit = try #require(ModelFit.fill(size: item.size, min: measured.min, max: measured.max))
        let metersPerUnit = try USDStage.open(model).metersPerUnit
        let modelPrim = stage.prim(at: path.appending(child: USDToken("Model")))
        let modelTranslate: USDValue.Vec3d = try #require(
            modelPrim.attribute(named: USDToken("xformOp:translate")).value())
        let modelScale: USDValue.Vec3d = try #require(modelPrim.attribute(named: USDToken("xformOp:scale")).value())
        #expect(SIMD3(modelTranslate.x, modelTranslate.y, modelTranslate.z) == fit.translation)
        #expect(SIMD3(modelScale.x, modelScale.y, modelScale.z) == fit.scale * metersPerUnit)
        // By hand: the chair spans x −0.30…0.30, y 0…0.80 and z −0.325…0.325, moved by (0.35, 0.04, −0.2), so
        // from (0.05, 0.04, −0.525) to (0.65, 0.84, 0.125), centered at (0.35, 0.44, −0.2); the armchair is 0.85 m
        // every way. Scale 0.85 / (0.6, 0.8, 0.65); translate −scale × (0.35, 0.04, −0.2). The points are stored as
        // floats, hence the tolerance.
        let scale = SIMD3(0.85 / 0.6, 0.85 / 0.8, 0.85 / 0.65)
        let handTranslate = SIMD3(-scale.x * 0.35, -scale.y * 0.04, scale.z * 0.2)
        #expect(item.size == ItemSize(width: 0.85, depth: 0.85, height: 0.85))
        for axis in 0..<3 {
            #expect(abs([modelScale.x, modelScale.y, modelScale.z][axis] - scale[axis]) < 1e-6)
            #expect(abs([modelTranslate.x, modelTranslate.y, modelTranslate.z][axis] - handTranslate[axis]) < 1e-6)
        }
        #expect(abs(handTranslate.x - -0.495_833_333) < 1e-9 && abs(handTranslate.z - 0.261_538_462) < 1e-9)
    }
}
