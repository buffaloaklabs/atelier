#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    struct ImproveTextTests {
        @Test func aMoveReadsInFeetAndInchesOnThePlan() {
            let move = Improvement.Move(
                itemID: "coffee-table-1", from: Vec2(x: 2, z: 3), to: Vec2(x: 2.1016, z: 2.9492), yawFrom: 0,
                yawTo: 0)
            #expect(ImproveText.move(move) == "coffee-table-1: 0′ 4″ right, 0′ 2″ up")
            let turn = Improvement.Move(
                itemID: "armchair-1", from: Vec2(x: 1, z: 1), to: Vec2(x: 1, z: 1), yawFrom: 0, yawTo: 90)
            #expect(ImproveText.move(turn) == "armchair-1: turned to 90°")
        }
    }
#endif
