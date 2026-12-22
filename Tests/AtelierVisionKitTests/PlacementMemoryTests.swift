import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// Placement records in `placements.json` on the headset (decision 1298).
struct PlacementMemoryTests {
    private let at = Date(timeIntervalSince1970: 1_797_000_000)

    private func touchRecord(_ itemID: String = "armchair-1") -> PlacementRecord {
        PlacementRecord(
            itemID: itemID, status: .placed, confirmedBy: .owner,
            measured: PlacementPose(
                center: Vec2(x: 1.25, z: 2.5), yawDegrees: 90, elevation: 1.1, tiltDegrees: -0.5),
            source: .touch, precision: 0.01, at: at,
            designed: PlacementPose(center: Vec2(x: 1.2, z: 2.5), yawDegrees: 90, elevation: 1.12, tiltDegrees: 0),
            anyway: false)
    }

    private func skippedRecord() -> PlacementRecord {
        PlacementRecord(
            itemID: "rug-1", status: .skipped, confirmedBy: .owner, measured: nil, source: .none, precision: 0,
            at: at.addingTimeInterval(60), designed: PlacementPose(center: Vec2(x: 2, z: 2), yawDegrees: 0),
            anyway: false)
    }

    private func anywayRecord() -> PlacementRecord {
        PlacementRecord(
            itemID: "sofa-1", status: .placed, confirmedBy: .owner, measured: nil, source: .none, precision: 0,
            at: at.addingTimeInterval(120), designed: PlacementPose(center: Vec2(x: 3, z: 4), yawDegrees: 180),
            anyway: true)
    }

