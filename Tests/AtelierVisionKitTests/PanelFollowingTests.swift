import AtelierCore
import Foundation
import Testing
import simd

@testable import AtelierVisionKit

/// The panel stays while the owner is near and comes along once they have walked off and stopped (decision 2106).
struct PanelFollowingTests {
    private static let start = Date(timeIntervalSince1970: 0)

    /// The owner at (x, z), eyes 1.6 m up, facing -z unless told.
    private static func head(_ x: Double, _ z: Double, facing: Vec2 = Vec2(x: 0, z: -1)) -> HeadPose {
        HeadPose(position: SIMD3(x, 1.6, z), facing: facing)
    }

    /// A panel in front of the owner at the origin, already seen there.
    private static func panel() -> PanelFollowing {
        var panel = PanelFollowing(position: .zero)
        panel.dragged(to: SIMD3(0, 1.2, -0.8))
        panel.dropped(from: nil)
        let moved1 = panel.saw(head(0, 0), at: start)
        #expect(!moved1)
        return panel
    }

    /// Where the panel opened was a guess (decision 2122).
    @Test func itOpensInViewOfTheOwnerOnceTheyAreSeen() {
        var panel = PanelFollowing(position: SIMD3(0, 1.2, -0.8))
        let held = panel.saw(Self.head(2, 1), isHeld: true, at: Self.start)
        #expect(!held)
        let seen = panel.saw(Self.head(2, 1), at: Self.time(0.1))
        #expect(seen)
        #expect(simd_distance(panel.position, SIMD3(2.45, 1.35, 1 - 0.9 * 0.75.squareRoot())) < 1e-9)
        let again = panel.saw(Self.head(2, 1), at: Self.time(5))
        #expect(!again)
    }

    private static func time(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func itStaysWhileTheOwnerIsNearOrOnlyTurns() {
        var panel = Self.panel()
        let moved2 = panel.saw(Self.head(0, 0, facing: Vec2(x: 0, z: 1)), at: Self.time(5))
        #expect(!moved2)
        let moved3 = panel.saw(Self.head(1, 0.5), at: Self.time(6))
        #expect(!moved3)
        let moved4 = panel.saw(Self.head(1, 0.5), at: Self.time(12))
        #expect(!moved4)
        #expect(panel.position == SIMD3(0, 1.2, -0.8))
    }

    @Test func itComesOnlyOnceTheOwnerStops() throws {
        var panel = Self.panel()
        for step in 1...8 {
            let moved5 = panel.saw(Self.head(Double(step) * 0.5, 0), at: Self.time(Double(step) * 0.4))
            #expect(!moved5)
        }
        let moved6 = panel.saw(Self.head(4, 0), at: Self.time(3.5))
        #expect(!moved6)
        let moved7 = panel.saw(Self.head(4, 0), at: Self.time(3.8))
        #expect(moved7)
        // 0.9 m away, 30° to the right of where they face, a little under their eyes.
        #expect(abs(panel.position.x - 4.45) < 1e-9)
        #expect(abs(panel.position.y - 1.35) < 1e-9)
        #expect(abs(panel.position.z + 0.9 * 0.75.squareRoot()) < 1e-9)
        // Turned to face them.
        let yaw = try #require(panel.yaw(toward: Self.head(4, 0)))
        #expect(abs(yaw * 180 / .pi + 30) < 1e-9)
        let moved8 = panel.saw(Self.head(4, 0), at: Self.time(9))
        #expect(!moved8)
    }

    @Test func walkingUpToAPanelFarAwayLeavesItThere() {
        var panel = Self.panel()
        panel.dragged(to: SIMD3(0, 1.5, -4))
        panel.dropped(from: Self.head(0, 0))
        let moved9 = panel.saw(Self.head(0, 0), at: Self.time(10))
        #expect(!moved9)
        let moved10 = panel.saw(Self.head(0, -3), at: Self.time(11))
        #expect(!moved10)
        let moved11 = panel.saw(Self.head(0, -3), at: Self.time(20))
        #expect(!moved11)
        #expect(panel.position == SIMD3(0, 1.5, -4))
    }

    @Test func itComesBackWhereTheOwnerPutIt() {
        var panel = Self.panel()
        panel.dragged(to: SIMD3(-0.5, 1.7, -0.5))
        panel.dropped(from: Self.head(0, 0))
        // Facing +x now, the owner's left is -z.
        let there = Self.head(5, 0, facing: Vec2(x: 1, z: 0))
        let moved12 = panel.saw(there, at: Self.time(1))
        #expect(!moved12)
        let moved13 = panel.saw(there, at: Self.time(2))
        #expect(moved13)
        #expect(simd_distance(panel.position, SIMD3(5.5, 1.7, -0.5)) < 1e-9)
    }

    @Test func aPanelDraggedFarOrBehindComesWithinReachAndInView() {
        var panel = Self.panel()
        panel.dragged(to: SIMD3(0.5, 4, 5))
        panel.dropped(from: Self.head(0, 0))
        let moved14 = panel.saw(Self.head(-4, 0), at: Self.time(1))
        #expect(!moved14)
        let moved15 = panel.saw(Self.head(-4, 0), at: Self.time(2))
        #expect(moved15)
        let offset = panel.position - SIMD3(-4, 1.6, 0)
        #expect(abs(Vec2(x: offset.x, z: offset.z).length - 1.2) < 1e-9)
        #expect(abs(offset.y - 0.4) < 1e-9)
        #expect(offset.z < 0)
        #expect(offset.x > 0)
    }

    @Test func itDoesNotComeWhileDraggedOrHeld() {
        var panel = Self.panel()
        let moved16 = panel.saw(Self.head(4, 0), isHeld: true, at: Self.time(1))
        #expect(!moved16)
        let moved17 = panel.saw(Self.head(4, 0), isHeld: true, at: Self.time(5))
        #expect(!moved17)
        panel.dragged(to: SIMD3(0, 1, 0))
        let moved18 = panel.saw(Self.head(4, 0), at: Self.time(6))
        #expect(!moved18)
        panel.dropped(from: nil)
        let moved19 = panel.saw(Self.head(4, 0), at: Self.time(7))
        #expect(moved19)
    }

    @Test func theHeadIsReadFromTheDevice() throws {
        var device = matrix_identity_double4x4
        device.columns.3 = SIMD4(1, 1.6, 2, 1)
        let head = try #require(AnchorPose.head(device: device))
        #expect(head == HeadPose(position: SIMD3(1, 1.6, 2), facing: Vec2(x: 0, z: -1)))
    }
}
