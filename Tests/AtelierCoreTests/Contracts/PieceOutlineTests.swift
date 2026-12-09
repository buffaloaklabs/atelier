import Foundation
import Testing

@testable import AtelierCore

/// A piece's full-detail model and plan outline (decision 421), the outline traced from triangles (decision 422), and a
/// model's footprint turned (decision 423).
struct PieceOutlineTests {
    static let chairSize = ItemSize(width: 0.6, depth: 0.6, height: 0.8)

    static func square(_ halfWidth: Double, _ halfDepth: Double) -> [Vec2] {
        // Counterclockwise from above: a negative shoelace sum, +z down the page.
        [
            Vec2(x: -halfWidth, z: -halfDepth), Vec2(x: -halfWidth, z: halfDepth), Vec2(x: halfWidth, z: halfDepth),
            Vec2(x: halfWidth, z: -halfDepth),
        ]
    }

    static func piece(_ change: (inout Piece) -> Void = { _ in }) -> Piece {
        var piece = Piece(id: "made-up-chair", name: "Made-up Chair", kind: .armchair, size: chairSize, status: .owned)
        change(&piece)
        return piece
    }

    // MARK: The contract

    @Test func anOldCatalogDecodesAndEncodesUnchanged() throws {
        let text = """
            {
              "pieces" : [
                {
                  "id" : "harbor-sofa",
                  "kind" : "sofa",
                  "modelFile" : "harbor-sofa.usdz",
                  "name" : "Harbor Sofa",
                  "size" : {
                    "depth" : 0.94,
                    "height" : 0.838,
                    "width" : 2.134
                  },
                  "status" : "considering"
                }
              ],
              "schemaVersion" : 1
            }
            """
        let list = try ContractCoding.decoder.decode(PieceList.self, from: Data(text.utf8))
        #expect(list.pieces[0].fullModelFile == nil && list.pieces[0].planOutline == nil)
        #expect(String(decoding: try ContractCoding.encoder.encode(list), as: UTF8.self) == text)
        #expect(try list.validated() == list)
    }

    @Test func aPieceWithAFullModelAndAnOutlineRoundTripsAndMatchesItsSchema() throws {
        let piece = PieceOutlineTests.piece {
            $0.modelFile = "made-up-chair.usdz"
            $0.fullModelFile = "made-up-chair.full.usdz"
            $0.planOutline = PieceOutlineTests.square(0.3, 0.3)
        }
        let list = PieceList(pieces: [piece])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        let issues = JSONSchemaValidator.validate(
            data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues == [])
    }

    @Test func aFullModelIsNamedForItsPieceAndNeedsAWorkingModel() {
        let list = PieceList(pieces: [
            PieceOutlineTests.piece {
                $0.modelFile = "made-up-chair.usdz"
                $0.fullModelFile = "made-up-chair-full.usdz"
            },
            PieceOutlineTests.piece {
                $0.id = "alone"
                $0.fullModelFile = "alone.full.usdz"
            },
        ])
        #expect(Self.paths(of: list) == ["/pieces/0/fullModelFile", "/pieces/1/fullModelFile"])
    }

    @Test func anOutlineIsValidated() {
        let tooFew = [Vec2(x: 0, z: 0), Vec2(x: 0.1, z: 0)]
        let outside = PieceOutlineTests.square(0.4, 0.3)
        let clockwise = Array(PieceOutlineTests.square(0.3, 0.3).reversed())
        let bowTie = [Vec2(x: -0.3, z: -0.3), Vec2(x: 0.3, z: 0.3), Vec2(x: 0.3, z: -0.3), Vec2(x: -0.3, z: 0.3)]
        let notFinite = [Vec2(x: 0, z: 0), Vec2(x: .nan, z: 0.1), Vec2(x: 0.1, z: 0.1)]
        let tooMany = (0..<49).map { Vec2(x: 0, z: 0.25).rotated(byDegrees: -Double($0) * 360 / 49) }
        for outline in [tooFew, outside, clockwise, bowTie, notFinite, tooMany] {
            #expect(!Piece.outlineProblems(outline, size: PieceOutlineTests.chairSize).isEmpty, "\(outline)")
            let list = PieceList(pieces: [PieceOutlineTests.piece { $0.planOutline = outline }])
            #expect(Self.paths(of: list) == ["/pieces/0/planOutline"])
        }
        #expect(Piece.outlineProblems(PieceOutlineTests.square(0.3, 0.3), size: PieceOutlineTests.chairSize) == [])
        // Within the tolerance of the box.
        #expect(Piece.outlineProblems(PieceOutlineTests.square(0.304, 0.3), size: PieceOutlineTests.chairSize) == [])
    }

    static func paths(of list: PieceList) -> [String] {
        do {
            _ = try list.validated()
            return []
        } catch {
            return Array(Set(error.issues.map(\.path))).sorted()
        }
    }

