import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// The placement guide's ghosts, guidance and rows (decision 1302).
struct PlacementGuidanceTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    /// Up the page.
    private let facing = Vec2(x: 0, z: -1)

    // MARK: Helpers

    private func inches(_ count: Double) -> Double { count * Length.metersPerInch }

    private func session(_ items: [PlacedItem], active: String? = nil) throws -> PlacementSession {
        var session = PlacementSession(
            layout: try placementLayout(items), room: try placementRoom(), snaps: [], records: [])
        if let active { session.activate(active) }
        return session
    }

    private func goodSession() throws -> PlacementSession {
        PlacementSession(
            layout: try visionFixtures.layout(room: "living-rect", variant: "good"), room: try placementRoom(),
            snaps: [], records: [])
    }

    private var sofa: PlacedItem {
        placementItem("sofa-1", .sofa, width: 2, depth: 0.9, x: 2, z: 2.4)
    }

    /// Art on wall-1 (x = 0), facing +x, so the viewer's right is −z.
    private func art(
        _ id: String = "art-1", width: Double = 1.2, height: Double = 0.6, z: Double = 2.4
    ) -> PlacedItem {
        placementItem(
            id, .wallArt, width: width, depth: 0.04, height: height, x: 0.02, z: z, yaw: 90, elevation: 1.3,
            mount: .wall)
    }

    /// Measures the active piece where it stands `offset`, `turn`, `rise` and `tilt` away from its ghost.
    private func measure(
        _ session: inout PlacementSession, offset: Vec2 = .zero, turn: Double = 0, rise: Double = 0, tilt: Double = 0
    ) throws {
        let active = try #require(session.activeItemID)
        let target = try #require(session.target(active))
        var pose = target.pose
        pose.center = pose.center + offset
        pose.yawDegrees = pose.yawDegrees.map { $0 + turn }
        session.measure()
        switch session.method {
        case .twoCorners:
            let pair = try #require(session.pair)
            for corner in CornerRegistration.corners(pair, of: pose, size: target.size, fallbackYaw: 0) {
                session.pinched(SIMD3(corner.x, 0.4, corner.z), at: now)
            }
        case .base, .plumb: session.pinched(SIMD3(pose.center.x, 0, pose.center.z), at: now)
        case .across:
            for side in [-0.5, 0.5] {
                session.pinched(SIMD3(pose.center.x + side * target.size.width, 0, pose.center.z), at: now)
            }
        case .diagonal:
            pose.elevation = pose.elevation.map { $0 + rise }
            pose.tiltDegrees = tilt
            for corner in WallRegistration.corners(of: pose, target: target) { session.pinched(corner, at: now) }
        }
        #expect(!session.isMeasuring)
    }

    private func guidance(_ session: PlacementSession, facing: Vec2? = Vec2(x: 0, z: -1)) throws -> PlacementGuidance {
        try #require(PlacementGuidance.make(session, facing: facing, now: now))
    }

    private func ghost(_ session: PlacementSession, _ itemID: String, models: [String: URL] = [:]) throws
        -> PlacementGhost
    {
        try #require(session.ghosts(modelFiles: models).first { $0.itemID == itemID })
    }

    private func distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let d = a - b
        return (d * d).sum().squareRoot()
    }

    // MARK: Before and while measuring

    @Test func anUnmeasuredPieceSaysSo() throws {
        let made = try guidance(try session([sofa]))
        #expect(made.itemID == "sofa-1" && made.name == "sofa-1" && made.grade == nil)
        #expect(made.lines.isEmpty && made.sourceLine == "Not measured" && made.color == .far)
        #expect(made.measuredOutline.isEmpty && made.covered.isEmpty && made.fill == nil)
        #expect(made.arrow == nil && made.arc == nil && !made.offersRound)
        #expect(try made.placementClass == .floor && guidance(session([art()])).placementClass == .wall)
    }

    @Test func noActivePieceHasNoGuidance() throws {
        var session = try session([sofa])
        session.skip(at: now)
        #expect(PlacementGuidance.make(session, facing: facing, now: now) == nil)
    }

    @Test func measuringShowsThePromptAndWhyAPinchWasRefused() throws {
        var session = try session([art()])
        session.measure()
        #expect(try guidance(session).lines == ["Pinch the real piece's top-left corner."])
        session.pinched(SIMD3(0.5, 1.9, 3), at: now)
        #expect(try guidance(session).lines == ["Pinch its bottom-right corner."])
        session.pinched(SIMD3(0, 1.3, 1.8), at: now)
        #expect(
            try guidance(session).lines == [
                "That pinch was off the wall. Pinch the piece's corners.", "Pinch the real piece's top-left corner.",
            ])
    }

    @Test func aPieceWithNoWallIsNotAskedForAnotherPinch() throws {
        let adrift = placementItem(
            "art-1", .wallArt, width: 1.2, depth: 0.04, height: 0.6, x: 2, z: 2.4, yaw: 90, elevation: 1.3,
            mount: .wall)
        var session = try session([adrift])
        session.measure()
        session.pinched(SIMD3(2, 1.9, 3), at: now)
        session.pinched(SIMD3(2, 1.3, 1.8), at: now)
        #expect(try guidance(session).lines == [PlacementText.touchError(.noWall)])
    }

    // MARK: Floor pieces

    @Test func aSofaReadsItsSlideAndTurn() throws {
        var session = try session([sofa])
        try measure(&session, offset: Vec2(x: 0.2, z: 0.1), turn: -10)
        let made = try guidance(session)
        #expect(made.lines == ["Slide 8″ left and 4″ away. Turn 10° counterclockwise."])
        #expect(made.sourceLine == "From your two corners, just now")
        #expect(made.measuredOutline.count == 4 && made.measuredOutline.allSatisfy { $0.y == 0.01 })
        let arc = try #require(made.arc)
        #expect(arc.corner == made.measuredOutline[0] && abs(arc.degrees - 10) < 1e-9 && !arc.onWall)
        #expect(made.covered.count >= 3 && (made.fill ?? 0) > 0.5 && (made.fill ?? 1) < 1)
    }

    @Test func withoutAFacingTheWordsGiveDistanceAlone() throws {
        var session = try session([sofa])
        try measure(&session, offset: Vec2(x: 0.2, z: 0))
        #expect(try guidance(session, facing: nil).lines == ["Slide 8″."])
        #expect(try guidance(session, facing: .zero).lines == ["Slide 8″."])
    }

    @Test func theArrowStopsAtOneMeter() throws {
        var session = try session([sofa])
        try measure(&session, offset: Vec2(x: 1.5, z: 0))
        let long = try #require(try guidance(session).arrow)
        #expect(distance(long.from, SIMD3(3.5, 0.01, 2.4)) < 1e-9 && distance(long.to, SIMD3(2.5, 0.01, 2.4)) < 1e-9)
        try measure(&session, offset: Vec2(x: 0, z: 0.4))
        let short = try #require(try guidance(session).arrow)
        #expect(distance(short.from, SIMD3(2, 0.01, 2.8)) < 1e-9 && distance(short.to, SIMD3(2, 0.01, 2.4)) < 1e-9)
    }

    @Test func noArrowUnderAnInchAndNoArcUnderADegree() throws {
        var session = try session([sofa])
        try measure(&session, offset: Vec2(x: 0.02, z: 0), turn: 0.9)
        let made = try guidance(session)
        #expect(made.arrow == nil && made.arc == nil)
        #expect(made.lines == ["Placed. Within 1″ and 1°."])
        try measure(&session, offset: Vec2(x: 0.03, z: 0), turn: 1.1)
        let more = try guidance(session)
        #expect(more.arrow != nil && more.arc != nil)
    }

    @Test func theConfirmTitleSaysAnywayOutsideTolerance() throws {
        var session = try session([sofa])
        #expect(try guidance(session).confirmTitle == "Place Here Anyway")
        try measure(&session, offset: Vec2(x: 0.3, z: 0))
        #expect(try guidance(session).confirmTitle == "Place Here Anyway")
        try measure(&session)
        #expect(try guidance(session).confirmTitle == "Placed")
    }

    @Test func pinchesTooFarApartAndSwappedAreNoted() throws {
        var session = try session([sofa])
        let target = try #require(session.target("sofa-1"))
        let pair = try #require(session.pair)
        let corners = CornerRegistration.corners(pair, of: target.pose, size: target.size, fallbackYaw: 0)
        let outward = (corners[1] - corners[0]).normalized * 0.0762
        session.measure()
        session.pinched(SIMD3(corners[0].x, 0, corners[0].z), at: now)
        session.pinched(SIMD3(corners[1].x + outward.x, 0, corners[1].z + outward.z), at: now)
        #expect(try guidance(session).notes == [PlacementText.mismatch(0.0762)])
        session.measure()
        for corner in corners.reversed() { session.pinched(SIMD3(corner.x, 0, corner.z), at: now) }
        #expect(try guidance(session).notes == [PlacementText.orderInDoubt(.floor)])
    }

    @Test func aLampHasACenterAndNoFill() throws {
        var session = try session([placementItem("lamp-1", .floorLamp, width: 0.35, depth: 0.35, x: 2, z: 2)])
        try measure(&session, offset: Vec2(x: 0.2, z: 0))
        let made = try guidance(session)
        #expect(made.measuredOutline == [SIMD3(2.2, 0.01, 2)] && made.covered.isEmpty && made.fill == nil)
        #expect(made.lines == ["Slide 8″ left."] && made.sourceLine == "From your pinch, just now")
        #expect(made.offersRound && made.arc == nil)
    }

    @Test func aSquareTableOffersRound() throws {
        var session = try session([placementItem("table-1", .sideTable, width: 0.6, depth: 0.6, x: 2, z: 2)])
        #expect(try guidance(session).offersRound)
        session.setRound(true)
        try measure(&session)
        let made = try guidance(session)
        #expect(made.offersRound && made.lines == ["Placed. Within 1″."] && abs((made.fill ?? 0) - 1) < 1e-9)
    }

    /// Pinched at its pot's rim, a plant's one pinch is off by the pot's radius; across, it is not.
    @Test func aPlantOffersTwoPinchesAcross() throws {
        var session = try session([placementItem("plant-1", .plant, width: 0.5, depth: 0.5, x: 2, z: 2)])
        #expect(try session.method == .base && guidance(session).offersRound)
        session.setRound(true)
        #expect(try session.method == .across && ghost(session, "plant-1").marks.count == 2)
        try measure(&session)
        #expect(session.grades["plant-1"] == .placed)
        session.setRound(false)
        #expect(session.method == .base)
    }

    @Test func aSentBackPieceSaysSo() throws {
        var session = try session([sofa])
        try measure(&session)
        session.confirm(at: now)
        var moved = sofa
        moved.position.x += 0.254
        session.update(layout: try placementLayout([moved]), room: try placementRoom(), snaps: [])
        let made = try guidance(session)
        #expect(made.notes == ["The design moved since you placed this."])
        #expect(made.lines == ["Slide 10″ right."])
    }

    /// A rug looks the same from either end, so a turn of 180° is none.
    @Test func aRugReadsTheSameFromBothEnds() throws {
        let rug = placementItem("rug-1", .rug, width: 2, depth: 1.5, height: 0.02, x: 2, z: 2.4)
        var session = try session([rug])
        for end in [0.0, 180] {
            try measure(&session, turn: end)
            let made = try guidance(session)
            #expect(made.grade == .placed && made.arc == nil && abs((made.fill ?? 0) - 1) < 1e-9)
            #expect(made.lines == ["Placed. Within 1″ and 1°."])
            try measure(&session, turn: end + 12)
            let turned = try guidance(session)
            #expect(turned.lines == ["Turn 12° clockwise."] && turned.grade == .far)
            let arc = try #require(turned.arc)
            #expect(abs(arc.degrees + 12) < 1e-9 && arc.corner == turned.measuredOutline[0])
        }
        // Read from the far end, its record is held against an edit by the same turn, and so is one with no reading.
        for measures in [true, false] {
            if measures { try measure(&session, turn: 180) }
            session.confirm(at: now)
            var edited = rug
            edited.position.x += 0.02
            edited.yawDegrees = measures ? 0 : 180
            session.update(layout: try placementLayout([edited]), room: try placementRoom(), snaps: [])
            #expect(session.state(of: "rug-1") == .placed && session.sentBack.isEmpty)
            session = try self.session([rug])
        }
        // A sofa's front matters.
        var sofaSession = try self.session([sofa])
        try measure(&sofaSession, turn: 180)
        #expect(sofaSession.grades["sofa-1"] == .far)
    }

    // MARK: Surface pieces

    @Test func aSurfacePieceIsDrawnAtItsOwnHeight() throws {
        let table = placementItem("table-1", .sideTable, width: 0.6, depth: 0.5, height: 0.6, x: 2, z: 2)
        let lamp = placementItem(
            "lamp-1", .tableLamp, width: 0.3, depth: 0.3, height: 0.5, x: 2, z: 2, elevation: 0.6, mount: .surface)
        var session = try session([table, lamp], active: "lamp-1")
        try measure(&session, offset: Vec2(x: 0.2, z: 0))
        let made = try guidance(session)
        #expect(made.measuredOutline.count == 1 && made.measuredOutline.allSatisfy { abs($0.y - 0.61) < 1e-9 })
        let arrow = try #require(made.arrow)
        #expect(abs(arrow.from.y - 0.61) < 1e-9 && abs(arrow.to.y - 0.61) < 1e-9)

        let stand = placementItem("stand-1", .tvStand, width: 1.6, depth: 0.45, height: 0.5, x: 2, z: 2)
        let tv = placementItem(
            "tv-1", .tv, width: 1.2, depth: 0.3, height: 0.7, x: 2, z: 2, elevation: 0.5, mount: .surface)
        var second = try self.session([stand, tv], active: "tv-1")
        try measure(&second, offset: Vec2(x: 0.1, z: 0), turn: 8)
        let turned = try guidance(second)
        #expect(turned.covered.count >= 3 && turned.measuredOutline.count == 4 && turned.placementClass == .surface)
        #expect((turned.covered + turned.measuredOutline).allSatisfy { abs($0.y - 0.51) < 1e-9 })
        #expect(abs(try #require(turned.arc).corner.y - 0.51) < 1e-9)
        // What it stands on is drawn on the floor.
        second.activate("stand-1")
        try measure(&second, offset: Vec2(x: 0.1, z: 0))
        #expect(try guidance(second).measuredOutline.allSatisfy { $0.y == 0.01 })
    }

    // MARK: Ceiling pieces

    @Test func aCeilingPieceCarriesItsCaveatAndRing() throws {
        var session = try goodSession()
        #expect(session.activeItemID == "ceiling-light-1")
        try measure(&session, offset: Vec2(x: 0.2, z: 0))
        let made = try guidance(session)
        #expect(made.notes == [PlacementText.ceilingCaveat] && made.fill == nil)
        #expect(made.lines == ["Slide 8″ left."] && made.arrow?.to.y == 0.01)
        let ghost = try ghost(session, "ceiling-light-1")
        #expect(ghost.floorTarget == Vec2(x: 2.135, z: 2.44) && ghost.pose.translation.y == 2.29)
        #expect(try self.ghost(session, "sofa-1").floorTarget == nil)
    }

    // MARK: Wall pieces

    @Test func aWallPieceReadsSlideRaiseAndTilt() throws {
        var session = try session([art()])
        // Too far right (−z) and too low.
        try measure(&session, offset: Vec2(x: 0, z: -inches(2)), rise: -inches(3))
        let made = try guidance(session)
        #expect(made.lines == ["Slide 2″ left. Raise 3″."] && made.grade == .near)
        let target = try #require(session.target("art-1"))
        #expect(made.notes.contains(PlacementText.hangingHeight(target: target)))

        // 5 feet across the diagonal resolves the tilt.
        var large = try self.session([art(width: 1.5, height: 1.2)])
        try measure(&large, tilt: 3)
        let tilted = try guidance(large)
        #expect(tilted.lines == ["Tilt 3° clockwise."] && !tilted.notes.contains(PlacementText.aboutLevel))
        let arc = try #require(tilted.arc)
        #expect(arc.onWall && abs(arc.degrees + 3) < 1e-9)
        let topLeft = tilted.measuredOutline[0]
        #expect(arc.corner == topLeft && topLeft.z > 2.4 && topLeft.y > 1.9)
        try measure(&large)
        #expect(try guidance(large).lines == ["Placed. Within 1″, and level within 1°."])
    }

    /// A wall lamp 0.3 deep: what is drawn stands on its front, x = 0.3, and its marks still read as in place.
    @Test func aDeepWallPieceIsDrawnOnItsFront() throws {
        let lamp = placementItem(
            "lamp-1", .wallLamp, width: 1.5, depth: 0.3, height: 1.2, x: 0.15, z: 2.4, yaw: 90, elevation: 1,
            mount: .wall)
        var session = try session([lamp])
        let marks = try ghost(session, "lamp-1").marks
        #expect(marks.count == 2 && marks.allSatisfy { abs($0.x - 0.3) < 1e-9 })
        try measure(&session, offset: Vec2(x: 0, z: 0.3), rise: -0.1, tilt: 4)
        let made = try guidance(session)
        #expect(made.measuredOutline.count == 4 && made.covered.count >= 3)
        #expect((made.measuredOutline + made.covered).allSatisfy { abs($0.x - 0.3) < 1e-9 })
        let arrow = try #require(made.arrow)
        #expect(abs(arrow.from.x - 0.3) < 1e-9 && abs(arrow.to.x - 0.3) < 1e-9)
        #expect(try #require(made.arc).corner == made.measuredOutline[0])
        session.measure()
        for mark in marks { session.pinched(mark, at: now) }
        #expect(session.grades["lamp-1"] == .placed)
        #expect(abs(try #require(session.readings["lamp-1"]).geometry.pose.center.x - 0.15) < 1e-9)
    }

    @Test func aWallPiecesArrowLiesInTheWall() throws {
        var session = try session([art()])
        try measure(&session, offset: Vec2(x: 0, z: -inches(2)), rise: -inches(3))
        let arrow = try #require(try guidance(session).arrow)
        #expect(distance(arrow.from, SIMD3(0.04, 1.6 - inches(3), 2.4 - inches(2))) < 1e-9)
        #expect(distance(arrow.to, SIMD3(0.04, 1.6, 2.4)) < 1e-9)
        try measure(&session, offset: Vec2(x: 0, z: 0.02), rise: 0.02)
        #expect(try guidance(session).arrow == nil)
    }

    @Test func aSmallFrameSaysAboutLevel() throws {
        var session = try session([art()])
        try measure(&session, tilt: 1.5)
        let made = try guidance(session)
        #expect(made.grade == .placed && made.lines == ["Placed. Within 1″."])
        #expect(made.notes.contains("About level — check with a level.") && made.arc == nil)
    }

    @Test func aSmallFramePlainlyOffLevelIsNotCalledAboutLevel() throws {
        var session = try session([art()])
        try measure(&session, tilt: 8)
        let placed = try guidance(session)
        #expect(placed.lines == ["Placed. Within 1″."] && placed.notes.contains("Tilt 8° clockwise."))
        #expect(!placed.notes.contains(PlacementText.aboutLevel) && placed.arc == nil)
        try measure(&session, rise: inches(3), tilt: 8)
        let high = try guidance(session)
        #expect(high.lines == ["Lower 3″. Tilt 8° clockwise."] && !high.notes.contains("Tilt 8° clockwise."))
    }

    @Test func aLargeFramePinchedInTheWrongOrderHasNoArc() throws {
        var session = try session([art(width: 1.5, height: 1.2)])
        let target = try #require(session.target("art-1"))
        session.measure()
        for corner in WallRegistration.corners(of: target.pose, target: target).reversed() {
            session.pinched(corner, at: now)
        }
        let made = try guidance(session)
        #expect(made.grade == .far && made.lines == ["Measure it again."])
        #expect(made.notes == [PlacementText.orderInDoubt(.wall), PlacementText.hangingHeight(target: target)])
        #expect(made.arc == nil && made.arrow == nil)
    }

    @Test func measuringAgainLeavesOutTheOldReadingsNotes() throws {
        // A small frame, pinched too wide, then sent back by an edit.
        var session = try session([art()])
        let target = try #require(session.target("art-1"))
        let corners = WallRegistration.corners(of: target.pose, target: target)
        session.measure()
        session.pinched(corners[0], at: now)
        session.pinched(corners[1] - SIMD3(0, 0, inches(4)), at: now)
        session.confirm(at: now)
        var moved = art()
        moved.position.z += 0.5
        session.update(layout: try placementLayout([moved]), room: try placementRoom(), snaps: [])
        let height = PlacementText.hangingHeight(target: target)
        let before = try guidance(session).notes
        #expect(before.count == 4 && before.suffix(2) == [height, PlacementText.sentBack])
        session.measure()
        #expect(try guidance(session).notes == [height, PlacementText.sentBack])

        var light = try goodSession()
        try measure(&light)
        light.measure()
        #expect(try guidance(light).notes == [PlacementText.ceilingCaveat])
    }

    @Test func aReadingFromAnotherWallAsksToMeasureAgain() throws {
        // Straight across the room: the slide along the new wall is zero.
        var session = try session([art()])
        try measure(&session)
        session.confirm(at: now)
        var across = art()
        across.position = Vec2(x: 4.25, z: 2.4)
        across.yawDegrees = 270
        session.update(layout: try placementLayout([across]), room: try placementRoom(), snaps: [])
        let made = try guidance(session)
        #expect(made.grade == .far && made.lines == ["Measure it again on its new wall."])
        #expect(made.arrow == nil && made.arc == nil && made.covered.isEmpty && made.fill == 0)
        #expect(made.notes.contains(PlacementText.sentBack) && !made.notes.contains(PlacementText.aboutLevel))
        // The outline stays on the wall it was measured on.
        #expect(made.measuredOutline.count == 4 && made.measuredOutline.allSatisfy { abs($0.x - 0.04) < 1e-9 })
    }

    @Test func aReadingFromTheWallAroundTheCornerAsksToMeasureAgain() throws {
        var session = try session([art(width: 0.3, height: 0.3, z: 0.2)])
        try measure(&session)
        var around = art(width: 0.3, height: 0.3)
        around.position = Vec2(x: 0.2, z: 0.02)
        around.yawDegrees = 0
        session.update(layout: try placementLayout([around]), room: try placementRoom(), snaps: [])
        // 7″ out from the new wall, inside `maximumOffWall`: the quarter turn tells.
        let made = try guidance(session)
        #expect(made.lines == ["Measure it again on its new wall."] && made.arrow == nil && made.arc == nil)
    }

    @Test func aFramePinchedOnItsOtherDiagonalAsksForItsCorners() throws {
        var session = try session([art(width: 1.5, height: 1.2)])
        session.measure()
        // Top-right, then bottom-left: the viewer's right is −z.
        session.pinched(SIMD3(0, 2.5, 1.65), at: now)
        session.pinched(SIMD3(0, 1.3, 3.15), at: now)
        let made = try guidance(session)
        #expect(
            made.notes.first
                == "The corners may be the wrong way round. Pinch the top-left corner first, then the bottom-right.")
        #expect(made.lines == ["Measure it again."] && made.arc == nil)
    }

    // MARK: Never at a loss for words

    @Test func aReadingThatIsNotPlacedAlwaysSaysWhatToDo() throws {
        let slides = [0, 0.9, 1.45, 1.9, 2.1, 7].map(inches)
        var checked = 0
        func check(_ session: PlacementSession) throws {
            for facing in [nil, Vec2(x: 0, z: -1), Vec2(x: 1, z: 1), Vec2(x: 0.3, z: 0.9)] {
                let made = try guidance(session, facing: facing)
                #expect(made.lines.count == 1 && !made.lines[0].isEmpty)
                #expect(made.lines[0].hasPrefix("Placed.") == (made.grade == .placed))
                if made.grade != .placed { checked += 1 }
            }
        }
        for x in slides {
            for z in slides {
                for turn in [0, 0.9, 1.9, 2.1, 170] {
                    var floor = try session([sofa])
                    try measure(&floor, offset: Vec2(x: x, z: z), turn: turn)
                    try check(floor)
                }
                var ceiling = try goodSession()
                try measure(&ceiling, offset: Vec2(x: x, z: z))
                try check(ceiling)
                for tilt in [0, 0.9, 1.1, 1.4, 6] {
                    for item in [art(), art(width: 1.5, height: 1.2), art(width: 0.2, height: 0.3)] {
                        var wall = try session([item])
                        try measure(&wall, offset: Vec2(x: 0, z: x), rise: z, tilt: tilt)
                        try check(wall)
                    }
                }
            }
        }
        #expect(checked > 1000)
    }

    @Test func aReadingNoWordsFitAsksToMeasureAgain() throws {
        let pose = PlacementPose(center: Vec2(x: .infinity, z: 2), yawDegrees: 0)
        let record = PlacementRecord(
            itemID: "sofa-1", status: .placed, confirmedBy: .owner, measured: pose, source: .touch, precision: 0.02,
            at: now, designed: PlacementPose(item: sofa), anyway: true)
        var session = PlacementSession(
            layout: try placementLayout([sofa]), room: try placementRoom(), snaps: [], records: [record])
        session.unplace("sofa-1")
        let made = try guidance(session)
        #expect(made.lines == ["Measure it again."] && made.arrow == nil)
    }

    // MARK: Colors

    @Test func colorsFollowTheGradeAndWarmWhileFar() throws {
        #expect(PlacementColor.of(nil, warmth: 1) == .far)
        #expect(PlacementColor.of(.near, warmth: 0) == .near && PlacementColor.of(.placed, warmth: 0) == .placed)
        #expect(PlacementColor.of(.far, warmth: 0) == .far && PlacementColor.of(.far, warmth: 1) == .near)
        let half = PlacementColor.of(.far, warmth: 0.5)
        #expect(abs(half.red - 0.625) < 1e-9 && abs(half.green - 0.635) < 1e-9 && abs(half.blue - 0.6) < 1e-9)

        var session = try session([sofa])
        try measure(&session, offset: Vec2(x: 1.5, z: 0))
        let cold = try guidance(session).color
        try measure(&session, offset: Vec2(x: 0.5, z: 0))
        let warm = try guidance(session).color
        #expect(cold.red < warm.red && cold.blue > warm.blue)
        #expect(try ghost(session, "sofa-1").color == warm)
        try measure(&session, offset: Vec2(x: 0.1, z: 0))
        #expect(try guidance(session).color == .near)
        try measure(&session)
        #expect(try guidance(session).color == .placed)
    }

    @Test func aFarPieceIsNeverDrawnInTheNearColor() throws {
        func isHalfWay(_ color: PlacementColor) -> Bool {
            abs(color.red - 0.625) < 1e-9 && abs(color.green - 0.635) < 1e-9 && abs(color.blue - 0.6) < 1e-9
        }
        // On its spot, turned.
        var floor = try session([sofa])
        for turn in [90.0, 180] {
            try measure(&floor, turn: turn)
            let made = try guidance(floor)
            #expect(made.grade == .far && made.color == .far)
        }
        try measure(&floor, turn: 50)
        #expect(try guidance(floor).grade == .far && isHalfWay(try guidance(floor).color))

        // In its place along the wall, a foot low; then level with its place, tilted.
        var frame = try session([art()])
        try measure(&frame, rise: -inches(12))
        let low = try guidance(frame)
        #expect(low.grade == .far && low.color.blue > 0.3 && low.color.red < 0.9)
        var large = try session([art(width: 1.5, height: 1.2)])
        try measure(&large, tilt: 25)
        #expect(try guidance(large).grade == .far && isHalfWay(try guidance(large).color))
    }

    // MARK: Ghosts

    @Test func onlyTheActiveGhostCarriesMarksAndAModel() throws {
        var session = try goodSession()
        let file = URL(fileURLWithPath: "/made-up/model.usdz")
        let models = Dictionary(uniqueKeysWithValues: session.targets.map { ($0.itemID, file) })
        for itemID in ["sofa-1", "ceiling-light-1", "floor-lamp-1"] {
            session.activate(itemID)
            for ghost in session.ghosts(modelFiles: models) {
                let isActive = ghost.itemID == itemID
                #expect(ghost.marks.isEmpty != isActive && (ghost.model == file) == isActive)
                #expect((ghost.strength == .active) == isActive)
            }
            #expect(try ghost(session, itemID).model == nil)
        }
        session.activate("sofa-1")
        let target = try #require(session.target("sofa-1"))
        let corners = CornerRegistration.corners(
            try #require(session.pair), of: target.pose, size: target.size, fallbackYaw: 0)
        #expect(try ghost(session, "sofa-1").marks == corners.map { SIMD3($0.x, 0.85, $0.z) })
        // A tall piece's corners are marked within reach.
        session.activate("bookshelf-1")
        #expect(try ghost(session, "bookshelf-1").marks.allSatisfy { $0.y == 1 })
    }

    /// A sofa with no model that things stand on is outlined as it is drawn, a seat with a back (decision 1923); one with
    /// a model, or with nothing on it, as its box.
    @Test func aSeatsGhostHasTheShapeItIsDrawnIn() throws {
        let session = try session([sofa])
        let height = try ghost(session, "sofa-1").pose.boxHeight
        func outlined(seat: Double?, model: Bool = false) throws -> PlacementGhost {
            let models = model ? ["sofa-1": URL(fileURLWithPath: "/made-up/model.usdz")] : [:]
            return try #require(
                session.ghosts(modelFiles: models, seatHeights: seat.map { ["sofa-1": $0] } ?? [:]).first)
        }
        func isBoxCorner(_ point: SIMD3<Double>) -> Bool {
            let across: Double = abs(abs(point.x) - 1)
            let along: Double = abs(abs(point.z) - 0.45)
            return across < 1e-9 && along < 1e-9 && (point.y == 0 || point.y == height)
        }
        func isBox(_ ghost: PlacementGhost) -> Bool {
            ghost.edges.count == 12 && ghost.edges.allSatisfy { isBoxCorner($0.from) && isBoxCorner($0.to) }
        }
        #expect(isBox(try outlined(seat: nil)))
        #expect(isBox(try outlined(seat: 0.45, model: true)))
        #expect(isBox(try outlined(seat: height)))

        let seated = try outlined(seat: 0.45)
        #expect(seated.edges.count == 18)
        // Every corner of the boxes the viewer draws is on the outline, but those inside it, and no line is drawn twice.
        let piece = PlacedPiece(
            itemID: "sofa-1", kind: .sofa, size: seated.size, pose: seated.pose, model: nil,
            seat: try #require(seated.seat))
        let (front, back) = (piece.fallbackBoxes[0], piece.fallbackBoxes[1])
        let face = back.centerZ + back.depth / 2
        let ends: [SIMD3<Double>] = seated.edges.flatMap { [$0.from, $0.to] }
        let corners: Set<[Double]> = Set(ends.filter { $0.x > 0 }.map { [$0.z, $0.y] })
        let expected: Set<[Double]> = [
            [0.45, 0], [0.45, front.height], [face, front.height], [face, back.height], [-0.45, back.height],
            [-0.45, 0],
        ]
        #expect(corners == expected)
        let lines = Set(seated.edges.map { Set([$0.from, $0.to]) })
        #expect(lines.count == 18)
    }

    @Test func aWallGhostMarksItsTopLeftThenItsBottomRight() throws {
        let marks = try ghost(try session([art()]), "art-1").marks
        #expect(marks.count == 2)
        #expect(distance(marks[0], SIMD3(0.04, 1.9, 3)) < 1e-9 && distance(marks[1], SIMD3(0.04, 1.3, 1.8)) < 1e-9)
    }

    @Test func aRoundPieceIsMarkedOnBothSides() throws {
        var session = try session([placementItem("table-1", .sideTable, width: 0.6, depth: 0.6, x: 2, z: 2)])
        session.setRound(true)
        let marks = try ghost(session, "table-1").marks
        #expect(marks.count == 2 && abs(distance(marks[0], marks[1]) - 0.6) < 1e-9)
    }

    @Test func theModelGoesOnceThePieceIsNear() throws {
        var session = try session([sofa])
        let models = ["sofa-1": URL(fileURLWithPath: "/made-up/sofa.usdz")]
        #expect(try ghost(session, "sofa-1", models: models).model != nil)
        try measure(&session, offset: Vec2(x: 0.5, z: 0))
        #expect(try ghost(session, "sofa-1", models: models).model != nil)
        try measure(&session, offset: Vec2(x: 0.1, z: 0))
        #expect(try ghost(session, "sofa-1", models: models).model == nil)
    }

    @Test func aGhostStandsAtItsTargetsPose() throws {
        let snap = SnappedWall(wallID: "wall-1", slide: 0.06, snapped: true)
        let rug = placementItem("rug-1", .rug, width: 2, depth: 1.5, height: 0.02, x: 2, z: 2.4)
        let layout = try placementLayout([art(), rug])
        let session = PlacementSession(layout: layout, room: try placementRoom(), snaps: [snap], records: [])
        for item in layout.items {
            var expected = ItemPose(item: item)
            let target = try #require(session.target(item.id))
            expected.translation.x = target.pose.center.x
            let ghost = try ghost(session, item.id)
            #expect(ghost.pose == expected && ghost.size == item.size)
            #expect(ghost.hasFront == item.kind.hasFront && ghost.placementClass == target.placementClass)
        }
        #expect(abs(try ghost(session, "art-1").pose.translation.x - 0.02) > 0.05)
    }

    @Test func ghostsAndRowsFollowTheRecords() throws {
        let chairs = [1.2, 2.2].enumerated().map { index, x in
            placementItem("chair-\(index)", .armchair, width: 0.7, depth: 0.6, x: x, z: 1.5)
        }
        var session = try session([sofa] + chairs, active: "chair-0")
        session.confirm(at: now)
        session.activate("sofa-1")
        session.skip(at: now)
        #expect(session.activeItemID == "chair-1")
        #expect(try ghost(session, "chair-0").strength == .placed && ghost(session, "chair-0").color == .placed)
        #expect(try ghost(session, "sofa-1").strength == .skipped)
        #expect(try ghost(session, "chair-1").strength == .active)
        session.activate("sofa-1")
        #expect(try ghost(session, "chair-1").strength == .waiting)
        session.activate("chair-1")

        let rows = session.rows()
        #expect(rows.map(\.itemIDs) == [["sofa-1"], ["chair-0", "chair-1"]])
        #expect(rows.map(\.title) == ["sofa-1", "chair-0: 1 of 2 placed"])
        #expect(rows.map(\.placed) == [0, 1] && rows.map(\.isActive) == [false, true])
        #expect(rows[1].id == session.target("chair-1")?.groupID)
    }

    @Test func aRowSaysWhatItsPiecesWaitForAndWhichComesNext() throws {
        let chairs = [1.2, 2.2].enumerated().map { index, x in
            placementItem("chair-\(index)", .armchair, width: 0.7, depth: 0.6, x: x, z: 1.5)
        }
        var session = try session([sofa] + chairs, active: "chair-0")
        func row(_ itemID: String) throws -> PlacementRow {
            try #require(session.rows().first { $0.itemIDs.contains(itemID) })
        }
        #expect(try row("chair-0").nextItemID == "chair-0" && row("chair-0").note == nil)
        session.skip(at: now)
        #expect(try row("chair-0").nextItemID == "chair-1" && row("chair-0").note == PlacementText.skipped(1, of: 2))
        session.activate("chair-1")
        session.confirm(at: now)
        #expect(try !row("chair-0").isPlaced)
        // Every piece settled: the first, so its Undo is in reach.
        #expect(try row("chair-0").nextItemID == "chair-0")
        session.activate("chair-0")
        session.confirm(at: now)
        #expect(try row("chair-0").isPlaced && row("chair-0").note == nil)
        #expect(try !row("sofa-1").isPlaced)
    }

    @Test func aRowSentBackSaysSoUntilItIsActive() throws {
        let table = placementItem("table-1", .sideTable, width: 0.5, depth: 0.5, height: 0.5, x: 3, z: 3)
        var session = try session([sofa, table], active: "sofa-1")
        session.confirm(at: now)
        var moved = sofa
        moved.position.x += 0.5
        session.update(layout: try placementLayout([moved, table]), room: try placementRoom(), snaps: [])
        #expect(session.sentBack == ["sofa-1"])
        session.activate("table-1")
        #expect(session.rows().compactMap(\.note) == [PlacementText.sentBack])
        // The guidance's own notes say it then.
        session.activate("sofa-1")
        #expect(session.rows().compactMap(\.note).isEmpty)
    }

    @Test func aRowMeasuredBeforeANewAlignmentSaysSoUntilItIsMeasured() throws {
        let table = placementItem("table-1", .sideTable, width: 0.5, depth: 0.6, height: 0.5, x: 3, z: 3)
        var first = try session([sofa, table], active: "sofa-1")
        try measure(&first)
        first.confirm(at: now)
        var session = PlacementSession(
            layout: try placementLayout([sofa, table]), room: try placementRoom(), snaps: [],
            records: Array(first.records.values), alignedAgain: true)
        #expect(session.records.isEmpty && session.readings.isEmpty && session.alignedAgain == ["sofa-1"])
        session.activate("table-1")
        #expect(session.rows().compactMap(\.note) == [PlacementText.alignedAgain])
        session.activate("sofa-1")
        #expect(session.rows().compactMap(\.note).isEmpty)
        #expect(try guidance(session).notes == [PlacementText.alignedAgain])
        try measure(&session)
        #expect(try session.alignedAgain.isEmpty && guidance(session).notes.isEmpty)
    }

    @Test func theCardFloatsOverAPieceAndUnderACeilingLight() throws {
        let light = placementItem(
            "light-1", .ceilingLight, width: 0.4, depth: 0.4, height: 0.3, x: 2, z: 2, elevation: 2.1)
        let session = try session([sofa, light])
        let over = try ghost(session, "sofa-1")
        #expect(
            distance(over.cardPoint, over.pose.translation + SIMD3(0, over.pose.boxHeight + 0.25, 0)) < 1e-9)
        #expect(distance(try ghost(session, "light-1").cardPoint, SIMD3(2, 1.85, 2)) < 1e-9)
    }
}
