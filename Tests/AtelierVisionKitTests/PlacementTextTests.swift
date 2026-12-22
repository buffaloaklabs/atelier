import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// The placement guide's words (decision 1302).
struct PlacementTextTests {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)

    private func inches(_ count: Double) -> Double { count * Length.metersPerInch }

    @Test func lengthsReadInInchesThenFeet() {
        #expect(PlacementText.length(0.2) == "8″")
        #expect(PlacementText.length(0.9) == "35″")
        #expect(PlacementText.length(0.9652) == "3′ 2″")
        // Rounded to the inch before it is split, so 35.6″ is 3 feet and 47.7″ is not 3′ 12″.
        #expect(PlacementText.length(inches(35.6)) == "3′ 0″")
        #expect(PlacementText.length(inches(47.7)) == "4′ 0″")
        #expect(PlacementText.length(.infinity) == "—")
    }

    @Test func aFarSofaReadsItsSlideAndTurn() {
        let error = PlacementError.between(
            target: PlacementPose(center: Vec2(x: 2, z: 2), yawDegrees: 0),
            measured: PlacementPose(center: Vec2(x: 2.2, z: 2.1), yawDegrees: 350))
        let parts = error.components(facing: Vec2(x: 0, z: -1))
        #expect(PlacementText.slide(right: parts.right, away: parts.away) == "Slide 8″ left and 4″ away.")
        #expect(PlacementText.turn(10) == "Turn 10° counterclockwise.")
        #expect(PlacementText.turn(-5) == "Turn 5° clockwise.")
        #expect(PlacementText.turn(0.9) == nil)
    }

    @Test func aComponentUnderAnInchIsLeftOut() {
        #expect(PlacementText.slide(right: -0.2, away: 0.01) == "Slide 8″ left.")
        #expect(PlacementText.slide(right: 0.2, away: -0.0762) == "Slide 8″ right and 3″ toward you.")
        #expect(PlacementText.slide(right: 0.01, away: 0.1) == "Slide 4″ away.")
        #expect(PlacementText.slide(right: 0.02, away: -0.02) == nil)
        #expect(PlacementText.slide(distance: 0.2) == "Slide 8″.")
        #expect(PlacementText.slide(distance: 0.02) == nil)
        #expect(PlacementText.wallSlide(right: -0.0508) == "Slide 2″ left.")
        #expect(PlacementText.wallSlide(right: 0.0508) == "Slide 2″ right.")
        #expect(PlacementText.wallSlide(right: 0.02) == nil)
    }

    @Test func raiseAndLower() {
        #expect(PlacementText.rise(0.0762) == "Raise 3″.")
        #expect(PlacementText.rise(-0.0762) == "Lower 3″.")
        #expect(PlacementText.rise(0.02) == nil)
    }

    @Test func tiltWords() {
        #expect(PlacementText.tilt(3) == "Tilt 3° counterclockwise.")
        #expect(PlacementText.tilt(-3) == "Tilt 3° clockwise.")
        #expect(PlacementText.tilt(0.5) == nil)
    }

    @Test func placedWordsPerClass() {
        let slide = Vec2(x: inches(1.2), z: 0)
        #expect(
            PlacementText.placed(error: PlacementError(slide: .zero, turnDegrees: 0), class: .floor)
                == "Placed. Within 1″ and 1°.")
        #expect(
            PlacementText.placed(error: PlacementError(slide: slide, turnDegrees: -1.5), class: .surface)
                == "Placed. Within 2″ and 2°.")
        #expect(
            PlacementText.placed(error: PlacementError(slide: .zero, rise: 0, tiltDegrees: 0.4), class: .wall)
                == "Placed. Within 1″, and level within 1°.")
        #expect(
            PlacementText.placed(
                error: PlacementError(slide: .zero, rise: -inches(1.4), tiltDegrees: 1.2), class: .wall)
                == "Placed. Within 2″, and level within 2°.")
        #expect(PlacementText.placed(error: PlacementError(slide: slide), class: .ceiling) == "Placed. Within 2″.")
        #expect(PlacementText.placed(error: PlacementError(slide: .zero), class: .floor) == "Placed. Within 1″.")
        // Exactly 2″, whatever the arithmetic left on the end.
        #expect(
            PlacementText.placed(error: PlacementError(slide: Vec2(x: inches(2) + 1e-12, z: 0)), class: .floor)
                == "Placed. Within 2″.")
    }

    @Test func promptsPerMethod() {
        #expect(PlacementText.prompt(method: .twoCorners, count: 0) == "Pinch corner 1 on the real piece.")
        #expect(PlacementText.prompt(method: .twoCorners, count: 1) == "Pinch corner 2 on the real piece.")
        #expect(
            PlacementText.prompt(method: .across, count: 0) == "Pinch one side of the real piece at its widest.")
        #expect(PlacementText.prompt(method: .across, count: 1) == "Pinch the other side of the real piece.")
        #expect(
            PlacementText.prompt(method: .base, count: 0)
                == "Pinch the middle of the real piece at its base, at its pole or stem.")
        #expect(
            PlacementText.prompt(method: .plumb, count: 0)
                == "Pinch the floor straight under the fixture, or under its box.")
        #expect(PlacementText.prompt(method: .diagonal, count: 0) == "Pinch the real piece's top-left corner.")
        #expect(PlacementText.prompt(method: .diagonal, count: 1) == "Pinch its bottom-right corner.")
    }

    @Test func aMismatchSaysWhichWay() {
        #expect(
            PlacementText.mismatch(0.0762)
                == "Your pinches are 3″ farther apart than the piece. Check that you pinched the real piece's corners "
                + "that match the marks.")
        #expect(
            PlacementText.mismatch(-0.0762)
                == "Your pinches are 3″ closer together than the piece. Check that you pinched the real piece's corners "
                + "that match the marks.")
    }

    @Test func refusalsSayWhatToDo() {
        #expect(PlacementText.touchError(.offTheWall) == "That pinch was off the wall. Pinch the piece's corners.")
        #expect(
            PlacementText.touchError(.noWall)
                == "Drawing Room cannot tell which wall this piece hangs on. Place it by eye and choose "
                + "Place Here Anyway.")
        #expect(PlacementText.touchError(.pointsTooClose) == "Those pinches were too close together. Try again.")
        #expect(PlacementText.touchError(.notFinite) == "That pinch could not be read. Try again.")
        #expect(PlacementText.touchError(.wrongCount) == "That pinch could not be read. Try again.")
    }

    @Test func agesRead() {
        func source(_ method: TouchMethod, _ age: TimeInterval) -> String {
            let geometry = TouchGeometry(pose: PlacementPose(center: .zero))
            let size = ItemSize(width: 1, depth: 1, height: 1)
            return PlacementText.source(
                TouchReading(geometry: geometry, method: method, size: size, at: now - age), now: now)
        }
        #expect(source(.twoCorners, 4) == "From your two corners, just now")
        #expect(source(.twoCorners, -3) == "From your two corners, just now")
        #expect(source(.diagonal, 40) == "From your two corners, 40 s ago")
        #expect(source(.base, 3 * 60) == "From your pinch, 3 min ago")
        #expect(source(.across, 2 * 3600) == "From your pinch, 2 h ago")
        #expect(source(.plumb, 26 * 3600) == "From the floor point under it, yesterday")
        #expect(source(.twoCorners, 5 * 86400) == "From your two corners, 5 days ago")
        #expect(PlacementText.source(nil, now: now) == "Not measured")
    }

    @Test func groupRowsCount() {
        #expect(PlacementText.rowTitle(name: "Sofa", placed: 1, of: 1) == "Sofa")
        #expect(PlacementText.rowTitle(name: "Armchair", placed: 1, of: 2) == "Armchair: 1 of 2 placed")
        #expect(PlacementText.header(placed: 3, of: 11) == "PLACE PIECES  3 of 11")
        #expect(PlacementText.skipped(1, of: 1) == "Skipped")
        #expect(PlacementText.skipped(1, of: 2) == "1 skipped")
    }

    @Test func fixedWordsAndNumbers() {
        #expect(PlacementText.fill(0.861) == "86% filled")
        #expect(PlacementText.measureOnNewWall == "Measure it again on its new wall.")
        #expect(PlacementText.aboutLevel == "About level — check with a level.")
        #expect(PlacementText.sentBack == "The design moved since you placed this.")
        #expect(
            PlacementText.alignedAgain == "The room was aligned again since you placed this. Measure it again.")
        #expect(
            PlacementText.entry
                == "Placing follows the room's alignment. Check the outline against two walls you can see.")
        #expect(
            PlacementText.orderInDoubt(.floor)
                == "The corners may be the wrong way round. Pinch corner 1 on the real piece first, then corner 2.")
        #expect(
            PlacementText.orderInDoubt(.wall)
                == "The corners may be the wrong way round. Pinch the top-left corner first, then the bottom-right.")
        #expect(
            PlacementText.ceilingCaveat
                == "Drawing Room measures the floor point you pinch. It does not measure the fixture's height or "
                + "whether the point is straight under it.")
        #expect(
            PlacementText.handsDenied
                == "Drawing Room cannot see your hands. Allow hand tracking in Settings, or place by eye and choose "
                + "Place Here Anyway.")
        #expect(
            PlacementText.trackingLost
                == "The Vision Pro has lost track of the room. Look around it: placing goes on once it is found.")
    }

    @Test func hangingHeightNamesTheCenterAndTheTop() throws {
        let art = placementItem(
            "art-1", .wallArt, width: 0.4, depth: 0.04, height: inches(6), x: 0.02, z: 2, yaw: 90,
            elevation: inches(54), mount: .wall)
        let target = try #require(
            PlacementTargets.make(layout: try placementLayout([art]), room: try placementRoom(), snaps: []).first)
        #expect(PlacementText.hangingHeight(target: target) == "Center 4′ 9″ above the floor, top 5′ 0″.")
    }
}
