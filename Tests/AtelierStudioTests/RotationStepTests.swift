import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct RotationStepTests {
    @Test func aSofaTurnsAQuarterEitherWay() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let sofa = try #require(layout.item("sofa-1"))
        #expect(sofa.yawDegrees == 180)
        let left = RotationStep.next(for: sofa, in: layout, room: room, profile: nil, counterclockwise: true)
        let right = RotationStep.next(for: sofa, in: layout, room: room, profile: nil, counterclockwise: false)
        #expect(left.map { abs($0 - 270) < 1e-6 } == true)
        #expect(right.map { abs($0 - 90) < 1e-6 } == true)
    }

    /// Option-R and Option-Shift-R turn by exactly 15° from the item's yaw, wrapping past 0 and 360 (decision 1398).
    @Test func aFineStepTurnsFifteenDegreesEitherWay() {
        #expect(RotationStep.fineStepDegrees == 15)
        #expect(RotationStep.fineStep(from: 180, counterclockwise: true) == 195)
        #expect(RotationStep.fineStep(from: 180, counterclockwise: false) == 165)
        #expect(RotationStep.fineStep(from: 350, counterclockwise: true) == 5)
        #expect(RotationStep.fineStep(from: 345, counterclockwise: true) == 0)
        #expect(RotationStep.fineStep(from: 0, counterclockwise: false) == 345)
        #expect(RotationStep.fineStep(from: 10, counterclockwise: false) == 355)
        #expect(RotationStep.fineStep(from: 22.5, counterclockwise: true) == 37.5)
    }

    /// A typed yaw is read in degrees, a degree sign allowed, and normalized into [0, 360); anything else is refused
    /// (decision 1398).
    @Test func aTypedYawIsNormalized() {
        #expect(RotationStep.typedYaw("90") == 90)
        #expect(RotationStep.typedYaw(" 22.5° ") == 22.5)
        #expect(RotationStep.typedYaw("-15") == 345)
        #expect(RotationStep.typedYaw("370") == 10)
        #expect(RotationStep.typedYaw("360") == 0)
        #expect(RotationStep.typedYaw("-0") == 0)
        #expect(RotationStep.typedYaw("") == nil)
        #expect(RotationStep.typedYaw("left") == nil)
        #expect(RotationStep.typedYaw("45 degrees") == nil)
        #expect(RotationStep.typedYaw("nan") == nil)
        #expect(RotationStep.typedYaw("inf") == nil)
    }
}
