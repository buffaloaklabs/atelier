import AtelierCore
import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// The placement mode in `HeadsetModel` over the memory network (decision 1303): when it starts and ends, pinches in
/// the world, ghosts on the walls seen, and records kept across edits, layouts and launches.
@MainActor
final class HeadsetPlacementTests {
    let rig: HeadsetModelTests
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    /// The hand tracking's clock, moved on by each pinch.
    private var clock: TimeInterval = 100

    init() throws {
        rig = try HeadsetModelTests()
    }

    static let floorHeight = -1.2
    /// An anchor nothing like the one the walls are seen under, so a missing or wrong conversion shows.
    static let turned = AlignmentTransform(yawDegrees: 90, translation: Vec2(x: 10, z: 5))

    // MARK: Helpers

    func goodLayout(_ variant: String = "good") throws -> Layout {
        try visionFixtures.layout(room: "living-rect", variant: variant)
    }

    /// Sends `layout`, with the models of `pieceModels`, and waits until it is shown.
    func send(
        _ layout: Layout, room: String = "living-rect", pieceModels: [String: URL] = [:],
        over session: AnchoredLinkSession, to model: HeadsetModel
    ) async throws {
        let made = try await SceneMessage.make(
            room: try visionFixtures.room(room).validated(), layout: layout, layoutName: layout.name,
            invalidSummary: nil, pieceModels: pieceModels, digests: ModelDigests())
        try await session.send(made.scene, files: made.files)
        #expect(try await rig.eventually { model.scene?.message.sendID == made.scene.sendID })
    }

    /// Fits the shown room to the walls seen, accepts it, and reports its anchor at `anchor`.
    func anchor(_ model: HeadsetModel, at anchor: AlignmentTransform = AlignmentSessionTests.truth) async throws {
        let room = try #require(model.scene?.message.room)
        model.wallsDetected(AlignmentSessionTests.seen(room))
        #expect(try await rig.eventually { model.alignment.showsPieces })
        model.alignment.accept()
        try model.anchorAccepted(UUID())
        model.alignment.accept()
        model.roomAnchorPlaced(anchor, floorHeight: Self.floorHeight)
    }

    /// A paired model placing `layout`, or `living-rect/good`, its room anchored at `anchor`.
    func placing(
        _ layout: Layout? = nil, pieceModels: [String: URL] = [:],
        at anchor: AlignmentTransform = AlignmentSessionTests.truth
    ) async throws -> (HeadsetModel, AnchoredLinkSession) {
        let model = rig.model()
        let session = try await rig.paired(model)
        try await send(layout ?? goodLayout(), pieceModels: pieceModels, over: session, to: model)
        try await self.anchor(model, at: anchor)
        model.startPlacing()
        #expect(model.placement != nil)
        return (model, session)
    }

    /// A second launch over the same support folder, its room back on its remembered anchor, placing.
    func relaunched(seeing walls: [DetectedWall]) async throws -> HeadsetModel {
        let model = rig.model()
        await model.start()
        #expect(model.alignment.phase == .waitingForAnchor)
        model.wallsDetected(walls)
        model.alignment.anchorTracked(true)
        model.roomAnchorPlaced(AlignmentSessionTests.truth, floorHeight: Self.floorHeight)
        model.startPlacing()
        #expect(model.placement != nil)
        return model
    }

    /// The room's walls as seen, wall-2 (behind the sofa) `outward` meters outside the plan's.
    func walls(wallTwoOutward outward: Double) throws -> [DetectedWall] {
        let room = try placementRoom()
        let wall = try #require(room.wall("wall-2"))
        let offset = wall.inwardNormal * -outward
        let moved = Segment(a: wall.start + offset, b: wall.end + offset)
        return AlignmentSessionTests.seen(room, only: ["wall-1", "wall-3", "wall-4"])
            + [DetectedWall(segment: AlignmentSessionTests.truth.apply(moved))]
    }

    /// Opens the right hand, then holds a pinch at `world` for 0.4 s.
    func pinch(_ model: HeadsetModel, world: SIMD3<Double>) {
        func sample(gap: Double) {
            model.handSample(
                hand: .right, thumbTip: world - SIMD3(gap / 2, 0, 0), indexTip: world + SIMD3(gap / 2, 0, 0),
                at: clock, now: now)
            clock += 0.05
        }
        sample(gap: 0.06)
        for _ in 0..<9 { sample(gap: 0.004) }
    }

