import Foundation
import Testing

@testable import AtelierStudio

struct KeyPressEdgeTests {
    /// What `sample` returns for each reading, in order. (`#expect` cannot call a mutating method itself.)
    private func run(_ readings: [Bool], from edge: KeyPressEdge) -> [Bool] {
        var edge = edge
        return readings.map { edge.sample(isDown: $0) }
    }

    @Test func aPressCountsOnceWhileTheKeyIsHeld() {
        #expect(
            run([false, true, true, true, false], from: KeyPressEdge(isDown: false)) == [
                false, true, false, false, false,
            ])
    }

    @Test func aKeyHeldWhenWatchingBeganCountsOnlyAfterItIsReleased() {
        #expect(run([true, true, false, true], from: KeyPressEdge(isDown: true)) == [false, false, false, true])
    }

    @Test func eachPressCounts() {
        #expect(
            run([true, false, true, false, true], from: KeyPressEdge(isDown: false)) == [
                true, false, true, false, true,
            ])
    }
}