    @Test func recordsRoundTrip() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        #expect(memory.file.lastPathComponent == "placements.json")
        #expect(memory.records(forRoom: "living-rect", layout: "good").isEmpty)
        let records = [touchRecord(), skippedRecord(), anywayRecord()]
        try memory.save(records, forRoom: "living-rect", layout: "good", at: at)
        #expect(memory.records(forRoom: "living-rect", layout: "good") == records)
        let text = try #require(String(data: Data(contentsOf: memory.file), encoding: .utf8))
        #expect(text.contains(#""living-rect/good""#))
        #expect(text.contains(#""version":1"#))
    }

    @Test func aTimeKeepsItsPartOfASecond() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        var record = touchRecord()
        record.at = at.addingTimeInterval(0.25)
        try memory.save([record], forRoom: "living-rect", layout: "good", at: at.addingTimeInterval(0.5))
        #expect(memory.records(forRoom: "living-rect", layout: "good") == [record])
    }

    @Test(arguments: ["2026-12-20T10:00:00Z", "2026-12-20T10:00:00.250Z"])
    func aFilesTimesMayBeWholeSecondsOrNot(time: String) throws {
        let memory = PlacementMemory(folder: try visionFolder())
        let json = #"""
            {"version": 1, "layouts": {"living-rect/good": {"savedAt": "\#(time)", "records": [
              {"itemID": "armchair-1", "status": "placed", "confirmedBy": "owner",
               "measured": {"center": {"x": 1, "z": 2}},
               "source": "touch", "precision": 0.01, "at": "\#(time)",
               "designed": {"center": {"x": 1, "z": 2}}, "anyway": false}
            ]}}}
            """#
        try Data(json.utf8).write(to: memory.file)
        let expected = 1_797_760_800 + (time.contains(".") ? 0.25 : 0)
        let record = try #require(memory.records(forRoom: "living-rect", layout: "good").first)
        #expect(record.at == Date(timeIntervalSince1970: expected))
    }

    @Test func layoutsAreKeptApart() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        try memory.save([touchRecord()], forRoom: "living-rect", layout: "good", at: at)
        try memory.save([skippedRecord()], forRoom: "living-rect", layout: "no-lamps", at: at)
        try memory.save([anywayRecord()], forRoom: "bedroom-rect", layout: "good", at: at)
        #expect(memory.records(forRoom: "living-rect", layout: "good") == [touchRecord()])
        #expect(memory.records(forRoom: "living-rect", layout: "no-lamps") == [skippedRecord()])
        #expect(memory.records(forRoom: "bedroom-rect", layout: "good") == [anywayRecord()])
    }

    @Test func anEmptyListRemovesTheLayout() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        try memory.save([touchRecord()], forRoom: "living-rect", layout: "good", at: at)
        try memory.save([skippedRecord()], forRoom: "living-rect", layout: "no-lamps", at: at)
        try memory.save([], forRoom: "living-rect", layout: "good", at: at)
        #expect(memory.records(forRoom: "living-rect", layout: "good").isEmpty)
        #expect(memory.records(forRoom: "living-rect", layout: "no-lamps") == [skippedRecord()])
        let text = try #require(String(data: Data(contentsOf: memory.file), encoding: .utf8))
        #expect(!text.contains("living-rect/good"))
    }

    @Test func oneBadRecordCostsOneRecord() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        let json = #"""
            {"version": 1, "layouts": {"living-rect/good": {"savedAt": "2026-12-20T10:00:00Z", "records": [
              {"itemID": "armchair-1", "status": "placed", "confirmedBy": "owner",
               "measured": {"center": {"x": 1, "z": 2}, "yawDegrees": 90},
               "source": "touch", "precision": 0.01, "at": "2026-12-20T10:00:00Z",
               "designed": {"center": {"x": 1, "z": 2}, "yawDegrees": 90}, "anyway": false},
              {"itemID": "armchair-2", "status": "placed", "confirmedBy": "owner",
               "measured": {"center": {"x": 1, "z": 2}},
               "source": "sonar", "precision": 0.01, "at": "2026-12-20T10:00:00Z",
               "designed": {"center": {"x": 1, "z": 2}}, "anyway": false},
              {"itemID": "sofa-1", "status": "placed", "confirmedBy": "owner",
               "measured": {"center": "here"},
               "source": "touch", "precision": 0.01, "at": "2026-12-20T10:00:00Z",
               "designed": {"center": {"x": 1, "z": 2}}, "anyway": false}
            ]}}}
            """#
        try Data(json.utf8).write(to: memory.file)
        let records = memory.records(forRoom: "living-rect", layout: "good")
        #expect(records.map(\.itemID) == ["armchair-1"])
        #expect(records.first?.measured == PlacementPose(center: Vec2(x: 1, z: 2), yawDegrees: 90))
    }

    @Test func aDamagedFileReadsAsEmpty() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        try Data("{not json".utf8).write(to: memory.file)
        #expect(memory.records(forRoom: "living-rect", layout: "good").isEmpty)
        try memory.save([touchRecord()], forRoom: "living-rect", layout: "good", at: at)
        #expect(memory.records(forRoom: "living-rect", layout: "good") == [touchRecord()])
    }

    @Test func aNewerFileIsNotOverwritten() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        let json = #"""
            {"version": 2, "layouts": {"living-rect/good": {"savedAt": "2026-12-20T10:00:00Z", "records": [
              {"itemID": "armchair-1", "status": "placed", "confirmedBy": "owner",
               "measured": {"center": {"x": 1, "z": 2}},
               "source": "touch", "precision": 0.01, "at": "2026-12-20T10:00:00Z",
               "designed": {"center": {"x": 1, "z": 2}}, "anyway": false}
            ]}}}
            """#
        let bytes = Data(json.utf8)
        try bytes.write(to: memory.file)
        #expect(memory.records(forRoom: "living-rect", layout: "good").isEmpty)
        #expect(throws: PlacementMemoryError.newerFile) {
            try memory.save([touchRecord()], forRoom: "living-rect", layout: "good", at: at)
        }
        #expect(try Data(contentsOf: memory.file) == bytes)
    }

    @Test func theOldestLayoutsAreDroppedPastFifty() throws {
        let memory = PlacementMemory(folder: try visionFolder())
        let count = PlacementMemory.maximumLayouts + 2
        // Saved out of order, so the dropped ones are the oldest by `savedAt`, not the first saved.
        for index in (0..<count).reversed() {
            try memory.save(
                [touchRecord()], forRoom: "room-\(index)", layout: "good", at: at.addingTimeInterval(Double(index)))
        }
        #expect(memory.records(forRoom: "room-0", layout: "good").isEmpty)
        #expect(memory.records(forRoom: "room-1", layout: "good").isEmpty)
        for index in 2..<count {
            #expect(memory.records(forRoom: "room-\(index)", layout: "good") == [touchRecord()])
        }
    }

    @Test func aMissingFolderIsCreatedOnSave() throws {
        let folder = try visionFolder().appending(path: "nested/support", directoryHint: .isDirectory)
        let memory = PlacementMemory(folder: folder)
        #expect(memory.records(forRoom: "living-rect", layout: "good").isEmpty)
        try memory.save([touchRecord()], forRoom: "living-rect", layout: "good", at: at)
        #expect(FileManager.default.fileExists(atPath: memory.file.path(percentEncoded: false)))
        #expect(memory.records(forRoom: "living-rect", layout: "good") == [touchRecord()])
    }
}
