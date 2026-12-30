import AtelierCore
import DrawingRoomLink
import Foundation
import Testing
import simd

@testable import AtelierVisionKit

/// A received scene's pieces and the room's pose in the world (decision 528).
struct ScenePlacementTests {
    @Test func piecesTakeCoresPoses() throws {
        let scene = try goodScene()
        let pieces = ScenePlacement.pieces(of: scene, modelFiles: [:])
        #expect(pieces.map(\.itemID) == scene.layout.items.map(\.id))
        for (piece, item) in zip(pieces, scene.layout.items) {
            #expect(piece.pose == ItemPose(item: item))
            #expect(piece.size == item.size)
            #expect(piece.kind == item.kind)
            #expect(piece.model == nil)
        }
    }

    @Test func anItemWithAModelNamesItsFile() throws {
        let file = URL(fileURLWithPath: "/tmp/made-up.usdz")
        let pieces = ScenePlacement.pieces(of: try goodScene(), modelFiles: ["armchair-1": file])
        #expect(pieces.first { $0.itemID == "armchair-1" }?.model == file)
        #expect(pieces.filter { $0.model != nil }.count == 1)
    }

    /// A rug over another lies on it, higher when the one under it shows its image (decision 1601).
    /// A sofa things stand on, drawn as a box, is a seat with a back behind it; without a seat height, or with one near
    /// its top, it is one box (decision 1884).
    @Test func aSeatIsDrawnWithABack() throws {
        var scene = try goodScene()
        let sofa = try #require(scene.layout.item("sofa-1"))
        func boxes() throws -> [PieceBox] {
            try #require(ScenePlacement.pieces(of: scene, modelFiles: [:]).first { $0.itemID == "sofa-1" })
                .fallbackBoxes
        }
        let whole = PieceBox(bottom: 0, height: sofa.size.height, depth: sofa.size.depth, centerZ: 0)
        #expect(try boxes() == [whole])
        scene.seatHeights = [SeatHeight(itemID: "sofa-1", height: 0.45)]
        let parts = try boxes()
        try #require(parts.count == 2)
        let (seat, back) = (parts[0], parts[1])
        #expect(
            seat.height == 0.45 && back.height == sofa.size.height && back.depth == Stacking.defaultBackDepth(of: sofa))
        // Side by side from the front edge to the rear one.
        #expect(abs(seat.centerZ + seat.depth / 2 - sofa.size.depth / 2) < 1e-12)
        #expect(abs((seat.centerZ - seat.depth / 2) - (back.centerZ + back.depth / 2)) < 1e-12)
        #expect(abs(back.centerZ - back.depth / 2 + sofa.size.depth / 2) < 1e-12)
        scene.seatHeights = [SeatHeight(itemID: "sofa-1", height: sofa.size.height)]
        #expect(try boxes() == [whole])
    }

    /// Wall art with its picture's file shows it, upright and not mirrored, a quarter turn at a time (decision 2119).
    @Test func wallArtShowsItsPicture() throws {
        var scene = try goodScene()
        scene.layout.items.append(
            placementItem(
                "art-1", .wallArt, width: 0.6, depth: 0.03, height: 0.9, x: 2, z: 0.015, elevation: 1.2, mount: .wall))
        let image = SurfaceImage(
            digest: String(repeating: "b", count: 64), fileExtension: .png, quarterTurns: 1)
        scene.artImages = [ArtImage(itemID: "art-1", image: image, byteCount: 10)]
        let file = URL(fileURLWithPath: "/tmp/made-up.png")
        let pieces = ScenePlacement.pieces(of: scene, modelFiles: [:], imageFiles: [image.fileName: file])
        #expect(pieces.compactMap(\.picture) == [PiecePicture(file: file, quarterTurns: 1)])
        #expect(pieces.last?.picture != nil)
        #expect(ScenePlacement.pieces(of: scene, modelFiles: [:]).allSatisfy { $0.picture == nil })
        #expect(
            PiecePicture(file: file, quarterTurns: 0).corners == [
                SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1),
            ])
        #expect(Set(PiecePicture(file: file, quarterTurns: 1).corners).count == 4)
    }

    @Test func aRugOverAnotherIsRaised() throws {
        var scene = try goodScene()
        let rug = try #require(scene.layout.item("rug-1"))
        var small = rug
        small.id = "rug-2"
        small.size = ItemSize(width: 1, depth: 0.8, height: 0.02)
        scene.layout.items = [rug, small]
        func pieces(_ painted: Set<String>) -> [PlacedPiece] {
            ScenePlacement.pieces(of: scene, modelFiles: [:], paintedRugs: painted)
        }
        func heights(_ painted: Set<String>) -> [Double] { pieces(painted).map(\.pose.translation.y) }
        func tops(_ painted: Set<String>) -> [Double] {
            pieces(painted).map { $0.pose.translation.y + $0.pose.boxHeight }
        }
        // Boxes stay on the floor, the second taller, so none of it floats (decision 1607).
        #expect(heights([]) == [0, 0])
        #expect(zip(tops([]), [0.01, 0.012]).allSatisfy { abs($0 - $1) < 1e-12 })
        #expect(zip(heights(["rug-1", "rug-2"]), [0, 0.002]).allSatisfy { abs($0 - $1) < 1e-12 })
        // An image lies 3 cm above its pose, and the box over it reaches from the floor to 2 mm above that.
        #expect(heights(["rug-1"]) == [0, 0])
        #expect(abs(tops(["rug-1"])[1] - 0.032) < 1e-12)
        #expect(pieces(["rug-1"]).allSatisfy { $0.lift == 0 && $0.underlay == nil })
    }

    /// A rug raised as its model stands on a second copy of it, and the box drawn when the model does not load, like a
    /// raised image's sides, reaches the floor (decision 1783).
    @Test func aRaisedRugReachesTheFloor() throws {
        var scene = try goodScene()
        let rug = try #require(scene.layout.item("rug-1"))
        var small = rug
        small.id = "rug-2"
        small.size = ItemSize(width: 1, depth: 0.8, height: 0.02)
        scene.layout.items = [rug, small]
        let file = URL(fileURLWithPath: "/tmp/made-up-rug.usdz")
        let pieces = ScenePlacement.pieces(of: scene, modelFiles: ["rug-2": file], paintedRugs: ["rug-1"])
        #expect(pieces[0].lift == 0 && pieces[0].underlay == nil)
        // 2 mm over the image 3 cm up, less the model's own 2 cm.
        let raised = pieces[1]
        #expect(abs(raised.lift - 0.012) < 1e-12 && abs(raised.pose.translation.y - 0.012) < 1e-12)
        let underlay = try #require(raised.underlay)
        #expect(abs(underlay.height - 0.022) < 1e-12 && underlay.width < 1 && underlay.depth < 0.8)
        #expect(abs(raised.pose.translation.y + raised.fallbackBox.bottom) < 1e-12)
        #expect(abs(raised.fallbackBox.height - (raised.lift + ItemPose.rugHeight)) < 1e-12)
    }

    /// A rug's image alone is one quad; raised over another rug it has four sides down to the floor, each facing out and
    /// colored as the image's edge above it (decision 1783).
    @Test func aRaisedImageHasSides() {
        let size = ItemSize(width: 2, depth: 1, height: 0.01)
        let flat = PaintedRugSurface(size: size, lift: 0, quarterTurns: 1)
        #expect(flat.positions.count == 4 && flat.indices == [0, 1, 2, 0, 2, 3])
        #expect(flat.positions.allSatisfy { $0.y == ScenePaint.rugLift })
        let raised = PaintedRugSurface(size: size, lift: 0.012, quarterTurns: 1)
        #expect(Array(raised.positions.prefix(4)) == flat.positions && raised.positions.count == 20)
        #expect(raised.positions.map(\.y).min() == -0.012)
        for triangle in stride(from: 0, to: raised.indices.count, by: 3) {
            let corners = raised.indices[triangle..<(triangle + 3)].map(Int.init)
            let (a, b, c) = (
                raised.positions[corners[0]], raised.positions[corners[1]], raised.positions[corners[2]]
            )
            let (u, v) = (b - a, c - a)
            let across = SIMD3(u.y * v.z - u.z * v.y, u.z * v.x - u.x * v.z, u.x * v.y - u.y * v.x)
            #expect((across * raised.normals[corners[0]]).sum() > 0, "triangle \(triangle / 3)")
        }
        for index in 4..<20 {
            let position = raised.positions[index]
            let above = flat.positions.firstIndex { $0.x == position.x && $0.z == position.z }
            #expect(above.map { flat.coordinates[$0] } == raised.coordinates[index])
        }
    }

    @Test func anchorPoseMapsRoomPointsAsTheTransformDoes() {
        let transforms = [
            AlignmentTransform.identity, AlignmentTransform(yawDegrees: 90, translation: Vec2(x: 1, z: -2)),
            AlignmentTransform(yawDegrees: 33.5, translation: Vec2(x: -4.25, z: 0.7)),
        ]
        let points = [Vec2(x: 0, z: 0), Vec2(x: 1, z: 0), Vec2(x: 0, z: 1), Vec2(x: 3.2, z: -1.7)]
        for transform in transforms {
            let matrix = AnchorPose.matrix(transform, floorHeight: -1.4)
            for point in points {
                let world = matrix * SIMD4(point.x, 0, point.z, 1)
                let expected = transform.apply(point)
                #expect(abs(world.x - expected.x) < 1e-12)
                #expect(abs(world.y - -1.4) < 1e-12)
                #expect(abs(world.z - expected.z) < 1e-12)
            }
        }
    }
}
