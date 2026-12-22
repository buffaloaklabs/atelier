import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// The placement mode's state: readings, grades, records and their hold against edits (decisions 1300 and 1301).
struct PlacementSessionTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    // MARK: Helpers

    private func goodRoomAndLayout() throws -> (Room, Layout) {
        let room = try visionFixtures.room("living-rect").validated()
        return (room, try visionFixtures.layout(room: "living-rect", variant: "good"))
    }

    private func goodSession(records: [PlacementRecord] = []) throws -> PlacementSession {
        let (room, layout) = try goodRoomAndLayout()
        return PlacementSession(layout: layout, room: room, snaps: [], records: records)
    }

    private func bedroomSession() throws -> PlacementSession {
        let room = try visionFixtures.room("bedroom-rect").validated()
        let layout = try visionFixtures.layout(room: "bedroom-rect", variant: "good")
        return PlacementSession(layout: layout, room: room, snaps: [], records: [])
    }

    /// Makes `itemID` active, measures, and pinches the points its method takes on its ghost moved by `offset`.
    private func read(_ session: inout PlacementSession, _ itemID: String, offset: Vec2 = .zero) throws {
        session.activate(itemID)
        session.measure()
        let target = try #require(session.target(itemID))
        var pose = target.pose
        pose.center = pose.center + offset
        try pinch(&session, pose: pose, of: target)
    }

    /// Pinches the points the active method takes for `pose` of `target`.
    private func pinch(
        _ session: inout PlacementSession, pose: PlacementPose, of target: PlacementTarget, at time: Date? = nil
    ) throws {
        switch session.method {
        case .twoCorners:
            let pair = try #require(session.pair)
            for corner in CornerRegistration.corners(pair, of: pose, size: target.size, fallbackYaw: 0) {
                session.pinched(SIMD3(corner.x, 0.4, corner.z), at: time ?? now)
            }
        case .base, .plumb:
            session.pinched(SIMD3(pose.center.x, 0, pose.center.z), at: time ?? now)
        case .across:
            let half = Vec2(x: target.size.width / 2, z: 0)
            for point in [pose.center - half, pose.center + half] {
                session.pinched(SIMD3(point.x, 0, point.z), at: time ?? now)
            }
        case .diagonal:
            for point in WallRegistration.corners(of: pose, target: target) {
                session.pinched(point, at: time ?? now)
            }
        }
    }

    /// `layout` with `itemID` changed by `change`.
    private func edited(_ layout: Layout, _ itemID: String, _ change: (inout PlacedItem) -> Void) -> Layout {
        var layout = layout
        if let index = layout.items.firstIndex(where: { $0.id == itemID }) { change(&layout.items[index]) }
        return layout
    }

    private func moved(_ layout: Layout, _ itemID: String, by offset: Vec2) -> Layout {
        edited(layout, itemID) { $0.position = $0.position + offset }
    }

    // MARK: Start

    @Test func theCeilingLightIsActiveFirst() throws {
        let session = try goodSession()
        #expect(session.activeItemID == "ceiling-light-1")
        #expect(session.method == .plumb && session.pair == nil)
        #expect(!session.isMeasuring && session.placedCount == 0)
        #expect(session.targets.first?.itemID == "ceiling-light-1")
        #expect(session.state(of: "sofa-1") == .toPlace)
    }

    @Test func recordsForItemsTheLayoutLacksAreDropped() throws {
        let (room, layout) = try goodRoomAndLayout()
        let sofa = try #require(layout.items.first { $0.id == "sofa-1" })
        let records = ["gone-1", "sofa-1"].map { id in
            PlacementRecord(
                itemID: id, status: .placed, confirmedBy: .owner, measured: nil, source: .none, precision: 0,
                at: now, designed: PlacementPose(item: sofa), anyway: true)
        }
        let session = PlacementSession(layout: layout, room: room, snaps: [], records: records)
        #expect(Set(session.records.keys) == ["sofa-1"])
        #expect(session.state(of: "sofa-1") == .placed && session.placedCount == 1)
    }

    @Test func aRecordFromAnEarlierDesignIsHeldOnStart() throws {
        let (room, layout) = try goodRoomAndLayout()
        let sofa = try #require(layout.items.first { $0.id == "sofa-1" })
        var earlier = PlacementPose(item: sofa)
        earlier.center = earlier.center - Vec2(x: 0.254, z: 0)
        let record = PlacementRecord(
            itemID: "sofa-1", status: .placed, confirmedBy: .owner, measured: earlier, source: .touch,
            precision: PlacementConstants.touchPrecision, at: now, designed: earlier, anyway: false)
        let session = PlacementSession(layout: layout, room: room, snaps: [], records: [record])
        #expect(session.records["sofa-1"] == nil && session.sentBack == ["sofa-1"])
        #expect(session.readings["sofa-1"]?.geometry.pose == earlier)
        #expect(abs((session.error(for: "sofa-1")?.distance ?? 0) - 0.254) < 1e-9)
    }

    // MARK: Readings

    @Test func pinchesOutsideMeasuringAreIgnored() throws {
        var session = try goodSession()
        session.pinched(SIMD3(2.135, 0, 2.44), at: now)
        #expect(session.pinches.isEmpty && session.readings.isEmpty)
        session.measure()
        session.cancelMeasuring()
        session.pinched(SIMD3(2.135, 0, 2.44), at: now)
        #expect(session.pinches.isEmpty && session.readings.isEmpty && !session.isMeasuring)
    }

    @Test func activatingWhileMeasuringIsIgnored() throws {
        var session = try goodSession()
        session.activate("sofa-1")
        session.measure()
        session.activate("armchair-1")
        #expect(session.activeItemID == "sofa-1" && session.isMeasuring)
        session.cancelMeasuring()
        session.activate("armchair-1")
        #expect(session.activeItemID == "armchair-1")
    }

    @Test func confirmingWithinToleranceRecordsAnOwnerPlacement() throws {
        var session = try goodSession()
        session.activate("sofa-1")
        session.measure()
        let target = try #require(session.target("sofa-1"))
        let pair = try #require(session.pair)
        for corner in CornerRegistration.corners(pair, of: target.pose, size: target.size, fallbackYaw: 0) {
            session.pinched(SIMD3(corner.x, 0.4, corner.z), at: now)
        }
        #expect(session.grades["sofa-1"] == .placed && !session.isMeasuring)
        session.confirm(at: now)
        let record = try #require(session.records["sofa-1"])
        #expect(record.status == .placed && record.confirmedBy == .owner && record.source == .touch)
        #expect(record.precision == 0.02 && !record.anyway && record.designed == target.designed)
        #expect(session.activeItemID != "sofa-1")
    }

    @Test func confirmingWithoutAReadingIsPlacedAnyway() throws {
        var session = try goodSession()
        session.activate("armchair-1")
        session.confirm(at: now)
        let record = try #require(session.records["armchair-1"])
        #expect(record.status == .placed && record.source == PlacementRecord.Source.none && record.precision == 0)
        #expect(record.anyway && record.measured == nil && record.at == now)
        #expect(session.state(of: "armchair-1") == .placed && session.placedCount == 1)
    }

    @Test func confirmingOutsideToleranceIsPlacedAnyway() throws {
        var session = try goodSession()
        try read(&session, "sofa-1", offset: Vec2(x: 0.3, z: 0))
        #expect(session.grades["sofa-1"] == .far)
        session.confirm(at: now)
        let record = try #require(session.records["sofa-1"])
        #expect(record.anyway && record.source == .touch && record.measured != nil)
        #expect(session.state(of: "sofa-1") == .placed)
    }

    @Test func confirmingWithNoActivePieceDoesNothing() throws {
        var session = try goodSession()
        for _ in 0..<20 where session.activeItemID != nil { session.skip(at: now) }
        let records = session.records
        session.confirm(at: now)
        session.skip(at: now)
        #expect(session.records == records && session.activeItemID == nil)
    }

    @Test func unplaceReturnsThePieceWithItsReading() throws {
        var session = try goodSession()
        try read(&session, "sofa-1")
        session.confirm(at: now)
        let reading = try #require(session.readings["sofa-1"])
        session.unplace("sofa-1")
        #expect(session.records["sofa-1"] == nil && session.state(of: "sofa-1") == .toPlace)
        #expect(session.activeItemID == "sofa-1" && session.readings["sofa-1"] == reading)
        #expect(session.grades["sofa-1"] == .placed)
    }

    @Test func skippedPiecesAreNotActiveAgain() throws {
        var session = try goodSession()
        #expect(session.activeItemID == "ceiling-light-1")
        session.skip(at: now)
        let record = try #require(session.records["ceiling-light-1"])
        #expect(record.status == .skipped && record.confirmedBy == .owner)
        #expect(session.state(of: "ceiling-light-1") == .skipped)
        var actives: [String] = []
        while let active = session.activeItemID, actives.count < 20 {
            actives.append(active)
            session.confirm(at: now)
        }
        #expect(!actives.contains("ceiling-light-1"))
        #expect(actives == Array(session.targets.map(\.itemID).dropFirst()))
        #expect(session.activeItemID == nil && session.placedCount == 12)
    }

    @Test func aLampTakesOnePinch() throws {
        var session = try goodSession()
        session.activate("floor-lamp-1")
        #expect(session.method == .base && session.pair == nil)
        session.measure()
        session.pinched(SIMD3(0.275, 0.1, 0.275), at: now)
        let reading = try #require(session.readings["floor-lamp-1"])
        #expect(reading.method == .base && reading.geometry.pose.yawDegrees == nil && reading.at == now)
        #expect(session.grades["floor-lamp-1"] == .placed && !session.isMeasuring)
    }

    @Test func aCeilingLightTakesOneFloorPinch() throws {
        var session = try goodSession()
        session.measure()
        session.pinched(SIMD3(2.335, 0, 2.44), at: now)
        let error = try #require(session.error(for: "ceiling-light-1"))
        #expect(abs(error.distance - 0.2) < 1e-9 && error.turnDegrees == nil)
        #expect(session.grades["ceiling-light-1"] == .far)
        session.measure()
        session.pinched(SIMD3(2.135, 0, 2.44), at: now)
        #expect(session.grades["ceiling-light-1"] == .placed)
    }

    @Test func aRoundPieceMayTakeTwoPinchesAcross() throws {
        let room = try placementRoom()
        let layout = try placementLayout([
            placementItem("table-1", .sideTable, width: 0.6, depth: 0.6, x: 2, z: 2),
            placementItem("sofa-1", .sofa, width: 2.0, depth: 0.9, x: 2, z: 4),
        ])
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        session.activate("sofa-1")
        session.setRound(true)
        #expect(session.method == .twoCorners && session.pair != nil)
        session.activate("table-1")
        #expect(session.method == .twoCorners)
        session.setRound(true)
        #expect(session.method == .across && session.pair == nil)
        try read(&session, "table-1", offset: Vec2(x: 0.03, z: 0))
        #expect(session.readings["table-1"]?.method == .across && session.grades["table-1"] == .placed)
        session.setRound(false)
        #expect(session.method == .twoCorners && session.pair != nil)
    }

    @Test func aWallPieceReadsRiseAndTilt() throws {
        var session = try bedroomSession()
        session.activate("art-1")
        #expect(session.method == .diagonal && session.pair == nil)
        session.measure()
        session.pinched(SIMD3(0, 1.9, 2.73), at: now)
        session.pinched(SIMD3(0, 1.3, 1.53), at: now)
        let level = try #require(session.error(for: "art-1"))
        #expect(level.distance < 1e-9 && abs(level.rise ?? 1) < 1e-9 && abs(level.tiltDegrees ?? 1) < 1e-9)
        #expect(session.grades["art-1"] == .placed)

        session.measure()
        session.pinched(SIMD3(0, 1.8238, 2.6792), at: now)
        session.pinched(SIMD3(0, 1.2238, 1.4792), at: now)
        let target = try #require(session.target("art-1"))
        let error = try #require(session.error(for: "art-1"))
        #expect(abs((error.rise ?? .nan) - 0.0762) < 1e-9)
        #expect(abs(error.slide.dot(WallPieceFace(target: target).viewerRight) + 0.0508) < 1e-9)
        #expect(session.grades["art-1"] == .near)
    }

    @Test func aWallPiecesSlideIsAlongItsWall() throws {
        var session = try bedroomSession()
        session.activate("art-1")
        session.measure()
        // 0.2 m out from the wall, still within a foot of it: the slide along the wall stays zero.
        session.pinched(SIMD3(0.2, 1.9, 2.73), at: now)
        session.pinched(SIMD3(0.2, 1.3, 1.53), at: now)
        let error = try #require(session.error(for: "art-1"))
        #expect(error.distance < 1e-9 && session.grades["art-1"] == .placed)
    }

    @Test func aSmallFramesTiltNeverGradesIt() throws {
        var session = try bedroomSession()
        session.activate("art-1")
        session.measure()
        let target = try #require(session.target("art-1"))
        var tilted = target.pose
        tilted.tiltDegrees = 3
        try pinch(&session, pose: tilted, of: target)
        let reading = try #require(session.readings["art-1"])
        #expect((reading.geometry.tiltPrecisionDegrees ?? 0) > PlacementConstants.placedTiltDegrees)
        #expect(abs((session.error(for: "art-1")?.tiltDegrees ?? 0) + 3) < 1e-9)
        #expect(session.grades["art-1"] == .placed)
    }

    @Test func aPinchOffTheWallIsRefusedAndMeasuringGoesOn() throws {
        var session = try bedroomSession()
        session.activate("art-1")
        session.measure()
        session.pinched(SIMD3(0.42, 1.9, 2.73), at: now)
        #expect(session.pinches.count == 1 && session.touchError == nil)
        session.pinched(SIMD3(0.02, 1.3, 1.53), at: now)
        #expect(session.touchError == .offTheWall && session.pinches.isEmpty && session.isMeasuring)
        #expect(session.readings["art-1"] == nil)
        session.pinched(SIMD3(0, 1.9, 2.73), at: now)
        session.pinched(SIMD3(0, 1.3, 1.53), at: now)
        #expect(session.touchError == nil && !session.isMeasuring && session.grades["art-1"] == .placed)
    }

    @Test func measuringClearsTheLastRefusal() throws {
        var session = try bedroomSession()
        session.activate("art-1")
        session.measure()
        session.pinched(SIMD3(0.42, 1.9, 2.73), at: now)
        session.pinched(SIMD3(0.02, 1.3, 1.53), at: now)
        session.pinched(SIMD3(0, 1.9, 2.73), at: now)
        session.cancelMeasuring()
        #expect(session.pinches.isEmpty && !session.isMeasuring)
        session.measure()
        #expect(session.touchError == nil && session.pinches.isEmpty && session.isMeasuring)
    }

    // MARK: Checking a placed piece again

    @Test func checkingAPlacedPieceWithinTheLeaveToleranceRefreshesItsRecord() throws {
        var session = try goodSession()
        try read(&session, "sofa-1")
        session.confirm(at: now)
        let first = try #require(session.records["sofa-1"])
        session.activate("sofa-1")
        session.measure()
        let target = try #require(session.target("sofa-1"))
        var pose = target.pose
        // 2½″: past the placed tolerance, inside the leave one.
        pose.center = pose.center + Vec2(x: 0.0635, z: 0)
        let later = now.addingTimeInterval(60)
        try pinch(&session, pose: pose, of: target, at: later)
        let record = try #require(session.records["sofa-1"])
        #expect(record.measured == session.readings["sofa-1"]?.geometry.pose && record.measured != first.measured)
        #expect(record.at == later && record.status == .placed && !record.anyway)
        #expect(record.designed == first.designed && record.source == .touch)
        #expect(session.grades["sofa-1"] == .placed && session.activeItemID == "sofa-1")
    }

    @Test func checkingAPlacedPiecePastTheLeaveToleranceTakesItsRecordBack() throws {
        var session = try goodSession()
        try read(&session, "sofa-1")
        session.confirm(at: now)
        // 3½″.
        try read(&session, "sofa-1", offset: Vec2(x: 0.0889, z: 0))
        #expect(session.records["sofa-1"] == nil && session.state(of: "sofa-1") == .toPlace)
        #expect(session.activeItemID == "sofa-1" && session.readings["sofa-1"] != nil)
        #expect(session.grades["sofa-1"] == .near && session.sentBack.isEmpty)
    }

    @Test func checkingAPiecePlacedAnywayLeavesItsRecord() throws {
        var session = try goodSession()
        session.activate("sofa-1")
        session.confirm(at: now)
        let record = try #require(session.records["sofa-1"])
        for offset in [0.4, 0] {
            try read(&session, "sofa-1", offset: Vec2(x: offset, z: 0))
            #expect(session.records["sofa-1"] == record && session.readings["sofa-1"] != nil)
        }
    }

    // MARK: Twins

    @Test func aTwinReadingGoesToTheNearerTarget() throws {
        let room = try placementRoom()
        let layout = try placementLayout([
            placementItem("chair-a", .armchair, width: 0.7, depth: 0.6, x: 1.2, z: 1.5),
            placementItem("chair-b", .armchair, width: 0.7, depth: 0.6, x: 3.0, z: 3.0, yaw: 90),
        ])
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        #expect(session.activeItemID == "chair-a")
        session.measure()
        let other = try #require(session.target("chair-b"))
        try pinch(&session, pose: other.pose, of: other)
        #expect(session.readings["chair-a"] == nil && session.readings["chair-b"] != nil)
        #expect(session.activeItemID == "chair-b" && session.grades["chair-b"] == .placed)
        #expect(session.grades["chair-a"] == nil)

        // The second chair, read where the first one goes, goes there; the first reading stays.
        session.activate("chair-a")
        session.measure()
        let first = try #require(session.target("chair-a"))
        try pinch(&session, pose: first.pose, of: first)
        #expect(session.readings["chair-a"] != nil && session.readings["chair-b"] != nil)
        #expect(session.grades["chair-a"] == .placed && session.grades["chair-b"] == .placed)
        #expect(session.activeItemID == "chair-a")
    }

    @Test func framesHungOneAboveTheOtherAreToldApartByHeight() throws {
        let room = try placementRoom()
        let layout = try placementLayout([
            placementItem(
                "art-low", .wallArt, width: 0.6, depth: 0.03, height: 0.4, x: 2, z: 0.015, elevation: 1, mount: .wall),
            placementItem(
                "art-high", .wallArt, width: 0.6, depth: 0.03, height: 0.4, x: 2, z: 0.015, elevation: 1.6,
                mount: .wall),
        ])
        for (active, pinchedAt) in [("art-high", "art-high"), ("art-low", "art-high"), ("art-high", "art-low")] {
            var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
            session.activate(active)
            session.measure()
            let target = try #require(session.target(pinchedAt))
            try pinch(&session, pose: target.pose, of: target)
            #expect(session.activeItemID == pinchedAt && Set(session.readings.keys) == [pinchedAt])
            #expect(session.grades == [pinchedAt: .placed])
        }
    }

    @Test func aPlacedTwinKeepsItsReadingAndComesOutOfTheAssignment() throws {
        let layout = try placementLayout([
            placementItem("chair-a", .armchair, width: 0.7, depth: 0.6, x: 1.2, z: 1.5),
            placementItem("chair-b", .armchair, width: 0.7, depth: 0.6, x: 3.0, z: 3.0, yaw: 90),
        ])
        var session = PlacementSession(layout: layout, room: try placementRoom(), snaps: [], records: [])
        session.measure()
        let other = try #require(session.target("chair-b"))
        try pinch(&session, pose: other.pose, of: other)
        session.confirm(at: now)
        // The twin still to place comes next, though it is earlier in the order.
        #expect(session.activeItemID == "chair-a")
        let placed = session.readings["chair-b"]
        session.measure()
        try pinch(&session, pose: other.pose, of: other)
        #expect(session.activeItemID == "chair-a" && session.grades["chair-a"] == .far)
        #expect(session.readings["chair-b"] == placed && session.state(of: "chair-b") == .placed)
    }

    @Test func aSecondReadingOfOnePieceReplacesTheFirstWhereverItLands() throws {
        let layout = try placementLayout([
            placementItem("chair-a", .armchair, width: 0.7, depth: 0.6, x: 1.2, z: 1.5),
            placementItem("chair-b", .armchair, width: 0.7, depth: 0.6, x: 3.0, z: 3.0, yaw: 90),
        ])
        var session = PlacementSession(layout: layout, room: try placementRoom(), snaps: [], records: [])
        try read(&session, "chair-a")
        #expect(session.grades == ["chair-a": .placed])
        // Read again a little farther off, it stays on its target, and placed by the leave tolerance.
        try read(&session, "chair-a", offset: Vec2(x: 0.06, z: 0))
        #expect(session.activeItemID == "chair-a" && session.grades == ["chair-a": .placed])
        // Read again at its twin's place, it is there and nowhere else.
        session.measure()
        let other = try #require(session.target("chair-b"))
        try pinch(&session, pose: other.pose, of: other)
        #expect(Set(session.readings.keys) == ["chair-b"] && session.grades["chair-a"] == nil)
        #expect(session.activeItemID == "chair-b" && session.grades["chair-b"] == .placed)
    }

    // MARK: Held against edits

    /// wall-6 and wall-4 of `living-l-shaped` both face +z, 2 m apart, and meet end to end in x at 3.5.
    @Test func aWallPieceMovedToAnotherWallFacingTheSameWayIsSentBack() throws {
        let room = try visionFixtures.room("living-l-shaped").validated()
        var layout = try placementLayout([
            placementItem(
                "art-1", .wallArt, width: 0.6, depth: 0.03, height: 0.4, x: 3.47, z: 0.015, elevation: 1.4,
                mount: .wall)
        ])
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        #expect(session.target("art-1")?.wallID == "wall-6")
        try read(&session, "art-1")
        session.confirm(at: now)
        let record = try #require(session.records["art-1"])
        #expect(!record.anyway)
        // The walls seen moving as far as they may, both ways, leaves it placed.
        for slide in [WallSnap.maximumDistance, -WallSnap.maximumDistance] {
            session.update(
                layout: layout, room: room, snaps: [SnappedWall(wallID: "wall-6", slide: slide, snapped: true)])
            #expect(session.state(of: "art-1") == .placed && session.grades["art-1"] == .placed)
        }
        layout.items[0].position = Vec2(x: 3.53, z: 2.015)
        session.update(layout: layout, room: room, snaps: [])
        #expect(session.target("art-1")?.wallID == "wall-4")
        #expect(session.state(of: "art-1") == .toPlace && session.sentBack == ["art-1"])
        #expect(session.readings["art-1"] != nil && session.grades["art-1"] == .far)
        // The same on a launch after the edit.
        let relaunched = PlacementSession(layout: layout, room: room, snaps: [], records: [record])
        #expect(relaunched.sentBack == ["art-1"] && relaunched.grades["art-1"] == .far)
    }

    @Test func aPieceSentBackKeepsAReadingTakenSinceItsRecord() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        // Placed anyway: a reading taken since leaves such a record as it is.
        session.activate("sofa-1")
        session.confirm(at: now)
        session.activate("sofa-1")
        session.measure()
        let target = try #require(session.target("sofa-1"))
        var pose = target.pose
        pose.center = pose.center + Vec2(x: 0.4, z: 0)
        try pinch(&session, pose: pose, of: target, at: now.addingTimeInterval(60))
        let newer = try #require(session.readings["sofa-1"])
        session.update(layout: moved(layout, "sofa-1", by: Vec2(x: 0.254, z: 0)), room: room, snaps: [])
        #expect(session.sentBack == ["sofa-1"] && session.readings["sofa-1"] == newer)
        #expect(abs((session.error(for: "sofa-1")?.distance ?? 0) - 0.146) < 1e-9)
    }

    @Test func anEditKeepsAPinchUnlessTheCornersToPinchChange() throws {
        let room = try placementRoom()
        func layout(shelfZ: Double) throws -> Layout {
            try placementLayout([
                placementItem("sofa-1", .sofa, width: 2, depth: 0.9, x: 2.135, z: 2.4),
                placementItem("shelf-1", .bookshelf, width: 2, depth: 0.3, x: 2.135, z: shelfZ),
            ])
        }
        var session = PlacementSession(layout: try layout(shelfZ: 4.6), room: room, snaps: [], records: [])
        session.activate("sofa-1")
        session.measure()
        #expect(session.pair == CornerPair(first: 0, second: 1))
        let point = SIMD3(1.135, 0.4, 2.85)
        session.pinched(point, at: now)
        session.update(layout: try layout(shelfZ: 4.5), room: room, snaps: [])
        #expect(session.pair == CornerPair(first: 0, second: 1))
        #expect(session.pinches == [point] && session.isMeasuring)
        // The shelf now stands against the sofa's front, so its back corners are asked for.
        session.update(layout: try layout(shelfZ: 3.1), room: room, snaps: [])
        #expect(session.pair == CornerPair(first: 2, second: 3))
        #expect(session.pinches.isEmpty && session.isMeasuring && session.activeItemID == "sofa-1")
    }

    @Test func aRelaunchedRecordGivesItsReadingBack() throws {
        var session = try goodSession()
        try read(&session, "sofa-1", offset: Vec2(x: 0.03, z: 0))
        session.confirm(at: now)
        let pose = try #require(session.readings["sofa-1"]).geometry.pose
        var relaunched = try goodSession(records: Array(session.records.values))
        #expect(relaunched.records == session.records && relaunched.grades["sofa-1"] == .placed)
        relaunched.unplace("sofa-1")
        #expect(relaunched.readings["sofa-1"]?.geometry.pose == pose && relaunched.activeItemID == "sofa-1")
    }

    @Test func aPlacedPieceTheOwnerChoseStaysActiveUntilTheDesignChanges() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        session.activate("sofa-1")
        session.confirm(at: now)
        session.activate("sofa-1")
        let wallID = try #require(session.target("sofa-1")?.wallID)
        session.update(
            layout: layout, room: room, snaps: [SnappedWall(wallID: wallID, slide: 0.05, snapped: true)])
        #expect(session.activeItemID == "sofa-1")
        session.update(layout: moved(layout, "coffee-table-1", by: Vec2(x: 0.1, z: 0)), room: room, snaps: [])
        #expect(session.activeItemID == "ceiling-light-1" && session.state(of: "sofa-1") == .placed)
    }

    @Test func anEditThatMovesAPlacedItemSendsItBack() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.confirm(at: now)
        let reading = try #require(session.readings["sofa-1"])
        session.update(layout: moved(layout, "sofa-1", by: Vec2(x: 0.254, z: 0)), room: room, snaps: [])
        #expect(session.state(of: "sofa-1") == .toPlace && session.sentBack == ["sofa-1"])
        #expect(session.readings["sofa-1"]?.geometry.pose == reading.geometry.pose)
        #expect(abs((session.error(for: "sofa-1")?.distance ?? 0) - 0.254) < 1e-9)
        #expect(session.grades["sofa-1"] == .far)
    }

    @Test func anEditWithinToleranceKeepsThePlacement() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.confirm(at: now)
        let edited = moved(layout, "sofa-1", by: Vec2(x: 0.02, z: 0))
        session.update(layout: edited, room: room, snaps: [])
        let record = try #require(session.records["sofa-1"])
        #expect(record.status == .placed && session.sentBack.isEmpty)
        #expect(record.designed == session.target("sofa-1")?.designed)
        #expect(abs(record.designed.center.x - 1.82) < 1e-9)
    }

    @Test func anEditElsewhereKeepsEveryRecord() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.confirm(at: now)
        session.activate("armchair-1")
        session.confirm(at: now)
        let records = session.records
        session.update(layout: moved(layout, "coffee-table-1", by: Vec2(x: 0.5, z: 0)), room: room, snaps: [])
        #expect(session.records == records && session.sentBack.isEmpty)
    }

    @Test func aPlacedAnywayPieceGoesBackOnlyWhenItsDesignMoves() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        session.activate("armchair-1")
        session.confirm(at: now)
        // 5 cm is inside the 3″ leave tolerance, so the record stays, held against the pose it was confirmed at.
        session.update(layout: moved(layout, "armchair-1", by: Vec2(x: 0, z: -0.05)), room: room, snaps: [])
        #expect(session.state(of: "armchair-1") == .placed)
        // Another 5 cm makes 10 cm from where it was confirmed: past the leave tolerance.
        session.update(layout: moved(layout, "armchair-1", by: Vec2(x: 0, z: -0.1)), room: room, snaps: [])
        #expect(session.state(of: "armchair-1") == .toPlace && session.sentBack == ["armchair-1"])
        #expect(session.readings["armchair-1"] == nil)
    }

    @Test func aSkippedPieceStaysSkipped() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        session.skip(at: now)
        session.update(layout: moved(layout, "ceiling-light-1", by: Vec2(x: 1, z: 0)), room: room, snaps: [])
        #expect(session.state(of: "ceiling-light-1") == .skipped && session.sentBack.isEmpty)
    }

    @Test func aWallSnapAloneNeverUnplaces() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.confirm(at: now)
        let wallID = try #require(session.target("sofa-1")?.wallID)
        session.update(
            layout: layout, room: room, snaps: [SnappedWall(wallID: wallID, slide: 0.3, snapped: true)])
        #expect(session.state(of: "sofa-1") == .placed && session.sentBack.isEmpty)
        #expect(session.grades["sofa-1"] == .far)
    }

    @Test func anEditThatRemovesTheActiveItemMovesOn() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.measure()
        var edited = layout
        edited.items.removeAll { $0.id == "sofa-1" }
        session.update(layout: edited, room: room, snaps: [])
        #expect(session.target("sofa-1") == nil && session.readings["sofa-1"] == nil)
        #expect(session.grades["sofa-1"] == nil && !session.isMeasuring)
        let active = try #require(session.activeItemID)
        #expect(active != "sofa-1" && session.state(of: active) == .toPlace)
    }

    @Test func anEditThatPlacesNothingKeepsTheActivePiece() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        session.activate("sofa-1")
        session.measure()
        session.update(layout: moved(layout, "coffee-table-1", by: Vec2(x: 0.1, z: 0)), room: room, snaps: [])
        #expect(session.activeItemID == "sofa-1" && session.isMeasuring)
    }

    @Test func aResizedItemsReadingIsDropped() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "sofa-1")
        session.confirm(at: now)
        try read(&session, "armchair-1")
        let resized = edited(layout, "sofa-1") { $0.size.width = 2.3 }
        session.update(layout: resized, room: room, snaps: [])
        #expect(session.readings["sofa-1"] == nil && session.grades["sofa-1"] == nil)
        #expect(session.records["sofa-1"] == nil && session.state(of: "sofa-1") == .toPlace)
        #expect(session.readings["armchair-1"] != nil)
        // Within the size tolerance, the reading stays.
        session.update(layout: edited(layout, "armchair-1") { $0.size.width += 0.0005 }, room: room, snaps: [])
        #expect(session.readings["armchair-1"] != nil)
    }

    @Test func aRemountedItemStartsOver() throws {
        let (room, layout) = try goodRoomAndLayout()
        var session = PlacementSession(layout: layout, room: room, snaps: [], records: [])
        try read(&session, "bookshelf-1")
        session.confirm(at: now)
        let remounted = edited(layout, "bookshelf-1") {
            $0.mount = .wall
            $0.elevation = 0.5
        }
        session.update(layout: remounted, room: room, snaps: [])
        #expect(session.target("bookshelf-1")?.placementClass == .wall)
        #expect(session.readings["bookshelf-1"] == nil && session.grades["bookshelf-1"] == nil)
        #expect(session.records["bookshelf-1"] == nil && session.state(of: "bookshelf-1") == .toPlace)
    }
}
