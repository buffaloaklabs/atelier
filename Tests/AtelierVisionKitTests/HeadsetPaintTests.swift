import AtelierCore
import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// The headset's paint over the memory network (decision 845): what a scene paints on arrival, the Finishes switch
/// and the paint depth remembered, the panels snapped onto the walls seen, and a relaunch's finishes.
@MainActor
final class HeadsetPaintTests {
    let rig: HeadsetModelTests

    init() throws {
        rig = try HeadsetModelTests()
    }

    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)

    /// A made-up image's bytes, under its digest's name.
    func madeUpImage() throws -> (SurfaceImage, URL) {
        let folder = try visionFolder()
        let drawn = folder.appending(path: "drawn.png")
        try Data((0..<4_000).map { UInt8($0 % 251) }).write(to: drawn)
        let image = SurfaceImage(digest: try ModelDigests.sha256(of: drawn), fileExtension: .png)
        let file = folder.appending(path: image.fileName)
        try FileManager.default.moveItem(at: drawn, to: file)
        return (image, file)
    }

    /// `living-rect/good` with the room's finishes and the layout's proposal as given, `armchair-1` on a made-up
    /// model, and `image`'s file sent when given: the scene, its models' files and its images' files.
    func scene(
        room surfaces: RoomSurfaces? = nil, proposed: RoomSurfaces?, image: (SurfaceImage, URL)? = nil
    ) async throws -> (SceneMessage, [String: URL], [String: URL]) {
        var room = try visionFixtures.room("living-rect")
        room.surfaces = surfaces
        room.schemaVersion = Room.schemaVersion(forPeak: nil, surfaces: surfaces, openings: room.openings)
        room = try room.validated()
        var layout = try visionFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = proposed
        layout.items[0].pieceID = "piece-a"
        layout = try layout.validated(in: room)
        let model = try visionFolder().appending(path: "chair.usdz")
        try Data(repeating: 7, count: 2_048).write(to: model)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
            pieceModels: ["piece-a": model], imageFiles: image.map { [$0.0.fileName: $0.1] } ?? [:],
            digests: ModelDigests())
        return (made.scene, made.files, made.imageFiles)
    }

    /// The model paired, `scene` sent and shown.
    func received(
        _ model: HeadsetModel, _ made: (SceneMessage, [String: URL], [String: URL])
    ) async throws -> AnchoredLinkSession {
        let session = try await rig.paired(model)
        try await session.send(made.0, files: made.1, imageFiles: made.2)
        #expect(try await rig.eventually { model.scene?.message.sendID == made.0.sendID })
        return session
    }

    /// The room fitted to every wall seen and accepted, so it is confirming at the fit.
    func confirm(_ model: HeadsetModel) async throws {
        let room = try #require(model.scene?.message.room)
        model.wallsDetected(AlignmentSessionTests.seen(room))
        #expect(try await rig.eventually { model.alignment.showsPieces })
        model.alignment.accept()
        guard case .confirming = model.alignment.phase else {
            Issue.record("expected confirming, not \(model.alignment.phase)")
            return
        }
    }

    static func wallTwo(_ finish: SurfaceFinish) -> RoomSurfaces {
        RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: finish)])
    }

    @Test func aProposedColorIsPaintedOnArrival() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        #expect(model.paint.walls.map(\.wallID) == ["wall-2"])
        #expect(model.paint.walls.first?.color == Self.green.color)
        #expect(model.hasProposals)
        #expect(model.paintLines == ["Painting 1 wall."])
    }

    @Test func aSceneWithoutProposalsShowsNoSwitch() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(room: RoomSurfaces(walls: Self.white), proposed: nil))
        #expect(!model.hasProposals)
        #expect(model.paint == .none)
        #expect(model.paintLines == [])
        #expect(model.panels == [])
    }

    @Test func theSwitchHidesAndIsRemembered() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        model.setShowsFinishes(false)
        #expect(model.paint == .none)
        #expect(model.hasProposals)
        #expect(model.paintLines == [])
        #expect(!rig.model().showsFinishes)
        model.setShowsFinishes(true)
        #expect(model.paint.walls.count == 1)
        #expect(rig.model().showsFinishes)
    }

    @Test func theDepthStepsAndClamps() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        try await confirm(model)
        #expect(model.paintDepth == 0.06)
        let before = try #require(model.panels.first)
        #expect(before.snapped)
        model.stepPaintDepth(by: 1)
        #expect(model.paintDepth == 0.07)
        let after = try #require(model.panels.first)
        #expect(abs((after.origin - before.origin).dot(before.inward) - 0.01) < 1e-9)
        model.stepPaintDepth(by: -10)
        #expect(model.paintDepth == 0.02)
        model.stepPaintDepth(by: 30)
        #expect(model.paintDepth == 0.15)
        #expect(rig.model().paintDepth == 0.15)
    }

    @Test func aWallNotFoundIsNamed() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: RoomSurfaces(walls: Self.green)))
        #expect(!model.paintLines.contains { $0.hasPrefix("wall-") })
        try await confirm(model)
        #expect(model.paintLines == ["Painting 4 walls."])
        let room = try #require(model.scene?.message.room)
        model.wallsDetected(AlignmentSessionTests.seen(room, only: ["wall-1", "wall-3", "wall-4"]))
        #expect(model.paintLines == ["Painting 4 walls.", PaintText.notFound("wall-2")])
        #expect(model.panels.first { $0.wallID == "wall-2" }?.snapped == false)
        model.wallsDetected(AlignmentSessionTests.seen(room))
        #expect(model.paintLines == ["Painting 4 walls."])
    }

    @Test func anUnpaintedWallIsNeverNamed() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        try await confirm(model)
        let room = try #require(model.scene?.message.room)
        model.wallsDetected(AlignmentSessionTests.seen(room, only: ["wall-1", "wall-2", "wall-4"]))
        #expect(model.paintLines == ["Painting 1 wall."])
        #expect(model.panels.map(\.wallID) == ["wall-2"])
    }

    @Test func aBookcaseFrontDoesNotMoveThePaint() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        try await confirm(model)
        let room = try #require(model.scene?.message.room)
        let wall = try #require(room.wall("wall-2"))
        let placed = try #require(model.panels.first)
        let front = Segment(
            a: wall.segment.point(at: 0.5) + wall.inwardNormal * 0.30,
            b: wall.segment.point(at: 2.3) + wall.inwardNormal * 0.30)
        model.wallsDetected(
            AlignmentSessionTests.seen(room) + [DetectedWall(segment: AlignmentSessionTests.truth.apply(front))])
        let panel = try #require(model.panels.first)
        #expect(panel.snapped)
        #expect(panel == placed)
        // Seen alone, the bookcase is not the wall: the plan's line is kept and the wall named.
        model.wallsDetected(
            AlignmentSessionTests.seen(room, only: ["wall-1", "wall-3", "wall-4"])
                + [DetectedWall(segment: AlignmentSessionTests.truth.apply(front))])
        #expect(model.panels.first?.snapped == false)
        #expect(model.paintLines.contains(PaintText.notFound("wall-2")))
    }

    /// The app reports no place for an anchor that is not tracked; the panels keep their places through the loss, so the
    /// paint is not redrawn on the plan's lines and back (decision 1303).
    @Test func thePaintKeepsItsPlaceThroughALostAnchor() async throws {
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(Self.green)))
        try await confirm(model)
        model.alignment.accept()
        model.roomAnchorPlaced(AlignmentSessionTests.truth, floorHeight: 0)
        let panels = model.panels
        #expect(panels.map(\.snapped) == [true])
        model.roomAnchorPlaced(nil, floorHeight: nil)
        model.alignment.anchorTracked(false)
        #expect(model.panels == panels)
        model.roomAnchorPlaced(AlignmentSessionTests.truth, floorHeight: 0)
        model.alignment.anchorTracked(true)
        #expect(model.panels == panels)
    }

    /// A damaged image is dropped and named on the panel in place of the missing-images line; the wall keeps its
    /// color (decision 843, as amended).
    @Test func aDamagedImageIsNamed() async throws {
        let image = try madeUpImage()
        let damaged = try visionFolder().appending(path: image.0.fileName)
        try Data(repeating: 9, count: 4_000).write(to: damaged)
        var finish = Self.green
        finish.image = image.0
        let model = rig.model()
        _ = try await received(model, try await scene(proposed: Self.wallTwo(finish), image: (image.0, damaged)))
        #expect(model.paint.walls.first?.image == nil)
        #expect(model.paint.walls.first?.color == Self.green.color)
        #expect(
            model.paintLines == [
                "Painting 1 wall.",
                "The image for wall-2 arrived damaged, so it is not shown. Send again from your Mac.",
            ])
    }

    @Test func theSavedScenesFinishesComeBack() async throws {
        let image = try madeUpImage()
        var finish = Self.green
        finish.image = image.0
        let first = rig.model()
        let made = try await scene(proposed: Self.wallTwo(finish), image: image)
        #expect(made.0.images?.count == 1)
        _ = try await received(first, made)
        #expect(first.paint.walls.first?.image == image.0)

        let again = rig.model()
        await again.start()
        #expect(again.paint.walls.first?.image == image.0)
        #expect(again.paint.walls.first?.imageFile.map { try? Data(contentsOf: $0) } == (try Data(contentsOf: image.1)))
        #expect(!again.paintLines.contains(PaintText.missing))

        for file in try FileManager.default.contentsOfDirectory(
            at: rig.imageCacheFolder, includingPropertiesForKeys: nil)
        {
            try FileManager.default.removeItem(at: file)
        }
        let emptied = rig.model()
        await emptied.start()
        #expect(emptied.paint.walls.first?.image == nil)
        #expect(emptied.paint.walls.first?.color == Self.green.color)
        #expect(emptied.paintLines.last == PaintText.missing)
    }
}
