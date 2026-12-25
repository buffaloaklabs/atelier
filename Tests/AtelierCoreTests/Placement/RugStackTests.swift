import Foundation
import Testing

@testable import AtelierCore

/// Rugs laid over each other (decision 1601).
struct RugStackTests {
    private func rug(_ id: String, _ width: Double, _ depth: Double, x: Double, z: Double, yaw: Double = 0)
        -> PlacedItem
    {
        makeItem(
            id: id, kind: .rug, width: width, depth: depth, position: Vec2(x: x, z: z), yawDegrees: yaw)
    }

    private func matches(_ lifts: [String: Double], _ expected: [String: Double]) -> Bool {
        lifts.keys.sorted() == expected.keys.sorted()
            && expected.allSatisfy { abs((lifts[$0.key] ?? 0) - $0.value) < 1e-12 }
    }

    @Test func eachRugLiesOnTheOnesBeforeIt() {
        let rugs = [
            rug("large", 3, 2, x: 2.5, z: 2), rug("small", 1.5, 1, x: 3.2, z: 2.3, yaw: 20),
            rug("smallest", 0.6, 0.4, x: 3.2, z: 2.3), rug("apart", 1, 1, x: 6, z: 2),
        ]
        #expect(matches(RugStack.lifts(of: rugs) { _ in 0.01 }, ["small": 0.002, "smallest": 0.004]))
    }

    @Test func rugsThatOnlyTouchStayOnTheFloor() {
        let rugs = [rug("left", 1, 1, x: 1, z: 1), rug("right", 1, 1, x: 2, z: 1)]
        #expect(RugStack.lifts(of: rugs) { _ in 0.01 }.isEmpty)
    }

    /// A thick rug's top already clears a thin one's under it, and a thin one over a thick one is raised past it.
    @Test func theHeightsDrawnCount() {
        let rugs = [rug("one", 2, 2, x: 2, z: 2), rug("two", 1, 1, x: 2, z: 2)]
        #expect(RugStack.lifts(of: rugs) { $0.id == "one" ? 0.01 : 0.03 }.isEmpty)
        #expect(matches(RugStack.lifts(of: rugs) { $0.id == "one" ? 0.03 : 0.01 }, ["two": 0.022]))
    }

    @Test func onlyRugsAreRaised() {
        let sofa = makeItem(id: "sofa-1", kind: .sofa, width: 2, depth: 1, position: Vec2(x: 2, z: 2))
        #expect(RugStack.lifts(of: [rug("one", 2, 2, x: 2, z: 2), sofa]) { _ in 0.01 }.isEmpty)
    }
}