    // MARK: Tracing

    /// Two triangles covering an axis-aligned rectangle.
    static func rectangle(_ minX: Double, _ minZ: Double, _ maxX: Double, _ maxZ: Double) -> [(Vec2, Vec2, Vec2)] {
        let a = Vec2(x: minX, z: minZ)
        let b = Vec2(x: maxX, z: minZ)
        let c = Vec2(x: maxX, z: maxZ)
        let d = Vec2(x: minX, z: maxZ)
        return [(a, b, c), (a, c, d)]
    }

    static func check(_ outline: [Vec2]?) throws -> Polygon {
        let outline = try #require(outline)
        let polygon = Polygon(vertices: outline)
        #expect(polygon.isSimple)
        #expect(polygon.isCounterclockwiseFromAbove)
        #expect(outline.count <= Piece.maximumOutlineVertices)
        return polygon
    }

    @Test func anLShapeKeepsItsInsideCorner() throws {
        // A sectional: 2.4 m along the back, 1.6 m down the left side, each arm 0.9 m deep.
        let triangles = Self.rectangle(0, 0, 2.4, 0.9) + Self.rectangle(0, 0.9, 0.9, 1.6)
        let polygon = try Self.check(PlanOutline.trace(triangles: triangles))
        #expect(abs(polygon.area - (2.4 * 0.9 + 0.9 * 0.7)) < 0.01)
        #expect(!polygon.contains(Vec2(x: 1.8, z: 1.3)))
        #expect(polygon.contains(Vec2(x: 0.4, z: 1.4)))
        #expect(polygon.vertices.count <= 8)
    }

    @Test func fourLegsAndASeatAreOneShapeAndSplayedLegsShow() throws {
        // The seat 0.5 m square; four legs splayed 3 cm past its corners, each 4 cm square.
        var triangles = Self.rectangle(-0.25, -0.25, 0.25, 0.25)
        for (x, z) in [(-0.28, -0.28), (0.24, -0.28), (-0.28, 0.24), (0.24, 0.24)] {
            triangles += Self.rectangle(x, z, x + 0.04, z + 0.04)
        }
        let polygon = try Self.check(PlanOutline.trace(triangles: triangles))
        #expect(polygon.contains(Vec2(x: -0.27, z: -0.27)))
        #expect(polygon.contains(Vec2(x: 0.27, z: 0.27)))
        // Between the legs, outside the seat's edge, is not the chair.
        #expect(!polygon.contains(Vec2(x: 0, z: -0.275)))
    }

    @Test func aNoisyMeshWithAStrayFragmentKeepsTheShape() throws {
        // An L of 2.4 by 1.6 m in cells of 2 cm, each split into two triangles with every corner jittered up to 3 mm,
        // as a photogrammetry mesh's are, and a stray patch of floor 0.4 m off its open corner.
        var generator = SeededGenerator(seed: 7)
        func jitter(_ point: Vec2) -> Vec2 {
            Vec2(
                x: point.x + Double.random(in: -0.003...0.003, using: &generator),
                z: point.z + Double.random(in: -0.003...0.003, using: &generator))
        }
        var triangles: [(Vec2, Vec2, Vec2)] = []
        let cell = 0.02
        for column in 0..<120 {
            for row in 0..<80 {
                let x = Double(column) * cell
                let z = Double(row) * cell
                guard z < 0.9 || x < 0.9 else { continue }
                let a = jitter(Vec2(x: x, z: z))
                let b = jitter(Vec2(x: x + cell, z: z))
                let c = jitter(Vec2(x: x + cell, z: z + cell))
                let d = jitter(Vec2(x: x, z: z + cell))
                triangles += [(a, b, c), (a, c, d)]
            }
        }
        triangles += Self.rectangle(2.0, 1.3, 2.3, 1.55)
        #expect(triangles.count > 10_000)
        let polygon = try Self.check(PlanOutline.trace(triangles: triangles))
        #expect(abs(polygon.area - (2.4 * 0.9 + 0.9 * 0.7)) < 0.05)
        #expect(!polygon.contains(Vec2(x: 2.15, z: 1.4)))
        #expect(!polygon.contains(Vec2(x: 1.6, z: 1.2)))
        #expect(polygon.contains(Vec2(x: 0.45, z: 1.4)))
    }

    @Test func legsAloneAreJoinedOnlyWhenClose() throws {
        // Four legs 0.5 m apart and nothing between: the largest part alone is kept, so the outline is one leg.
        var triangles: [(Vec2, Vec2, Vec2)] = []
        for (x, z) in [(0.0, 0.0), (0.5, 0.0), (0.0, 0.5), (0.5, 0.5)] {
            triangles += Self.rectangle(x, z, x + 0.05, z + 0.05)
        }
        let polygon = try Self.check(PlanOutline.trace(triangles: triangles))
        #expect(polygon.area < 0.01)
    }

