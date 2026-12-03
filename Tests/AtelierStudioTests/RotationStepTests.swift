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
}