    /// Pinches the active ghost's marks, each moved by `offset` in the room, through the anchor.
    func measureActive(_ model: HeadsetModel, offset: Vec2 = .zero) throws {
        let marks = try #require(model.placementGhosts.first { $0.strength == .active }).marks
        #expect(!marks.isEmpty)
        let anchor = try #require(model.anchorTransform)
        model.placementMeasure()
        for mark in marks {
            let plan = anchor.apply(Vec2(x: mark.x, z: mark.z) + offset)
            pinch(model, world: SIMD3(plan.x, mark.y + Self.floorHeight, plan.z))
        }
    }

    /// Measures the sofa where its ghost is and says it is placed.
    func placeSofa(_ model: HeadsetModel) throws {
        model.placementActivate("sofa-1")
        try measureActive(model)
        #expect(model.placement?.grades["sofa-1"] == .placed)
        model.placementConfirm(at: now)
        #expect(model.placement?.state(of: "sofa-1") == .placed)
    }

    func saved(layout: String = "living-rect-good") -> [PlacementRecord] {
        PlacementMemory(folder: rig.supportFolder).records(forRoom: "living-rect", layout: layout)
    }

    func movingSofa(_ layout: Layout, by offset: Vec2) throws -> Layout {
        var layout = layout
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].position = layout.items[index].position + offset
        return layout
    }

    // MARK: Starting

    @Test func placingIsOfferedOnlyOnceAnchored() async throws {
        let model = rig.model()
        #expect(!model.canPlacePieces)
        let session = try await rig.paired(model)
        try await send(goodLayout(), over: session, to: model)
        #expect(!model.canPlacePieces)
        model.startPlacing()
        #expect(model.placement == nil && model.placementGhosts.isEmpty)
        try await anchor(model)
        #expect(model.canPlacePieces)
        model.roomAnchorPlaced(AlignmentSessionTests.truth, floorHeight: nil)
        #expect(!model.canPlacePieces)
        model.roomAnchorPlaced(nil, floorHeight: nil)
        #expect(!model.canPlacePieces)
        model.roomAnchorPlaced(AlignmentSessionTests.truth, floorHeight: 0)
        model.alignment.anchorTracked(false)
        #expect(!model.canPlacePieces)
    }

    @Test func startingPlacingBuildsTheSessionFromTheScene() async throws {
        let (model, _) = try await placing()
        #expect(model.placementGhosts.count == 13)
        #expect(model.placement?.activeItemID == "ceiling-light-1")
        #expect(model.placementGuidance(facingWorld: nil, now: now)?.itemID == "ceiling-light-1")
        #expect(model.piecesShownWhilePlacing.isEmpty)
        model.stopPlacing()
        #expect(model.placement == nil && model.placementGhosts.isEmpty)
        #expect(model.placementGuidance(facingWorld: nil, now: now) == nil)
    }

    // MARK: Hands and facing

    @Test func aPinchInTheWorldLandsInTheRoomsFrame() async throws {
        let (model, _) = try await placing(at: Self.turned)
        model.placementActivate("sofa-1")
        model.placementMeasure()
        // Room (1.8, 3.93) turned 90° is (3.93, -1.8), then slid by (10, 5); 0.4 m over a floor at -1.2.
        pinch(model, world: SIMD3(13.93, -0.8, 3.2))
        let point = try #require(model.placement?.pinches.first)
        #expect(model.placement?.pinches.count == 1)
        #expect(abs(point.x - 1.8) < 1e-9 && abs(point.y - 0.4) < 1e-9 && abs(point.z - 3.93) < 1e-9)
    }

    @Test func handsAreIgnoredUnlessMeasuring() async throws {
        let (model, _) = try await placing()
        model.placementActivate("sofa-1")
        let before = model.placement
        pinch(model, world: SIMD3(1, 0, 1))
        #expect(model.placement == before)
        model.placementMeasure()
        model.placementCancelMeasuring()
        pinch(model, world: SIMD3(1, 0, 1))
        #expect(model.placement == before)
    }

    @Test func handsAreIgnoredWhileTrackingIsLost() async throws {
        let (model, _) = try await placing()
        model.placementActivate("sofa-1")
        model.placementMeasure()
        model.alignment.anchorTracked(false)
        pinch(model, world: SIMD3(1, 0, 1))
        #expect(model.placement?.isMeasuring == true && model.placement?.pinches.isEmpty == true)
        model.alignment.anchorTracked(true)
        pinch(model, world: SIMD3(1, 0, 1))
        #expect(model.placement?.pinches.count == 1)
    }

    @Test func theFacingIsTurnedIntoTheRoomsFrame() async throws {
        let (model, _) = try await placing(at: Self.turned)
        model.placementActivate("sofa-1")
        // The real sofa is 10″ too far along the room's +x.
        try measureActive(model, offset: Vec2(x: 0.254, z: 0))
        // The world's +x is the room's +z under this anchor; facing it, the room's -x is to the right.
        let facing = try #require(model.placementGuidance(facingWorld: Vec2(x: 1, z: 0), now: now))
        #expect(facing.lines == ["Slide 10″ right."])
        let away = try #require(model.placementGuidance(facingWorld: Vec2(x: 0, z: 1), now: now))
        #expect(away.lines == ["Slide 10″ away."])
        #expect(model.placementGuidance(facingWorld: nil, now: now)?.lines == ["Slide 10″."])
    }

    @Test func aGhostTakesItsSeatFromTheScene() async throws {
        var layout = try goodLayout()
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].seatHeight = 0.45
        layout.schemaVersion = Layout.seatHeightSchemaVersion
        let (model, _) = try await placing(layout)
        let ghosts = model.placementGhosts
        #expect(ghosts.first { $0.itemID == "sofa-1" }?.seat?.height == 0.45)
        #expect(ghosts.filter { $0.seat != nil }.count == 1)
    }

    // MARK: The walls seen

    @Test func ghostsRideAWallSeenWithNoPaint() async throws {
        let (model, _) = try await placing()
        #expect(model.paint == .none)
        let before = try #require(model.placementGhosts.first { $0.itemID == "sofa-1" }).pose.translation
        model.wallsDetected(try walls(wallTwoOutward: 0.06))
        let after = try #require(model.placementGhosts.first { $0.itemID == "sofa-1" }).pose.translation
        #expect(abs(after.z - before.z - 0.06) < 1e-9 && abs(after.x - before.x) < 1e-9)
    }

    @Test func ghostsStayWhereTheyAreWhileTheAnchorIsUnknown() async throws {
        let (model, _) = try await placing()
        model.wallsDetected(try walls(wallTwoOutward: 0.06))
        let before = model.placementGhosts
        model.alignment.anchorTracked(false)
        model.roomAnchorPlaced(nil, floorHeight: nil)
        #expect(model.placementGhosts == before)
    }

    /// A lost anchor's place and the walls seen meanwhile are not to be trusted: here either alone would move the
    /// sofa's ghost past the leave tolerance, and an edit would then send the sofa back.
    @Test func nothingMovesWhileTrackingIsLost() async throws {
        let (model, session) = try await placing()
        let seen = try walls(wallTwoOutward: 0.10)
        model.wallsDetected(seen)
        try placeSofa(model)
        let placed = try #require(model.placement)
        let ghosts = model.placementGhosts
        let records = saved()

        model.alignment.anchorTracked(false)
        let truth = AlignmentSessionTests.truth
        let drifted = truth.slid(by: Vec2(x: 0, z: 0.09).rotated(byDegrees: truth.yawDegrees))
        model.roomAnchorPlaced(drifted, floorHeight: Self.floorHeight)
        #expect(model.placement == placed)
        model.wallsDetected(try walls(wallTwoOutward: 0.01))
        #expect(model.placement == placed && model.placementGhosts == ghosts)
        #expect(saved() == records)

        let edited = try movingSofa(goodLayout(), by: Vec2(x: 0.02, z: 0))
        try await send(edited, over: session, to: model)
        #expect(model.placement?.state(of: "sofa-1") == .placed)
        #expect(model.placement?.sentBack.isEmpty == true)
        #expect(saved().map(\.itemID) == ["sofa-1"])
        let afterEdit = try #require(model.placement)

        // The app reports the place before it says the anchor is tracked again.
        model.wallsDetected(seen)
        model.roomAnchorPlaced(truth, floorHeight: Self.floorHeight)
        #expect(model.placement == afterEdit)
        model.alignment.anchorTracked(true)
        #expect(model.placement == afterEdit)
        // Tracked again, the ghosts ride the walls seen as before.
        model.wallsDetected(try walls(wallTwoOutward: 0.06))
        let center = try #require(model.placement?.target("sofa-1")).pose.center
        #expect(abs(center.z - (4.405 + 0.06)) < 1e-9)
    }

    /// The sofa stands against a real wall 10 cm outside the plan's, past the leave tolerance from an unsnapped ghost,
    /// so this holds only when the walls are snapped before the records are read.
    @Test func aRecordOnASnappedGhostSurvivesASmallEditAndARelaunch() async throws {
        let (first, _) = try await placing()
        let seen = try walls(wallTwoOutward: 0.10)
        first.wallsDetected(seen)
        try placeSofa(first)

        // The design changed by 2 cm while the app was closed.
        var message = try #require(SceneStore(folder: rig.supportFolder).load()?.message)
        message.layout = try movingSofa(message.layout, by: Vec2(x: 0.02, z: 0))
        try SceneStore(folder: rig.supportFolder).save(message)

        let again = try await relaunched(seeing: seen)
        #expect(again.placement?.state(of: "sofa-1") == .placed)
        #expect(again.placement?.sentBack.isEmpty == true)
    }

    // MARK: Records

    @Test func placedPiecesSurviveARelaunch() async throws {
        let (first, _) = try await placing()
        try placeSofa(first)
        first.placementActivate("rug-1")
        first.placementSkip(at: now)
        #expect(saved().map(\.itemID) == ["rug-1", "sofa-1"])

        let again = try await relaunched(seeing: AlignmentSessionTests.seen(placementRoom()))
        #expect(again.placement?.state(of: "sofa-1") == .placed)
        #expect(again.placement?.state(of: "rug-1") == .skipped)
        #expect(again.placement?.placedCount == 1)
        #expect(again.placement?.records["sofa-1"] == first.placement?.records["sofa-1"])
        again.placementUnplace("sofa-1")
        #expect(saved().map(\.itemID) == ["rug-1"])
    }

    @Test func anEditFromTheMacSendsAMovedPieceBack() async throws {
        let (model, session) = try await placing()
        try placeSofa(model)
        try await send(movingSofa(goodLayout(), by: Vec2(x: 0.254, z: 0)), over: session, to: model)
        #expect(model.placement?.state(of: "sofa-1") == .toPlace)
        #expect(model.placement?.sentBack == ["sofa-1"])
        #expect(abs((model.placement?.error(for: "sofa-1")?.distance ?? 0) - 0.254) < 1e-9)
        #expect(saved().isEmpty)
    }

    /// Two layouts of a room share item IDs, and a piece placed for one says nothing of the other.
    @Test func anotherLayoutOfTheRoomHasItsOwnRecords() async throws {
        let (model, session) = try await placing()
        try placeSofa(model)
        let other = try goodLayout("no-lamps")
        #expect(other.items.contains { $0.id == "sofa-1" })
        try await send(other, over: session, to: model)
        #expect(model.placement?.targets.count == other.items.count)
        #expect(model.placement?.state(of: "sofa-1") == .toPlace)
        #expect(model.placement?.readings.isEmpty == true && model.placement?.sentBack.isEmpty == true)
        #expect(saved().map(\.itemID) == ["sofa-1"])
        model.placementActivate("rug-1")
        model.placementConfirm(at: now)
        #expect(saved(layout: other.id).map(\.itemID) == ["rug-1"])

        try await send(goodLayout(), over: session, to: model)
        #expect(model.placement?.state(of: "sofa-1") == .placed)
        #expect(model.placement?.state(of: "rug-1") == .toPlace)
    }

    @Test func aFailedSaveSaysSoAndKeepsTheMode() async throws {
        let (model, _) = try await placing()
        try FileManager.default.removeItem(at: rig.supportFolder)
        try Data("not a folder".utf8).write(to: rig.supportFolder)
        try placeSofa(model)
        #expect(model.placementProblem == PlacementText.notSaved)
        #expect(model.placement?.placedCount == 1)

        // The next change saves every record.
        try FileManager.default.removeItem(at: rig.supportFolder)
        model.placementActivate("rug-1")
        model.placementConfirm(at: now)
        #expect(model.placementProblem == nil)
        #expect(saved().map(\.itemID) == ["rug-1", "sofa-1"])
    }

    /// Records a save lost are tried once more before their session goes, and never dropped without a word.
    @Test func unsavedRecordsAreTriedAgainBeforeTheirSessionGoes() async throws {
        let (model, session) = try await placing()
        let folder = rig.supportFolder
        func block() throws {
            try? FileManager.default.removeItem(at: folder)
            try Data("not a folder".utf8).write(to: folder)
        }
        try block()
        try placeSofa(model)
        #expect(model.placementProblem == PlacementText.notSaved)
        try FileManager.default.removeItem(at: folder)
        let other = try goodLayout("no-lamps")
        try await send(other, over: session, to: model)
        #expect(model.placementProblem == nil)
        #expect(saved().map(\.itemID) == ["sofa-1"] && saved(layout: other.id).isEmpty)

        try block()
        model.placementActivate("rug-1")
        model.placementConfirm(at: now)
        model.stopPlacing()
        #expect(model.placement == nil && model.placementProblem == PlacementText.notSaved)
        try FileManager.default.removeItem(at: folder)
        model.startPlacing()
        #expect(model.placementProblem == nil)
        model.placementActivate("rug-1")
        try block()
        model.placementConfirm(at: now)
        try FileManager.default.removeItem(at: folder)
        model.stopPlacing()
        #expect(model.placementProblem == nil)
        #expect(saved(layout: other.id).map(\.itemID) == ["rug-1"])
    }

    // MARK: Aligned again

    /// A new anchor moves the room's frame, so every pose measured under the old one says nothing now.
    @Test func aRoomAlignedAgainSendsItsMeasuredPiecesBack() async throws {
        let (model, _) = try await placing()
        try placeSofa(model)
        model.placementActivate("rug-1")
        model.placementConfirm(at: now)
        model.placementActivate("coffee-table-1")
        try measureActive(model, offset: Vec2(x: 0.3, z: 0))
        model.placementConfirm(at: now)
        model.placementActivate("armchair-1")
        model.placementSkip(at: now)
        let all = ["armchair-1", "coffee-table-1", "rug-1", "sofa-1"]
        #expect(saved().map(\.itemID) == all)

        model.realign()
        try await anchor(model)
        // Stopped and started again with nothing changed, it says the same.
        for _ in 0..<2 {
            model.startPlacing()
            #expect(model.placement?.state(of: "sofa-1") == .toPlace && model.placement?.sentBack.isEmpty == true)
            #expect(model.placement?.readings.isEmpty == true)
            #expect(model.placement?.state(of: "rug-1") == .placed)
            #expect(model.placement?.state(of: "coffee-table-1") == .placed)
            #expect(model.placement?.state(of: "armchair-1") == .skipped)
            model.placementActivate("sofa-1")
            #expect(model.placementGuidance(facingWorld: nil, now: now)?.notes == [PlacementText.alignedAgain])
            #expect(saved().map(\.itemID) == all)
            model.stopPlacing()
        }

        model.startPlacing()
        model.placementActivate("sofa-1")
        try measureActive(model)
        #expect(model.placementGuidance(facingWorld: nil, now: now)?.notes == [])
        model.placementConfirm(at: now)
        model.stopPlacing()
        // Saved under the new anchor, with no pose of the old frame left to come back.
        let memory = PlacementMemory(folder: rig.supportFolder)
        #expect(memory.anchorID(forRoom: "living-rect", layout: "living-rect-good") == model.rememberedAnchorID)
        model.startPlacing()
        #expect(model.placement?.state(of: "sofa-1") == .placed)
        #expect(model.placement.map { Set($0.readings.keys) } == ["sofa-1"])
        #expect(model.placement?.state(of: "coffee-table-1") == .placed)
    }

    @Test func recordsSavedLateAreStillTheOldAnchors() async throws {
        let (model, _) = try await placing()
        let folder = rig.supportFolder
        try FileManager.default.removeItem(at: folder)
        try Data("not a folder".utf8).write(to: folder)
        try placeSofa(model)
        #expect(model.placementProblem == PlacementText.notSaved)
        try FileManager.default.removeItem(at: folder)
        // Ending the mode tries the save again.
        model.realign()
        #expect(saved().map(\.itemID) == ["sofa-1"])
        try await anchor(model)
        model.startPlacing()
        #expect(model.placement?.state(of: "sofa-1") == .toPlace)
    }

    @Test func recordsWithNoAnchorNamedAreKept() async throws {
        let (model, _) = try await placing()
        try placeSofa(model)
        let records = saved()
        model.realign()
        try PlacementMemory(folder: rig.supportFolder).save(
            records, forRoom: "living-rect", layout: "living-rect-good", at: now)
        try await anchor(model)
        model.startPlacing()
        #expect(model.placement?.state(of: "sofa-1") == .placed)
    }

    // MARK: Ending

    @Test func alignAgainEndsPlacingAndKeepsTheRecords() async throws {
        let (model, _) = try await placing()
        try placeSofa(model)
        model.realign()
        #expect(model.placement == nil && !model.canPlacePieces)
        #expect(saved().map(\.itemID) == ["sofa-1"])
    }

    @Test func aSceneOfAnotherRoomEndsPlacing() async throws {
        let (model, session) = try await placing()
        try placeSofa(model)
        try await send(
            visionFixtures.layout(room: "bedroom-rect", variant: "good"), room: "bedroom-rect", over: session,
            to: model)
        #expect(model.placement == nil && !model.canPlacePieces)
        #expect(model.anchorFloorHeight == nil)
        #expect(saved().map(\.itemID) == ["sofa-1"])
    }

    @Test func adjustEndsPlacingAndKeepsTheRecords() async throws {
        let (model, _) = try await placing()
        try placeSofa(model)
        model.alignment.anchorTracked(false)
        #expect(model.placement != nil)
        model.alignment.anchorTracked(true)
        model.alignment.adjust(from: AlignmentSessionTests.truth)
        #expect(model.placement == nil)
        model.alignment.accept()
        model.startPlacing()
        #expect(model.placement?.state(of: "sofa-1") == .placed)
    }

    // MARK: Wall art

    /// Wall art with a picture arrives naming its piece and with no model (decision 1194).
    @Test func wallArtWithNoModelIsMeasuredByItsCorners() async throws {
        var layout = try goodLayout()
        layout.items.append(
            placementItem(
                "wall-art-1", .wallArt, width: 0.9, depth: 0.03, height: 0.6, x: 1.8, z: 4.865, yaw: 180,
                elevation: 1.3, mount: .wall, pieceID: "made-up-art"))
        let sofa = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[sofa].pieceID = "made-up-sofa"
        let file = rig.work.appending(path: "sofa.usdz")
        try Data(repeating: 7, count: 2_048).write(to: file)
        let (model, _) = try await placing(layout, pieceModels: ["made-up-sofa": file], at: Self.turned)

        model.placementActivate("sofa-1")
        #expect(model.placementGhosts.first { $0.itemID == "sofa-1" }?.model != nil)
        model.placementActivate("wall-art-1")
        let ghost = try #require(model.placementGhosts.first { $0.itemID == "wall-art-1" })
        #expect(ghost.placementClass == .wall && ghost.strength == .active && ghost.model == nil)
        #expect(ghost.marks.count == 2)
        try measureActive(model)
        #expect(model.placement?.isMeasuring == false)
        let pose = try #require(model.placement?.readings["wall-art-1"]).geometry.pose
        #expect(abs(pose.center.x - 1.8) < 1e-9 && abs((pose.elevation ?? 0) - 1.3) < 1e-9)
        #expect(model.placement?.grades["wall-art-1"] == .placed)
        model.placementConfirm(at: now)
        #expect(saved().map(\.itemID) == ["wall-art-1"])
    }
}
