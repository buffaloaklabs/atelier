import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What the taste log keeps of a layout (decision 1243).
struct TasteSnapshotTests {
    @Test func aSnapshotHoldsReadingsAndScoresOnly() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        // A style changes neither the plain score nor the rules' scores.
        layout.provenance.profileID = "japandi"
        let prepared = try PreparedRoom(room)
        let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let snapshot = try TasteSnapshot.make(room: room, layout: layout)
        #expect(snapshot.digest == TasteSnapshot.digest(of: layout))
        #expect(snapshot.profileID == "japandi")
        #expect(snapshot.readings == TendencyReadings.measure(layout, in: prepared))
        #expect(snapshot.plainScore == report.softScore)

        let soft = report.summaries.filter { $0.severity != .hard }
        let judged = soft.filter { $0.score != nil }
        #expect(!judged.isEmpty)
        #expect(snapshot.ruleScores == Dictionary(uniqueKeysWithValues: judged.map { ($0.ruleID.rawValue, $0.score!) }))
        #expect(snapshot.ruleScores.count < report.summaries.count)

        let text = String(decoding: try ContractCoding.encoder.encode(snapshot), as: UTF8.self)
        for name in layout.items.map(\.id) + room.walls.map(\.id) + room.openings.map(\.id) {
            #expect(!text.contains(name), "\(name)")
        }
        for field in ["position", "yawDegrees", "outline", "rationale"] { #expect(!text.contains(field), "\(field)") }
    }

    @Test func theDigestChangesWithAnEditAndNotWithReencoding() throws {
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let digest = TasteSnapshot.digest(of: layout)
        #expect(digest.count == 64)
        let again = try ContractCoding.decoder.decode(Layout.self, from: ContractCoding.encoder.encode(layout))
        #expect(TasteSnapshot.digest(of: again) == digest)
        var edited = layout
        edited.items[0].position.x += 0.01
        #expect(TasteSnapshot.digest(of: edited) != digest)
    }

    /// Ignoring a finding is not a new opinion of the layout, and the plain score stays on one scale (decision 1243).
    @Test func ignoringAFindingChangesNeitherTheDigestNorTheScores() throws {
        for (variant, rule) in [("chair-in-door-swing", "doorSwingClear"), ("no-lamps", "lightingLayers")] {
            let (room, plain) = try IgnoredFixture.livingRect(variant)
            var ignored = plain
            ignored.ignoredFindings = [
                try IgnoredFixture.ignore(RuleID(rawValue: rule), in: room, plain, note: "It is fine.")
            ]
            ignored.schemaVersion = Layout.ignoredFindingsSchemaVersion
            #expect(TasteSnapshot.digest(of: ignored) == TasteSnapshot.digest(of: plain))
            #expect(
                try TasteSnapshot.make(room: room.room, layout: ignored)
                    == TasteSnapshot.make(room: room.room, layout: plain))
        }
    }

    @Test func aLayoutThatDoesNotValidateHasNoSnapshot() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items[1].id = layout.items[0].id
        #expect(throws: ValidationError.self) { try TasteSnapshot.make(room: room, layout: layout) }
    }

    @Test func aHouseIsNamedByADigest() {
        let key = TasteHouseKey.of(houseName: "Made-up House")
        #expect(key == "6e26d9f24043a1bf")
        #expect(TasteHouseKey.of(houseName: "Made-up House 2") != key)
    }
}
