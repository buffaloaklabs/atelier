import Foundation
import Testing

@testable import AtelierCore

/// `Room.ceilingPeakHeight`: a vaulted room's highest point, which openings may reach (decision 364). Made-up rooms.
struct CeilingPeakTests {
    /// A made-up 4 × 3 m room with a 2.24 m wall height and a window whose top reaches 2.93 m under its vault.
    private func vaulted(peak: Double? = nil) -> Room {
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 3), Vec2(x: 4, z: 3), Vec2(x: 4, z: 0)]
        let walls = (0..<4).map { index in
            Wall(id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % 4], height: 2.24)
        }
        return Room(
            id: "made-up-studio", name: "Made-up Studio", roomType: .unspecified, outline: outline,
            ceilingHeight: 2.24, walls: walls,
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 0.5, width: 0.8, sillHeight: 0, height: 2.0),
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-2", offset: 1, width: 0.78, sillHeight: 1.08,
                    height: 1.85),
            ],
            fixedFeatures: [],
            provenance: CaptureProvenance(source: .magicPlan, capturedAt: Date(timeIntervalSince1970: 0)),
            ceilingPeakHeight: peak)
    }

    @Test func anOpeningAboveTheCeilingNeedsAPeak() throws {
        #expect(throws: ValidationError.self) { try vaulted().validated() }
        #expect(throws: ValidationError.self) { try vaulted(peak: 2.5).validated() }
        let room = try vaulted(peak: 3.35).validated()
        #expect(room.ceilingPeakHeight == 3.35)
    }

    @Test func aPeakBelowTheCeilingIsRefused() {
        #expect {
            try vaulted(peak: 2.0).validated()
        } throws: { error in
            (error as? ValidationError)?.issues.contains { $0.path == "/ceilingPeakHeight" } == true
        }
    }

    @Test func answeringAPeakClearsTheProblem() throws {
        let found = vaulted()
        #expect(!found.normalized().issues.isEmpty)
        let fixed = try found.applying(.ceilingPeak(3.35))
        #expect(fixed.normalized().issues.isEmpty)
        #expect(try found.answering(.ceilingPeak(3.35)).ceilingPeakHeight == 3.35)
        // Below the window's top, or the ceiling, is refused.
        #expect {
            try found.applying(.ceilingPeak(2.5))
        } throws: { error in
            if case RoomAnswerError.peakOutOfRange(_, let lowest, _) = error {
                abs(lowest - 2.93) < 1e-9
            } else {
                false
            }
        }
        #expect(throws: RoomAnswerError.self) { try found.applying(.ceilingPeak(.nan)) }
        // Clearing it brings the problem back.
        #expect(throws: RoomAnswerError.self) { try fixed.answering(.ceilingPeak(nil)) }
    }

    @Test func withAPeakTheCeilingMayBeLowered() throws {
        let room = try vaulted(peak: 3.35).validated()
        let lowered = try room.answering(.ceilingHeight(2.1))
        #expect(lowered.ceilingHeight == 2.1 && lowered.walls.allSatisfy { $0.height == 2.1 })
        #expect(throws: RoomAnswerError.self) { try room.answering(.ceilingHeight(3.4)) }
    }

    @Test func aPeakRoundTripsAndIsVersionTwo() throws {
        let room = try vaulted(peak: 3.35).validated()
        #expect(room.schemaVersion == 2 && Room.currentSchemaVersion == 2)
        let data = try ContractCoding.encoder.encode(room)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
        var newer = room
        newer.schemaVersion = 3
        #expect(throws: ValidationError.self) { try newer.validated() }
        let flat = try ContractCoding.encoder.encode(try vaulted(peak: nil).answering(.ceilingHeight(3.0)))
        #expect(!String(decoding: flat, as: UTF8.self).contains("ceilingPeakHeight"))
    }
}
