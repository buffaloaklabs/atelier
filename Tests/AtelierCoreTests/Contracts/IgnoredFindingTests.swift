import Foundation
import Testing

@testable import AtelierCore

/// A finding the owner ignores, stored on the layout (decisions 1402 and 1403).
struct IgnoredFindingTests {
    static let layoutCases: [(room: String, variant: String)] = fixtureCatalog.rooms().flatMap { room in
        fixtureCatalog.layouts(forRoom: room).map { (room, $0) }
    }

    /// The door-swing failure of `living-rect/chair-in-door-swing`, with its identity.
    static func doorSwing() throws -> (finding: RuleFinding, identity: FindingIdentity) {
        let report = try fixtureReport("living-rect", "chair-in-door-swing")
        let index = try #require(report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        return (report.findings[index], try #require(report.findingIdentities[index]))
    }

    /// `living-rect/chair-in-door-swing` with its door-swing failure ignored, validated.
    static func ignoredLayout() throws -> (room: Room, plain: Layout, ignored: Layout) {
        let room = try fixtureCatalog.room("living-rect")
        let plain = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let (finding, identity) = try doorSwing()
        var layout = plain
        layout.ignoredFindings = [
            try #require(IgnoredFinding(finding, identity: identity, note: nil, at: Samples.date))
        ]
        return (room, plain, try layout.validated(in: room))
    }

    static func identity(_ ruleID: RuleID, key: String = "", items: [String] = []) -> FindingIdentity {
        FindingIdentity(ruleID: ruleID, key: key, itemIDs: items, openingIDs: [], featureIDs: [])
    }

    static func issues(_ layout: Layout) -> [ValidationIssue] {
        do {
            _ = try layout.validated(in: Samples.room)
            return []
        } catch {
            return error.issues
        }
    }

    // MARK: The layout's version