    @Test func aTurnedBoxIsTracedTurned() throws {
        let box = OrientedBox(center: Vec2(x: 0.2, z: -0.1), width: 1.0, depth: 0.4, yawDegrees: 30)
        let corners = box.corners
        let triangles = [(corners[0], corners[1], corners[2]), (corners[0], corners[2], corners[3])]
        let polygon = try Self.check(PlanOutline.trace(triangles: triangles))
        #expect(abs(polygon.area - 0.4) < 0.02)
        #expect(polygon.contains(box.center))
        #expect(!polygon.contains(Vec2(x: box.center.x, z: box.center.z + 0.4)))
    }

    @Test func edgeOnFacesStillMark() throws {
        // A vertical panel seen from above is a line of degenerate triangles; its edges are still drawn.
        let panel = [(Vec2(x: 0, z: 0), Vec2(x: 1, z: 0), Vec2(x: 1, z: 0))]
        let seat = Self.rectangle(0, 0, 1, 0.5)
        let polygon = try Self.check(PlanOutline.trace(triangles: seat + panel))
        #expect(abs(polygon.area - 0.5) < 0.02)
        #expect(PlanOutline.trace(triangles: []) == nil)
        #expect(PlanOutline.trace(triangles: panel) == nil)
    }

    @Test func anOutlineIsFittedRescaledAndPlacedAsTheExportPlacesTheModel() throws {
        let outline = Self.square(0.25, 0.5).map { $0 + Vec2(x: 1, z: 2) }
        let fitted = PlanOutline.fitted(
            outline, from: (Vec2(x: 0.75, z: 1.5), Vec2(x: 1.25, z: 2.5)), to: ItemSize(width: 1, depth: 2, height: 1))
        #expect(fitted == Self.square(0.5, 1))
        let rescaled = PlanOutline.rescaled(
            fitted, from: ItemSize(width: 1, depth: 2, height: 1), to: ItemSize(width: 2, depth: 1, height: 1))
        #expect(rescaled == Self.square(1, 0.5))
        let item = PlacedItem(
            id: "chair-1", kind: .armchair, name: "Chair", size: ItemSize(width: 1, depth: 2, height: 1),
            position: Vec2(x: 3, z: 4), yawDegrees: 90, placedBy: .user)
        let placed = PlanOutline.placed(fitted, pieceSize: ItemSize(width: 1, depth: 2, height: 1), on: item)
        for (point, corner) in zip(placed, Self.square(0.5, 1)) {
            let expected = item.position + corner.rotated(byDegrees: 90)
            #expect(point.distance(to: expected) < 1e-9)
        }
        // Placed counterclockwise still, and on the item's footprint.
        #expect(Polygon(vertices: placed).isCounterclockwiseFromAbove)
        for corner in item.footprint.corners {
            #expect(placed.contains { $0.distance(to: corner) < 1e-9 })
        }
    }

    // MARK: The footprint

    @Test func aFootprintTurnsAndSquaresUp() {
        let box = OrientedBox(center: .zero, width: 1.0, depth: 0.4, yawDegrees: 12)
        let footprint = ModelFootprint(points: box.corners, bottom: 0.1, top: 0.9)
        let squared = footprint.squaredUp(near: 0)
        // Turning by -12 (348) lines the box up; the turn nearest 0 is kept within 45°.
        #expect(abs(squared - 348) < 0.6)
        let size = footprint.size(turnedBy: squared)
        #expect(abs(size.width - 1.0) < 0.01 && abs(size.depth - 0.4) < 0.01 && abs(size.height - 0.8) < 1e-9)
        let quarter = footprint.size(turnedBy: squared + 90)
        #expect(abs(quarter.width - 0.4) < 0.01 && abs(quarter.depth - 1.0) < 0.01)
        #expect(abs(footprint.squaredUp(near: 90) - 78) < 0.6)
    }

    @Test func aSymmetricPieceStartsUnturned() {
        // A round table of 64 sides, off its least-area turn: the turn is noise, so it starts as captured.
        let circle = (0..<64).map { Vec2(x: 0.5, z: 0).rotated(byDegrees: 2 + Double($0) * 5.625) }
        let round = ModelFootprint(points: circle, bottom: 0, top: 0.7)
        #expect(round.squaredUp(near: 0) != 0)
        #expect(round.startingTurn() == 0)
        // A box 12° off square starts squared up.
        let box = OrientedBox(center: .zero, width: 1.0, depth: 0.4, yawDegrees: 12)
        let turned = ModelFootprint(points: box.corners, bottom: 0, top: 0.8)
        #expect(abs(turned.startingTurn() - 348) < 0.6)
    }
}
