import Foundation
import Testing

@testable import AtelierCore

struct ExtractionSummaryTests {
    @Test func listsWallsPerimeterAreaCeilingAndOpeningsInFeetAndMeters() throws {
        let fixture = try fixtureRoom("living-rect")
        let bundle = SyntheticCapture.visionBundle(
            from: fixture, worldFromRoom: awkwardPlacement, noise: .clean, seed: 1)
        let extracted = try VisionCaptureExtractor().extract(bundle, name: fixture.name)
        let lines = ExtractionSummary.lines(extracted)

        #expect(lines[0] == "Walls, in order counterclockwise as seen from above:")
        let wallLines = lines.filter { $0.hasPrefix("  wall-") }
        #expect(wallLines.count == 4)
        // 4.27 m is 168.1″ and 4.88 m is 192.1″.
        #expect(wallLines.filter { $0.hasSuffix(": 14′ 0″ (4.270 m)") }.count == 2, "\(wallLines)")
        #expect(wallLines.filter { $0.hasSuffix(": 16′ 0″ (4.880 m)") }.count == 2, "\(wallLines)")
        // Perimeter 18.3 m is 720.5″; area 20.8376 m² is 224.3 sq ft; ceiling 2.44 m is 96.1″.
        #expect(
            lines.contains("Perimeter 60′ ½″ (18.300 m), floor area 224.3 sq ft (20.84 m²), ceiling 8′ 0″ (2.440 m)."),
            "\(lines)")
        #expect(lines.contains("Openings (offset from the wall's start to the opening's near edge):"))
        let door = try #require(lines.first { $0.contains(": door on wall-") })
        // The door is 0.30 m (11.8″) from its wall's start and 0.91 m (35.8″) wide.
        #expect(door.hasSuffix(", offset 1′ 0″ (0.300 m), width 3′ 0″ (0.910 m)"), "\(door)")
        #expect(lines.filter { $0.contains(": window on wall-") }.count == 2)
        #expect(lines.last == "Floor height from the largest floor plane, floor.")
    }

    @Test func saysWhenThereAreNoOpenings() throws {
        var fixture = try fixtureRoom("living-rect")
        fixture.openings = []
        let extracted = try RoomPlanExtractor(capturedAt: fixture.provenance.capturedAt).extract(
            SyntheticCapture.roomPlan(from: fixture, worldFromRoom: awkwardPlacement, noise: .clean, seed: 1),
            name: fixture.name)
        let lines = ExtractionSummary.lines(extracted)
        #expect(lines.contains("Openings: none."))
        #expect(lines.last == "Floor height from the largest floor surface.")
    }
}