    @Test func aLayoutWithoutIgnoresEncodesAsBefore() throws {
        #expect(!Self.layoutCases.isEmpty)
        for (roomName, variant) in Self.layoutCases {
            let stored = try Data(contentsOf: fixtureCatalog.layoutURL(room: roomName, variant: variant))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: stored)
            #expect(layout.ignoredFindings == nil, "\(roomName)/\(variant)")
            let encoded = try ContractCoding.encoder.encode(layout)
            #expect(!String(decoding: encoded, as: UTF8.self).contains("ignoredFindings"))
            #expect(try ContractCoding.decoder.decode(Layout.self, from: encoded) == layout)
            let room = try fixtureCatalog.room(roomName)
            var empty = layout
            empty.ignoredFindings = []
            let validated = try empty.validated(in: room)
            #expect(validated.ignoredFindings == nil, "\(roomName)/\(variant)")
            #expect(validated.schemaVersion == layout.schemaVersion, "\(roomName)/\(variant)")
            #expect(try ContractCoding.encoder.encode(validated) == encoded, "\(roomName)/\(variant)")
        }
    }

    @Test func anIgnoreRaisesTheLayoutsVersion() throws {
        #expect(Layout.currentSchemaVersion == Layout.ignoredFindingsSchemaVersion)
        let (_, plain, ignored) = try Self.ignoredLayout()
        #expect(plain.schemaVersion < Layout.ignoredFindingsSchemaVersion)
        #expect(ignored.schemaVersion == Layout.ignoredFindingsSchemaVersion)
        #expect(ignored.lowestSchemaVersion == Layout.ignoredFindingsSchemaVersion)
        let restored = ignored.withoutIgnoredFindings()
        #expect(restored.ignoredFindings == nil)
        #expect(restored.schemaVersion == plain.schemaVersion)
        #expect(restored == plain)
        // `init` writes the version that holds what it is given.
        let built = Layout(
            id: plain.id, roomID: plain.roomID, name: plain.name, items: plain.items, zones: plain.zones,
            provenance: plain.provenance, ignoredFindings: ignored.ignoredFindings)
        #expect(built.schemaVersion == Layout.ignoredFindingsSchemaVersion)
        var newer = ignored
        newer.schemaVersion = Layout.currentSchemaVersion + 1
        #expect(throws: ValidationError.self) { try newer.validated(in: Samples.room) }
    }

    /// Review Focus: a layout written with ignores, opened after every ignore is restored, is saved at its old version
    /// with no `ignoredFindings` key.
    @Test func restoringEveryIgnoreReturnsTheOldVersion() throws {
        let (room, plain, ignored) = try Self.ignoredLayout()
        let written = try ContractCoding.encoder.encode(ignored)
        #expect(String(decoding: written, as: UTF8.self).contains("\"ignoredFindings\""))
        var reopened = try ContractCoding.decoder.decode(Layout.self, from: written)
        #expect(reopened == ignored)
        reopened.ignoredFindings?.removeAll()
        let saved = try reopened.validated(in: room)
        let encoded = try ContractCoding.encoder.encode(saved)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("ignoredFindings"))
        #expect(saved.schemaVersion == plain.schemaVersion)
        #expect(encoded == (try ContractCoding.encoder.encode(plain)))
    }

    // MARK: Which findings can be ignored

    @Test func anIgnoreIsMadeOnlyFromAFindingThatLosesSomething() throws {
        let report = try fixtureReport("living-rect", "chair-in-door-swing")
        let anyIdentity = Self.identity("containment")
        let passingHard = try #require(report.findings.first { $0.severity == .hard && $0.status == .pass })
        #expect(IgnoredFinding(passingHard, identity: anyIdentity, note: nil, at: Samples.date) == nil)
        #expect(!passingHard.canBeIgnored)
        let softAtOne = try #require(report.findings.first { $0.severity != .hard && $0.score == 1 })
        #expect(IgnoredFinding(softAtOne, identity: anyIdentity, note: nil, at: Samples.date) == nil)
        let notApplicable = try #require(report.findings.first { $0.status == .notApplicable })
        #expect(IgnoredFinding(notApplicable, identity: anyIdentity, note: nil, at: Samples.date) == nil)

        let infinite = RuleFinding(
            ruleID: "doorSwingClear", status: .fail, severity: .hard, itemIDs: ["armchair-1"], openingIDs: ["door-1"],
            measurements: [
                RuleMeasurement(
                    key: "swingReach", name: "reach into the swing", value: .infinity, unit: .meters,
                    acceptable: 0...0)
            ],
            message: "Lounge chair is in the swing of door-1.")
        #expect(infinite.status == .fail)
        let swingIdentity = FindingIdentity(
            ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: [])
        #expect(IgnoredFinding(infinite, identity: swingIdentity, note: nil, at: Samples.date) == nil)

        // The room has no door or passage: nothing a layout does can accept it.
        let noEntry = RuleFinding(
            ruleID: "passageConnectivity", status: .fail, severity: .hard, itemIDs: ["sofa-1"],
            message: "Nothing can be reached: the room has no door or passage.")
        let noEntryIdentity = try #require(FindingIdentity(subjectOf: noEntry))
        #expect(IgnoredFinding(noEntry, identity: noEntryIdentity, note: nil, at: Samples.date) == nil)
        #expect(!noEntry.canBeIgnored)

        let (finding, identity) = try Self.doorSwing()
        #expect(finding.canBeIgnored)
        let ignore = try #require(IgnoredFinding(finding, identity: identity, note: nil, at: Samples.date))
        #expect(ignore.identity == identity)
        #expect(ignore.acceptedItemIDs == ["armchair-1"])
        #expect(ignore.acceptedOpeningIDs == [])
        let reach = try #require(finding.measurements.first { $0.key == "swingReach" })
        #expect(ignore.value == reach.value)
        #expect(ignore.unit == .meters)
        #expect(ignore.score == nil)
        #expect(ignore.ignoredAt == Samples.date)
        #expect(ignore.note == nil)
    }

    @Test func noEntryFindingOfARoomWithoutADoorCannotBeIgnored() throws {
        var room = Samples.room
        room.openings.removeAll { $0.kind == .door || $0.kind == .passage }
        room = try room.validated()
        let report = RuleCatalog.standard.evaluate(room: room, layout: try Samples.layout.validated(in: room))
        let index = try #require(report.findings.firstIndex { $0.ruleID == "passageConnectivity" })
        let finding = report.findings[index]
        #expect(finding.status == .fail)
        #expect(finding.openingIDs.isEmpty)
        let identity = try #require(report.findingIdentities[index])
        #expect(IgnoredFinding(finding, identity: identity, note: nil, at: Samples.date) == nil)
    }

    @Test func aMarkedDownOrDeferredSoftFindingCanBeIgnored() throws {
        let report = try fixtureReport("living-rect", "no-lamps")
        let index = try #require(
            report.findings.firstIndex { $0.severity != .hard && $0.status == .pass && ($0.score ?? 1) < 1 })
        let finding = report.findings[index]
        let identity = try #require(report.findingIdentities[index])
        let ignore = try #require(IgnoredFinding(finding, identity: identity, note: "  Fine.\n", at: Samples.date))
        #expect(ignore.score == finding.score)
        #expect(ignore.note == "Fine.")
        #expect(IgnoredFinding(finding, identity: identity, note: " \n ", at: Samples.date)?.note == nil)
        let long = String(repeating: "a", count: IgnoredFinding.maximumNoteLength + 20)
        #expect(
            IgnoredFinding(finding, identity: identity, note: long, at: Samples.date)?.note?.count
                == IgnoredFinding.maximumNoteLength)

        var deferred = finding
        deferred.status = .deferred
        #expect(deferred.canBeIgnored)
        #expect(IgnoredFinding(deferred, identity: identity, note: nil, at: Samples.date) != nil)

        let failing = try #require(report.findings.first { $0.ruleID == "lightingLayers" && $0.status == .fail })
        #expect(failing.canBeIgnored)
        let lightingIdentity = try #require(FindingIdentity(subjectOf: failing))
        let lighting = try #require(IgnoredFinding(failing, identity: lightingIdentity, note: nil, at: Samples.date))
        // `lightingLayers` reads its items as a hit set.
        #expect(lighting.identity.itemIDs == [])
        #expect(lighting.acceptedItemIDs == ["reading-chair-1"])
        #expect(lighting.value == nil)
        #expect(lighting.unit == nil)
        #expect(lighting.score == 0)
    }

    @Test func theValueIsTheMeasurementFurthestOutsideItsRange() throws {
        let finding = RuleFinding(
            ruleID: "doorSwingClear", status: .fail, severity: .hard, itemIDs: ["b", "a"], openingIDs: ["door-1"],
            measurements: [
                RuleMeasurement(key: "swingReach", name: "a", value: 0.1, unit: .meters, acceptable: 0...0),
                RuleMeasurement(key: "other", name: "x", value: 5, unit: .meters, acceptable: 0...0),
                RuleMeasurement(key: "swingReach", name: "b", value: 0.3, unit: .meters, acceptable: 0...0),
                RuleMeasurement(key: "swingReach", name: "c", value: 0.2, unit: .meters, acceptable: 0...0),
            ],
            message: "Two chairs are in the swing.")
        let identity = try #require(FindingIdentity(subjectOf: finding))
        let ignore = try #require(IgnoredFinding(finding, identity: identity, note: nil, at: Samples.date))
        #expect(ignore.value == 0.3)
        #expect(ignore.acceptedItemIDs == ["a", "b"])
    }

    @Test func anIdentityOfAnotherRuleMakesNoIgnore() throws {
        let (finding, _) = try Self.doorSwing()
        #expect(IgnoredFinding(finding, identity: Self.identity("containment"), note: nil, at: Samples.date) == nil)
    }

    // MARK: Validation

    @Test func validationReportsAMalformedIgnore() {
        let valid = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: []),
            acceptedItemIDs: ["sofa-1"], value: 0.1, unit: .meters, ignoredAt: Samples.date)
        func found(_ ignores: [IgnoredFinding]) -> Set<String> {
            var layout = Samples.layout
            layout.ignoredFindings = ignores
            return Set(Self.issues(layout).map(\.path))
        }
        #expect(found([valid]).isEmpty)

        var unknownRule = valid
        unknownRule.identity.ruleID = "notARule"
        #expect(found([unknownRule]) == ["/ignoredFindings/0/identity/ruleID"])

        #expect(found([valid, valid]) == ["/ignoredFindings/1/identity"])

        var infiniteValue = valid
        infiniteValue.value = .infinity
        #expect(found([infiniteValue]) == ["/ignoredFindings/0/value"])

        var nanScore = valid
        nanScore.score = .nan
        #expect(found([nanScore]) == ["/ignoredFindings/0/score"])

        var noUnit = valid
        noUnit.unit = nil
        #expect(found([noUnit]) == ["/ignoredFindings/0/unit"])

        var unsorted = valid
        unsorted.identity.itemIDs = ["tv-1", "sofa-1"]
        unsorted.identity.openingIDs = ["window-1", "door-1"]
        unsorted.identity.featureIDs = ["z", "a"]
        unsorted.acceptedItemIDs = ["tv-1", "sofa-1"]
        unsorted.acceptedOpeningIDs = ["window-1", "door-1"]
        #expect(
            found([unsorted]) == [
                "/ignoredFindings/0/identity/itemIDs", "/ignoredFindings/0/identity/openingIDs",
                "/ignoredFindings/0/identity/featureIDs", "/ignoredFindings/0/acceptedItemIDs",
                "/ignoredFindings/0/acceptedOpeningIDs",
            ])

        var negative = valid
        negative.identity.occurrence = -1
        #expect(found([negative]) == ["/ignoredFindings/0/identity/occurrence"])

        var longNote = valid
        longNote.note = String(repeating: "a", count: IgnoredFinding.maximumNoteLength + 1)
        #expect(found([longNote]) == ["/ignoredFindings/0/note"])
        longNote.note = String(repeating: "a", count: IgnoredFinding.maximumNoteLength)
        #expect(found([longNote]).isEmpty)
    }

    @Test func anIgnoreNamingNothingIsValid() throws {
        var layout = Samples.layout
        layout.ignoredFindings = [
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-9"], featureIDs: []),
                acceptedItemIDs: ["gone-1"], acceptedOpeningIDs: [], value: 0.1, unit: .meters,
                ignoredAt: Samples.date),
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "fireplaceClear", key: "", itemIDs: ["nothing-1"], openingIDs: [], featureIDs: ["f-9"]),
                ignoredAt: Samples.date),
        ]
        let valid = try layout.validated(in: Samples.room)
        #expect(valid.ignoredFindings == layout.ignoredFindings)
        #expect(valid.schemaVersion == Layout.ignoredFindingsSchemaVersion)
    }

    // MARK: Coding

    @Test func theSampleRoundTripsAndMatchesItsSchema() throws {
        let sample = Samples.layoutWithIgnores
        let data = try ContractCoding.encoder.encode(sample)
        let text = String(decoding: data, as: UTF8.self)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == sample)
        #expect(try sample.validated(in: Samples.room) == sample)
        // Empty lists, a nil value, unit, score or note and a zero occurrence are left out.
        #expect(text.contains("\"occurrence\" : 1"))
        #expect(!text.contains("\"acceptedOpeningIDs\""))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let ignores = try #require(object["ignoredFindings"] as? [[String: Any]])
        #expect(Set(ignores[1].keys) == ["identity", "score", "ignoredAt"])
    }

    @Test func aSchemaRefusesAnEmptyListOfIgnores() throws {
        var sample = Samples.layoutWithIgnores
        sample.ignoredFindings = []
        let data = try ContractCoding.encoder.encode(sample)
        #expect(
            !JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
    }
}
