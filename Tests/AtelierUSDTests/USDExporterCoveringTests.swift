import AtelierCore
import Foundation
import Testing
import USDKit

@testable import AtelierUSD

/// Each window's covering drawn in the shape of its type and its color (decisions 884 and 2129).
@Suite(.usesUSD)
final class USDExporterCoveringTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    static let honeycomb = WindowCovering(
        type: .honeycomb, mount: .inside, color: LabColor(l: 90, a: 0, b: 5), source: .lab)
    static let roller = WindowCovering(
        type: .roller, mount: .outside, color: LabColor(l: 40, a: 10, b: -20), source: .hex)
    static let drapery = WindowCovering(type: .drapery, material: "linen", length: .floor, source: .designer)

    private func export(_ room: Room, _ layout: Layout?) throws -> (URL, StageGeometry) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        try USDExporter.export(room: room, layout: layout, to: url)
        return (url, try StageGeometry(url: url))
    }

    private func export(
        _ room: Room, _ layout: Layout?, options: USDExportOptions
    ) throws -> (USDExportResult, StageGeometry) {
        let url = directory.appendingPathComponent("\(UUID().uuidString).usdz")
        let result = try USDExporter.export(room: room, layout: layout, to: url, options: options)
        return (result, try StageGeometry(url: url))
    }

    private func livingRect() throws -> (Room, Layout) {
        (try catalog.room("living-rect"), try catalog.layout(room: "living-rect", variant: "good"))
    }

    private func bounds(_ geometry: StageGeometry, _ prim: String) -> Bounds3 {
        geometry.bounds(under: USDLayer.Path("/Room/Coverings/\(prim)"))
    }

    private func expect(_ bounds: Bounds3, x: ClosedRange<Double>, y: ClosedRange<Double>, z: ClosedRange<Double>) {
        let expected = Bounds3(
            min: Point3(x: x.lowerBound, y: y.lowerBound, z: z.lowerBound),
            max: Point3(x: x.upperBound, y: y.upperBound, z: z.upperBound))
        #expect(bounds.matches(expected, within: 1e-4), "\(bounds) is not \(expected)")
    }

    @Test func noCoveringsWritesNoCoveringPrimOrMaterial() throws {
        let (room, layout) = try livingRect()
        let (_, geometry) = try export(room, layout)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings")).isValid)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering")).isValid)
    }

    @Test func anInsideShadeFillsTheFrameLoweredByHalf() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        let (_, geometry) = try export(room, layout)
        // window-1: wall-1 runs along +z at x = 0, the room at +x; offset 1.5, width 1.2, sill 0.76, top 2.13.
        expect(bounds(geometry, "window_1"), x: -0.05...(-0.03), y: 1.44...2.12, z: 1.51...2.69)
        let prim = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1"))
        #expect(
            prim.relationship(named: USDToken("material:binding")).targets.first.map { "\($0)" }
                == "/Room/Looks/Covering")
    }

    @Test func anOutsideShadeTakesTheAllowancesAndItsColor() throws {
        var (room, layout) = try livingRect()
        layout.proposedCoverings = [OpeningCovering(openingID: "window-2", covering: Self.roller)]
        let (_, geometry) = try export(room, layout)
        // window-2: wall-3 runs along −z at x = 4.27, the room at −x; it spans z 2.08 to 3.08.
        let top = 2.13 + 0.1016
        expect(
            bounds(geometry, "window_2"), x: (4.27 - 0.06)...(4.27 - 0.01), y: (top - 0.5 * (top - 0.76))...top,
            z: (2.08 - 0.0762)...(3.08 + 0.0762))
        let color: USDValue.Vec3f = try #require(
            geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering/Surface"))
                .attribute(named: USDToken("inputs:diffuseColor")).value())
        let linear = Self.roller.color!.linearSRGB
        #expect(abs(Double(color.x) - linear.red) < 1e-6)
        #expect(abs(Double(color.z) - linear.blue) < 1e-6)
        let roughness: Float = try #require(
            geometry.stage.prim(at: USDLayer.Path("/Room/Looks/Covering/Surface"))
                .attribute(named: USDToken("inputs:roughness")).value())
        #expect(abs(roughness - 0.9) < 1e-6)
    }

    @Test func anOutsideExtentStaysOnItsWallAndUnderTheCeiling() throws {
        var (room, layout) = try livingRect()
        room.openings[1].offset = 0
        room.openings[1].height = 1.64
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.roller)]
        let (_, geometry) = try export(try room.validated(), layout)
        let box = bounds(geometry, "window_1")
        #expect(abs(box.min.z) < 1e-6)
        #expect(abs(box.max.y - 2.44) < 1e-6)
    }

    @Test func aDraperyIsTwoPanelsBesideTheOpening() throws {
        var (room, layout) = try livingRect()
        room.coverings = [
            OpeningCovering(openingID: "window-1", covering: Self.drapery),
            OpeningCovering(openingID: "window-2", covering: WindowCovering(type: .none, source: .lab)),
        ]
        let (_, geometry) = try export(room, layout)
        let faces = geometry.meshFaces(under: USDLayer.Path("/Room/Coverings/window_1")).flatMap(\.faces)
        #expect(faces.count > 100, "the panels are not pleated")
        expect(bounds(geometry, "window_1"), x: 0.01...0.06, y: 0.01...(2.13 + 0.1016), z: 1.2...3.0)
        // The opening itself stays clear between the panels.
        #expect(faces.allSatisfy { face in face.points.allSatisfy { $0.z <= 1.5 + 1e-6 || $0.z >= 2.7 - 1e-6 } })
        // The rod runs through both panels and past them, over the opening.
        let rod = bounds(geometry, "window_1_rod")
        #expect(rod.min.z < 1.2 && rod.max.z > 3.0)
        #expect(rod.min.y > 2.13 && rod.max.y < 2.13 + 0.1016)
        // `none` draws nothing.
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_2")).isValid)
    }

    @Test func aDraperyOverAShadeIsDrawnInFrontOfIt() throws {
        var (room, layout) = try livingRect()
        let over = WindowCovering(
            type: .drapery, color: LabColor(l: 60, a: 5, b: 5), length: .floor, source: .lab)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb, over: over)]
        let (_, geometry) = try export(room, layout)
        // The shade is where it was; the drapery's two panels start past the layered offset from the wall.
        expect(bounds(geometry, "window_1"), x: -0.05...(-0.03), y: 1.44...2.12, z: 1.51...2.69)
        let drapery = bounds(geometry, "window_1_over")
        expect(drapery, x: 0.07...0.12, y: 0.01...(2.13 + 0.1016), z: 1.2...3.0)
        #expect(drapery.min.x > bounds(geometry, "window_1").max.x)
        let prim = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1_over"))
        #expect(
            prim.relationship(named: USDToken("material:binding")).targets.first.map { "\($0)" }
                == "/Room/Looks/Covering_2")
    }

    @Test func aLayerOverNoneOrWithoutOneDrawsNoSecondPrim() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        let (_, geometry) = try export(room, layout)
        #expect(!geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1_over")).isValid)
    }

    @Test func aWoodBlindIsDownToTheSillWithSlatsOneSeesBetween() throws {
        var (room, layout) = try livingRect()
        let blind = WindowCovering(type: .woodBlind, mount: .inside, source: .lab)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: blind)]
        let (_, geometry) = try export(room, layout)
        expect(bounds(geometry, "window_1"), x: -0.085...(-0.03), y: 0.76...2.12, z: 1.51...2.69)
        // Seen straight on, clear of the cords, nothing covers part of the height between two slats.
        let shape = try #require(CoveringGeometry.shape(for: room.coverings![0], in: room))
        let spans = Self.heights(of: shape.body, atZ: 1.6)
        let covered = spans.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        #expect(spans.count > 20)
        #expect(covered < 0.8 * (2.12 - 0.76))
    }

    /// The heights the faces of `mesh` cover where they cross `z`, joined where they touch.
    private static func heights(of mesh: MeshData, atZ z: Double) -> [ClosedRange<Double>] {
        var next = 0
        var spans: [ClosedRange<Double>] = []
        for count in mesh.faceVertexCounts {
            let face = mesh.points[next..<(next + Int(count))]
            next += Int(count)
            guard face.contains(where: { $0.z < z }), face.contains(where: { $0.z > z }) else { continue }
            let y = face.map(\.y)
            spans.append(y.min()!...y.max()!)
        }
        return spans.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { joined, span in
            if let last = joined.last, span.lowerBound <= last.upperBound + 1e-6 {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, span.upperBound)
            } else {
                joined.append(span)
            }
        }
    }

    @Test(arguments: [CoveringType.sheerBlind, .zebra])
    func aSheerBlindsClothIsSeeThroughAndItsVanesAreNot(type: CoveringType) throws {
        var (room, layout) = try livingRect()
        let sheer = WindowCovering(type: type, mount: .outside, source: .lab)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: sheer)]
        let (_, geometry) = try export(room, layout)
        func opacity(_ prim: String) throws -> Float {
            let looks = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/\(prim)"))
                .relationship(named: USDToken("material:binding")).targets
            let look = try #require(looks.first)
            return try #require(
                geometry.stage.prim(at: USDLayer.Path("\(look)/Surface"))
                    .attribute(named: USDToken("inputs:opacity")).value())
        }
        #expect(try opacity("window_1") < 0.5)
        #expect(try opacity("window_1_solid") == 1)
    }

    /// Whatever the type and mount, and however small the window, a covering stays in its place on the wall, in front of
    /// or behind the drapery's, with every normal of length 1.
    @Test(arguments: CoveringType.allCases, CoveringMount.allCases)
    func everyShapeStaysInItsPlace(type: CoveringType, mount: CoveringMount) throws {
        var (room, _) = try livingRect()
        for (width, height) in [(1.2, 1.37), (0.2, 0.15), (3.0, 1.6)] {
            room.openings[1].offset = 0.1
            room.openings[1].width = width
            room.openings[1].height = height
            let entry = OpeningCovering(
                openingID: "window-1", covering: WindowCovering(type: type, mount: mount, source: .lab))
            guard let shape = CoveringGeometry.shape(for: entry, in: room) else {
                #expect(type == .none)
                continue
            }
            let points = shape.body.points + shape.solids.points + shape.rod.points
            #expect(!points.isEmpty)
            #expect(points.allSatisfy { $0.y >= 0 && $0.y <= 2.44 + 1e-9 && $0.z >= -1e-9 })
            // `window-1`'s wall is at x = 0 with the room at +x.
            let isInside = mount == .inside && type != .drapery
            let place =
                isInside ? (-0.1)...(-0.03 + 1e-9) : (0.01 - 1e-9)...(CoveringGeometry.layeredDraperyOffset - 1e-9)
            #expect(points.allSatisfy { place.contains($0.x) })
            let normals = shape.body.normals + shape.solids.normals + shape.rod.normals
            #expect(normals.count == points.count)
            #expect(normals.allSatisfy { abs($0.dot($0) - 1) < 1e-6 })
            for part in [shape.body, shape.solids, shape.rod] { Self.expectFacesOutward(part) }
        }
    }

    /// Every face winds the way its normals point, and the faces enclose a volume from outside.
    private static func expectFacesOutward(_ mesh: MeshData) {
        guard !mesh.isEmpty else { return }
        var next = 0
        var volume = 0.0
        var isWound = true
        for count in mesh.faceVertexCounts {
            let corners = Array(next..<(next + Int(count)))
            next += Int(count)
            let first = mesh.points[corners[0]]
            for (b, c) in zip(corners.dropFirst(), corners.dropFirst(2)) {
                let area = (mesh.points[b] - first).cross(mesh.points[c] - first)
                volume += first.dot(area) / 6
                if corners.contains(where: { area.dot(mesh.normals[$0]) < -1e-12 }) { isWound = false }
            }
        }
        #expect(isWound)
        #expect(volume > 0)
    }

    /// On every wall of a room whose walls run four ways, at the wall's far end too, a covering faces the room.
    @Test(arguments: CoveringType.allCases.filter { $0 != .none })
    func everyShapeFollowsItsWall(type: CoveringType) throws {
        var (room, _) = try livingRect()
        let drapery = WindowCovering(type: .drapery, source: .lab)
        for wall in room.walls {
            room.openings[1].wallID = wall.id
            room.openings[1].offset = wall.length - 1.2
            room.openings[1].width = 1.2
            let entry = OpeningCovering(
                openingID: "window-1", covering: WindowCovering(type: type, mount: .outside, source: .lab),
                over: drapery)
            let shape = try #require(CoveringGeometry.shape(for: entry, in: room))
            let over = try #require(CoveringGeometry.overShape(for: entry, in: room))
            func away(_ points: [Vec3]) -> [Double] {
                points.map { (Vec2(x: $0.x, z: $0.z) - wall.start).dot(wall.inwardNormal) }
            }
            func along(_ points: [Vec3]) -> [Double] {
                points.map { (Vec2(x: $0.x, z: $0.z) - wall.start).dot(wall.segment.direction) }
            }
            let own = shape.body.points + shape.solids.points + shape.rod.points
            let outer = over.body.points + over.rod.points
            #expect(away(own).min()! >= 0.01 - 1e-9)
            #expect(away(own).max()! < away(outer).min()!)
            #expect(along(own + outer).max()! <= wall.length + 1e-9)
            for part in [shape.body, shape.solids, shape.rod, over.body, over.rod] { Self.expectFacesOutward(part) }
        }
    }

    @Test func aShadeHasItsOwnShape() throws {
        var (room, _) = try livingRect()
        func body(_ type: CoveringType) throws -> MeshData {
            let covering = WindowCovering(type: type, mount: .inside, source: .lab)
            room.coverings = [OpeningCovering(openingID: "window-1", covering: covering)]
            return try #require(CoveringGeometry.shape(for: room.coverings![0], in: room)).body
        }
        // Cells: faces that slope up and down, and more than one a hand's width.
        let honeycomb = try body(.honeycomb)
        #expect(honeycomb.normals.contains { $0.y > 0.2 && $0.y < 0.98 })
        #expect(honeycomb.faceVertexCounts.count > 100)
        // A roller is three boxes: the cassette, the cloth and the hem bar.
        #expect(try body(.roller).faceVertexCounts.count == 18)
        // A Roman shade reaches further out where it gathers at the bottom than above.
        let roman = try body(.roman).points
        let middle = (roman.map(\.y).min()! + roman.map(\.y).max()!) / 2
        let reach = { (points: [Vec3]) in points.map(\.x).max()! - points.map(\.x).min()! }
        #expect(reach(roman.filter { $0.y < middle }) > 3 * reach(roman.filter { $0.y > middle }))
    }

    @Test func aSheerRollersCassetteIsSolid() throws {
        var (room, layout) = try livingRect()
        let sheer = WindowCovering(type: .roller, mount: .outside, opacity: .sheer, source: .lab)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: sheer)]
        let (_, geometry) = try export(room, layout)
        #expect(geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1_solid")).isValid)
        let shape = try #require(CoveringGeometry.shape(for: room.coverings![0], in: room))
        #expect(shape.body.faceVertexCounts.count == 6 && shape.solids.faceVertexCounts.count == 12)
    }

    @Test func aDraperyUnderADraperyHasItsRodToo() throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.drapery, over: Self.drapery)]
        let (_, geometry) = try export(room, layout)
        let rod = bounds(geometry, "window_1_rod")
        #expect(rod.min.x < 0.05 && rod.max.x > 0.08)
    }

    @Test func aBlindOnAGlazedDoorStopsAboveTheFloor() throws {
        var (room, _) = try livingRect()
        room.openings[1].sillHeight = 0
        for type in [CoveringType.woodBlind, .sheerBlind] {
            let entry = OpeningCovering(openingID: "window-1", covering: WindowCovering(type: type, source: .lab))
            let shape = try #require(CoveringGeometry.shape(for: entry, in: room))
            #expect((shape.body.points + shape.solids.points).map(\.y).min()! >= CoveringGeometry.floorClearance - 1e-9)
        }
    }

    @Test(arguments: CoveringType.allCases.filter { $0 != .none })
    func theExportWithCoveringsPassesUSDChecker(type: CoveringType) throws {
        var (room, layout) = try livingRect()
        room.coverings = [OpeningCovering(openingID: "window-1", covering: WindowCovering(type: type, source: .lab))]
        layout.proposedCoverings = [OpeningCovering(openingID: "window-2", covering: Self.roller, over: Self.drapery)]
        let (url, _) = try export(room, layout)
        let result = try ModelConverter.run(
            "usdchecker", ["--arkit", url.path], in: directory, names: [url], allowFailure: true)
        #expect(result.status == 0, "\(result.output)")
    }

    /// A made-up cloth: the exporter reads the file only into the package.
    private func withCloth(_ body: (SurfaceImage, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let png = Data(
            base64Encoded:
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        let image = SurfaceImage(digest: SHA256Digest.hex(of: png), fileExtension: .png)
        let file = folder.appending(path: image.fileName)
        try png.write(to: file)
        try body(image, file)
    }

    @Test func aCoveringIsDrawnInItsTextureAtItsRealSize() throws {
        try withCloth { image, file in
            var (room, layout) = try livingRect()
            var roller = WindowCovering(type: .roller, mount: .outside, source: .lab)
            roller.texture = CoveringTexture(image: image, width: 0.1, height: 0.05)
            room.coverings = [OpeningCovering(openingID: "window-1", covering: roller)]
            let options = USDExportOptions(imageFiles: [image.fileName: file])
            let (result, geometry) = try export(room, layout, options: options)
            #expect(!result.notes.contains { $0.contains("window-1") })
            let faces = geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1/ImageFaces"))
            let look = try #require(faces.relationship(named: USDToken("material:binding")).targets.first)
            #expect(look == USDLayer.Path("/Room/Looks/TiledImage"))

            let mesh = try #require(CoveringGeometry.shape(for: room.coverings![0], in: room)).body
            #expect(mesh.imageFaces.count == mesh.faceVertexCounts.count)
            // The whole width of the cassette, 1.2 m and 3″ each side, and the drop from it to the hem's bottom.
            let window = try #require(room.opening("window-1"))
            let direction = try #require(room.wall(window.wallID)).segment.direction
            let across = zip(mesh.textureCoordinates, mesh.normals)
                .filter { abs(Vec2(x: $1.x, z: $1.z).dot(direction)) < 0.7 }.map(\.0.x)
            #expect(abs((across.max()! - across.min()!) - (1.2 + 6 * 0.0254) / 0.1) < 1e-6)

            // A file that has not arrived is noted, and the covering keeps its color.
            let (missing, plain) = try export(room, layout, options: USDExportOptions())
            #expect(missing.notes.contains { $0.contains("window-1") && $0.contains(image.fileName) })
            #expect(!plain.stage.prim(at: USDLayer.Path("/Room/Coverings/window_1/ImageFaces")).isValid)
        }
    }

    /// Seen from the room the wall's start is on the right, so an image that reads the right way round falls toward the
    /// wall's end, and rises up a face and toward the back of a slat's top.
    @Test func theImageIsNotMirrored() throws {
        try withCloth { image, _ in
            let (room, _) = try livingRect()
            let window = try #require(room.opening("window-1"))
            let wall = try #require(room.wall(window.wallID))
            for type in [CoveringType.roller, .woodBlind, .vertical, .panel] {
                var covering = WindowCovering(type: type, mount: .outside, source: .lab)
                covering.texture = CoveringTexture(image: image, width: 0.1, height: 0.05)
                let mesh = try #require(
                    CoveringGeometry.shape(
                        for: OpeningCovering(openingID: "window-1", covering: covering), in: room)
                ).body
                var next = 0
                var checked = 0
                for count in mesh.faceVertexCounts {
                    let corners = next..<(next + Int(count))
                    next += Int(count)
                    let normal = mesh.normals[corners.lowerBound]
                    let faces = Vec2(x: normal.x, z: normal.z).dot(wall.inwardNormal)
                    guard faces > 0.7 || normal.y > 0.7 else { continue }
                    checked += 1
                    for (one, other) in zip(corners, corners.dropFirst()) {
                        let step = mesh.points[other] - mesh.points[one]
                        let along = Vec2(x: step.x, z: step.z).dot(wall.segment.direction)
                        let up = normal.y > 0.7 ? -Vec2(x: step.x, z: step.z).dot(wall.inwardNormal) : step.y
                        let moved = mesh.textureCoordinates[other] - mesh.textureCoordinates[one]
                        if abs(along) > 1e-6 { #expect(moved.x * along < 0) }
                        if abs(up) > 1e-6 { #expect(moved.z * up > 0) }
                    }
                }
                #expect(checked > 2)
            }
        }
    }

    /// Two slats, one over the other, take different rows of the image.
    @Test func twoSlatsDoNotShowTheSameGrain() throws {
        try withCloth { image, _ in
            let (room, _) = try livingRect()
            var blind = WindowCovering(type: .woodBlind, mount: .inside, source: .lab)
            blind.texture = CoveringTexture(image: image, width: 0.15, height: 0.05)
            let entry = OpeningCovering(openingID: "window-1", covering: blind)
            let mesh = try #require(CoveringGeometry.shape(for: entry, in: room)).body
            var rows: Set<Int> = []
            var next = 0
            for count in mesh.faceVertexCounts {
                if mesh.normals[next].y > 0.8, mesh.normals[next].y < 0.95 {
                    rows.insert(
                        Int((mesh.textureCoordinates[next].z.truncatingRemainder(dividingBy: 1) * 1000).rounded()))
                }
                next += Int(count)
            }
            #expect(rows.count > 5)
        }
    }

    @Test func aConstructionChangesTheShape() throws {
        let (room, _) = try livingRect()
        func shape(_ type: CoveringType, _ made: CoveringConstruction?) throws -> CoveringShape {
            let covering = WindowCovering(type: type, mount: .outside, construction: made, source: .lab)
            return try #require(
                CoveringGeometry.shape(for: OpeningCovering(openingID: "window-1", covering: covering), in: room))
        }
        let faces = { (shape: CoveringShape) in shape.body.faceVertexCounts.count }
        #expect(
            try faces(shape(.honeycomb, CoveringConstruction(cellHeight: 0.0095)))
                > faces(shape(.honeycomb, CoveringConstruction(cellHeight: 0.019))))
        #expect(
            try faces(shape(.woodBlind, CoveringConstruction(slatDepth: 0.025)))
                > faces(shape(.woodBlind, CoveringConstruction(slatDepth: 0.0635))))
        let metal = try shape(.roller, CoveringConstruction(top: .metalFascia, topHeight: 0.1))
        #expect(metal.fascia.faceVertexCounts.count == 6 && metal.body.faceVertexCounts.count == 12)
        #expect(abs((metal.fascia.extent.max.y - metal.fascia.extent.min.y) - 0.1) < 1e-9)
        #expect(try shape(.roller, nil).fascia.isEmpty)
        // A screen that is a little open is seen through; a solid cloth is not.
        let screen = WindowCovering(type: .roller, construction: CoveringConstruction(openness: 0.05), source: .lab)
        #expect(Palette.Look(screen).opacity < 1 && Palette.Look(screen, isSolid: true).opacity == 1)
    }

    /// Its solid bands are as high as its construction says, with as much sheer cloth between them (decision 2135).
    @Test func aZebraShadesBandsAreTheirHeight() throws {
        let (room, _) = try livingRect()
        func spans(_ height: Double?, in room: Room) throws -> [ClosedRange<Double>] {
            let made = height.map { CoveringConstruction(bandHeight: $0) }
            let zebra = WindowCovering(type: .zebra, mount: .outside, construction: made, source: .lab)
            let solids = try #require(
                CoveringGeometry.shape(for: OpeningCovering(openingID: "window-1", covering: zebra), in: room)
            ).solids
            return stride(from: 0, to: solids.points.count, by: 24).map { start in
                let heights = solids.points[start..<(start + 24)].map(\.y)
                return heights.min()!...heights.max()!
            }
        }
        func bands(_ height: Double?) throws -> [Double] {
            try spans(height, in: room).map { $0.upperBound - $0.lowerBound }
        }
        let tall = try spans(0.15, in: room).filter { abs($0.upperBound - $0.lowerBound - 0.15) < 1e-6 }
            .sorted { $0.lowerBound < $1.lowerBound }
        for (low, high) in zip(tall, tall.dropFirst()) { #expect(abs(high.lowerBound - low.upperBound - 0.15) < 1e-6) }
        // Even a short window's shade has a band besides its cassette and hem bar.
        var short = room
        short.openings[1].height = 0.15
        #expect(try spans(0.3, in: short).count == 3)
        let wide = try bands(0.15)
        #expect(wide.filter { abs($0 - 0.15) < 1e-6 }.count >= 3)
        #expect(try bands(0.075).count > wide.count)
        #expect(try bands(nil) == bands(CoveringGeometry.bandHeight))
    }

    /// A vertical blind's vanes reach from side to side, and wider ones are fewer; sliding panels cover half the width, each
    /// clear of the next (decision 2138).
    @Test func vanesFillTheWidthAndPanelsHalfOfIt() throws {
        let (room, _) = try livingRect()
        let window = try #require(room.opening("window-1"))
        let wall = try #require(room.wall(window.wallID))
        func body(_ type: CoveringType, _ made: CoveringConstruction? = nil) throws -> MeshData {
            // Recorded as sheer, so that the cloth is apart from the rails.
            let covering = WindowCovering(
                type: type, mount: .outside, opacity: .sheer, construction: made, source: .lab)
            return try #require(
                CoveringGeometry.shape(for: OpeningCovering(openingID: "window-1", covering: covering), in: room)
            ).body
        }
        func span(_ mesh: MeshData) -> Double {
            let across = mesh.points.map { (Vec2(x: $0.x, z: $0.z) - wall.start).dot(wall.segment.direction) }
            return across.max()! - across.min()!
        }
        let width = window.width + 2 * CoveringGeometry.outsideSideAllowance
        let vanes = try body(.vertical)
        #expect(abs(span(vanes) - width) < 0.005)
        let wideVanes = try body(.vertical, CoveringConstruction(slatDepth: 0.127))
        #expect(wideVanes.points.count < vanes.points.count)
        let panels = try body(.panel, CoveringConstruction(panelWidth: 0.3))
        #expect(abs(span(panels) - width / 2) < 0.005)
        let count = panels.points.count / 24
        #expect(count >= 3)
        let outs = stride(from: 0, to: panels.points.count, by: 24).map { start in
            let out = panels.points[start..<(start + 24)].map {
                (Vec2(x: $0.x, z: $0.z) - wall.start).dot(wall.inwardNormal)
            }
            return out.min()!...out.max()!
        }.sorted { $0.lowerBound < $1.lowerBound }
        for (near, far) in zip(outs, outs.dropFirst()) { #expect(far.lowerBound - near.upperBound > 0.004) }
    }

    /// However wide the opening and narrow the panels, no gap shows between two of them (decision 2138).
    @Test func panelsLeaveNoGap() throws {
        for (width, panel) in [(3.0, 0.2), (3.66, 0.3), (7.9, 0.6), (0.3, 1.2), (1.2, 0.2)] {
            let box = CoveringBox(
                origin: .zero, along: Vec2(x: 1, z: 0), inward: Vec2(x: 0, z: 1), width: width, depth: 0.055,
                bottom: 0, top: 2)
            var (cloth, rails) = (MeshData(), MeshData())
            box.addPanels(to: &cloth, rails: &rails, made: CoveringConstruction(panelWidth: panel))
            let spans = stride(from: 0, to: cloth.points.count, by: 24).map { start in
                let across = cloth.points[start..<(start + 24)].map(\.x)
                return across.min()!...across.max()!
            }.sorted { $0.lowerBound < $1.lowerBound }
            #expect(spans.count <= CoveringGeometry.maximumPanels)
            #expect(spans[0].lowerBound < 1e-9 && abs(spans.last!.upperBound - width / 2) < 1e-9)
            for (one, next) in zip(spans, spans.dropFirst()) { #expect(next.lowerBound <= one.upperBound) }
        }
    }

    /// A vane shows its cloth at its real size, measured along the vane, and two vanes show different parts of it.
    @Test func aVaneIsDrawnInItsClothAtItsRealSize() throws {
        try withCloth { image, _ in
            let (room, _) = try livingRect()
            var blind = WindowCovering(type: .vertical, mount: .outside, opacity: .sheer, source: .lab)
            blind.texture = CoveringTexture(image: image, width: 0.1, height: 0.05)
            let entry = OpeningCovering(openingID: "window-1", covering: blind)
            let mesh = try #require(CoveringGeometry.shape(for: entry, in: room)).body
            var next = 0
            var starts: [Double] = []
            for count in mesh.faceVertexCounts {
                let corners = next..<(next + Int(count))
                next += Int(count)
                let points = mesh.points[corners]
                let across = Vec2(
                    x: points.map(\.x).max()! - points.map(\.x).min()!,
                    z: points.map(\.z).max()! - points.map(\.z).min()!
                ).length
                // The vane's two broad faces, not its cut edges.
                guard across > 0.05, points.map(\.y).max()! - points.map(\.y).min()! > 0.1 else { continue }
                let shown = mesh.textureCoordinates[corners].map(\.x)
                // The first and the last vane lose a fraction of a millimeter of a corner at the blind's sides.
                #expect(abs((shown.max()! - shown.min()!) * 0.1 - across) < 0.0005)
                starts.append(shown.min()!)
            }
            #expect(starts.count > 10 && Set(starts.map { Int(($0 * 1000).rounded()) }).count >= starts.count / 2)
        }
    }

    /// The deepest slat there may be stays inside the wall's outer face.
    @Test func aDeepInsideBlindStaysInTheWall() throws {
        let (room, _) = try livingRect()
        let window = try #require(room.opening("window-1"))
        let wall = try #require(room.wall(window.wallID))
        let made = CoveringConstruction(slatDepth: CoveringConstruction.slatDepths.upperBound)
        for type in [CoveringType.woodBlind, .vertical] {
            let blind = WindowCovering(type: type, mount: .inside, construction: made, source: .lab)
            let mesh = try #require(
                CoveringGeometry.shape(for: OpeningCovering(openingID: "window-1", covering: blind), in: room)
            ).body
            let outs = mesh.points.map { (Vec2(x: $0.x, z: $0.z) - wall.start).dot(wall.inwardNormal) }
            #expect(outs.min()! > -USDExporter.wallThickness)
            if type == .vertical { #expect(outs.max()! < 0) }
        }
    }

    /// The deepest vane there is still clears a drapery over it.
    @Test func aDraperyClearsADeepVane() throws {
        let (room, _) = try livingRect()
        let vane = CoveringConstruction(slatDepth: 0.0762)
        let entry = OpeningCovering(
            openingID: "window-1",
            covering: WindowCovering(type: .sheerBlind, mount: .outside, construction: vane, source: .lab),
            over: WindowCovering(type: .drapery, source: .lab))
        let under = try #require(CoveringGeometry.shape(for: entry, in: room))
        let over = try #require(CoveringGeometry.overShape(for: entry, in: room))
        #expect((under.body.points + under.solids.points).map(\.x).max()! < over.body.points.map(\.x).min()!)
    }

    /// A viewer that hides a wall hides what hangs on it by these names (decision 2134).
    @Test func everyCoveringIsNamedOnItsWall() throws {
        var (room, layout) = try livingRect()
        room.coverings = room.openings.filter(\.canTakeCovering).map {
            OpeningCovering(
                openingID: $0.id, covering: WindowCovering(type: .sheerBlind, source: .lab),
                over: WindowCovering(type: .drapery, source: .lab))
        }
        let bare = try #require(room.coverings?.last?.openingID)
        layout.proposedCoverings = [
            OpeningCovering(openingID: bare, covering: WindowCovering(type: .none, source: .lab))
        ]
        let names = USDExporter.coveringNames(of: room, layout: layout)
        #expect(names.count == room.walls.count)
        let (_, geometry) = try export(room, layout, options: USDExportOptions())
        for (wall, names) in zip(room.walls, names) {
            let drawn = room.openings.filter { opening in
                opening.wallID == wall.id && opening.id != bare
                    && room.coverings?.contains { $0.openingID == opening.id } == true
            }
            #expect(names.count == drawn.count * 5)
            for opening in drawn {
                for end in ["", "_over", "_solid", "_rod"] {
                    let name = USDNames.identifier(opening.id + end)
                    #expect(names.contains(name))
                    #expect(geometry.stage.prim(at: USDLayer.Path("/Room/Coverings/\(name)")).isValid, "\(name)")
                }
            }
        }
        #expect(!names.joined().contains(USDNames.identifier(bare)))
        #expect(names.joined().count == Set(names.joined()).count)
    }
}
