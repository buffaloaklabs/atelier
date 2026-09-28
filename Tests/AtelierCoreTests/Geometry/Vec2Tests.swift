import Foundation
import Testing

@testable import AtelierCore

struct Vec2Tests {
    @Test func rotatingPlusZBy90GivesPlusX() {
        // Spec section 3: yaw 90 turns an item's front (local +z) to face +x.
        let rotated = Vec2(x: 0, z: 1).rotated(byDegrees: 90)
        #expect(abs(rotated.x - 1) < 1e-12)
        #expect(abs(rotated.z) < 1e-12)
    }

    @Test func rotatingPlusXBy90GivesMinusZ() {
        // Counterclockwise as seen from above, with +z down the page: right (+x) turns to up (−z).
        let rotated = Vec2(x: 1, z: 0).rotated(byDegrees: 90)
        #expect(abs(rotated.x) < 1e-12)
        #expect(abs(rotated.z + 1) < 1e-12)
    }

    @Test func rotatingBy360IsIdentity() {
        let vector = Vec2(x: 0.37, z: -1.25)
        let rotated = vector.rotated(byDegrees: 360)
        #expect(abs(rotated.x - vector.x) < 1e-12)
        #expect(abs(rotated.z - vector.z) < 1e-12)
    }

    @Test func crossOfXAndZIsPositiveOne() {
        #expect(Vec2(x: 1, z: 0).cross(Vec2(x: 0, z: 1)) == 1)
    }

    @Test func arithmeticLengthAndDistance() {
        let a = Vec2(x: 3, z: 4)
        let b = Vec2(x: 1, z: 1)
        #expect(a + b == Vec2(x: 4, z: 5))
        #expect(a - b == Vec2(x: 2, z: 3))
        #expect(a * 2 == Vec2(x: 6, z: 8))
        #expect(a.dot(b) == 7)
        #expect(a.length == 5)
        #expect(a.normalized == Vec2(x: 0.6, z: 0.8))
        #expect(a.distance(to: b) == (4.0 + 9.0).squareRoot())
    }

    @Test func codableRoundTrip() throws {
        let vector = Vec2(x: 1.5, z: -2.25)
        let data = try JSONEncoder().encode(vector)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Double])
        #expect(Set(object.keys) == ["x", "z"])
        #expect(try JSONDecoder().decode(Vec2.self, from: data) == vector)
    }
}
