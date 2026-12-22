import Foundation
import Testing

@testable import AtelierCore

/// `ignoreFinding` and `restoreFinding`: a finding ignored and restored through the validator, the refusals, the ignores
/// a removed or placed item drops, and their history version (decision 1404).
struct EditApplierIgnoreTests {
    /// `living-rect/chair-in-door-swing`, whose `armchair-1` stands in the swing, and the ignore of that failure.
    private func chairInSwing() throws -> (PreparedRoom, Layout, IgnoredFinding) {
        let (room, layout) = try IgnoredReportTests.livingRect("chair-in-door-swing")
        return (room, layout, try IgnoredReportTests.ignore("doorSwingClear", in: room, layout))
    }

    private func refusals(_ operations: [EditOperation], _ layout: Layout, _ room: PreparedRoom) -> [RefusedEdit] {
        let result = EditApplier.apply(operations, to: layout, in: room)
        #expect(result.applied.isEmpty)
        #expect(result.layout == layout)
        return result.refused
    }

    @Test func ignoringAddsTheRecordAndMovesNothing() throws {
        let (room, layout, ignore) = try chairInSwing()
        let result = EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room)
        #expect(result.applied == [0] && result.refused.isEmpty && result.issues.isEmpty)
        let edited = try #require(result.layout)
        #expect(edited.ignoredFindings == [ignore])
        #expect(edited.items == layout.items)
        #expect(edited.schemaVersion == Layout.ignoredFindingsSchemaVersion)
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: edited).isValid)
    }

    @Test func ignoringTwiceKeepsOneRecordWithTheNewNote() throws {
        let (room, layout, ignore) = try chairInSwing()
        let other = try IgnoredReportTests.ignore("containment", in: room, tooFarOut(layout)) {
            $0.itemIDs == ["plant-1"]
        }
        let first = try #require(
            EditApplier.apply([.ignoreFinding(ignore), .ignoreFinding(other)], to: layout, in: room).layout)
        // Read from the report that already marks the finding `ignored`, as the studio does.
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: first)
        let finding = try #require(report.finding(ignore.identity))
        #expect(finding.status == .ignored)
        let again = try #require(
            IgnoredFinding(finding, identity: ignore.identity, note: "It opens halfway.", at: Samples.date))
        let second = try #require(EditApplier.apply([.ignoreFinding(again)], to: first, in: room).layout)
        #expect(second.ignoredFindings == [again, other])
        #expect(again.value == ignore.value && again.acceptedItemIDs == ignore.acceptedItemIDs)
    }

    private func tooFarOut(_ layout: Layout) throws -> Layout {
        var layout = layout
        let index = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        layout.items[index].position.x += 0.4
        return layout
    }

    @Test func restoringRemovesIt() throws {
        let (room, layout, ignore) = try chairInSwing()
        let ignored = try #require(EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room).layout)
        let result = EditApplier.apply([.restoreFinding(ignore.identity)], to: ignored, in: room)
        #expect(result.applied == [0] && result.refused.isEmpty)
        let restored = try #require(result.layout)
        #expect(restored.ignoredFindings == nil)
        #expect(restored.schemaVersion == layout.schemaVersion)
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: restored).isValid)
    }

    @Test func restoringWhatIsNotIgnoredIsRefused() throws {
        let (room, layout, ignore) = try chairInSwing()
        #expect(refusals([.restoreFinding(ignore.identity)], layout, room).map(\.reason) == [.notIgnored])
        let twice = EditApplier.apply(
            [.ignoreFinding(ignore), .restoreFinding(ignore.identity), .restoreFinding(ignore.identity)], to: layout,
            in: room)
        #expect(twice.applied == [0, 1])
        #expect(twice.refused.map(\.reason) == [.notIgnored])
        #expect(twice.layout?.ignoredFindings == nil)
    }

    @Test func anIgnoreOfALockedItemsFindingApplies() throws {
        let (room, unlocked, _) = try chairInSwing()
        var layout = unlocked
        for index in layout.items.indices { layout.items[index].locked = true }
        let ignore = try IgnoredReportTests.ignore("doorSwingClear", in: room, layout)
        let ignored = try #require(EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room).layout)
        #expect(ignored.ignoredFindings == [ignore])
        let restored = EditApplier.apply([.restoreFinding(ignore.identity)], to: ignored, in: room)
        #expect(restored.applied == [0])
    }

    @Test(arguments: ["item", "opening", "feature"])
    func anIgnoreNamingAnUnknownItemIsRefused(_ kind: String) throws {
        let (room, layout, original) = try chairInSwing()
        var ignore = original
        switch kind {
        case "item": ignore.identity.itemIDs = ["ghost-1"]
        case "opening": ignore.identity.openingIDs = ["ghost-1"]
        default: ignore.identity.featureIDs = ["ghost-1"]
        }
        let refused = refusals([.ignoreFinding(ignore)], layout, room)
        #expect(refused.map(\.reason) == [.unknownSubject])
        #expect(refused.first?.message.contains("'ghost-1'") == true)
    }

    @Test func anIgnoreOfAnUnknownRuleIsRefused() throws {
        let (room, layout, original) = try chairInSwing()
        var ignore = original
        ignore.identity.ruleID = "noSuchRule"
        #expect(refusals([.ignoreFinding(ignore)], layout, room).map(\.reason) == [.unknownRule])
    }

    @Test func aNonFiniteIgnoreIsRefused() throws {
        let (room, layout, original) = try chairInSwing()
        var value = original
        value.value = .infinity
        var score = original
        score.score = .nan
        #expect(
            refusals([.ignoreFinding(value), .ignoreFinding(score)], layout, room).map(\.reason) == [
                .notFinite, .notFinite,
            ])
    }

    /// With `placesAgain`, the same item placed again in the batch stands elsewhere and keeps its ignores; one that differs in more
    /// than its pose is new, and so is whatever follows it under that ID.
    @Test func anItemPlacedAgainKeepsItsIgnores() throws {
        let (room, layout, ignore) = try chairInSwing()
        let lamp = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "surfaceSupported", key: "", itemIDs: ["table-lamp-1"], openingIDs: [], featureIDs: []),
            ignoredAt: Samples.date)
        var ignored = layout
        ignored.ignoredFindings = [lamp, ignore]
        let chair = try #require(layout.item("armchair-1"))
        let raised = with(chair) { $0.elevation = 0.02 }
        func ignores(after operations: [EditOperation]) throws -> [IgnoredFinding]? {
            let result = EditApplier.apply(operations, to: ignored, in: room, placesAgain: true)
            #expect(result.refused.isEmpty, "\(result.refused)")
            return try #require(result.layout).ignoredFindings
        }
        let remove = EditOperation.remove(itemID: "armchair-1")
        #expect(try ignores(after: [remove, .place(item: raised)]) == [lamp, ignore])
        #expect(try ignores(after: [remove, .place(item: raised), remove, .place(item: chair)]) == [lamp, ignore])
        #expect(try ignores(after: [remove, .place(item: raised), remove]) == [lamp])

        // Another item under the ID, and then the first one again.
        let other = with(chair) { $0.name = "Made-up other chair" }
        #expect(try ignores(after: [remove, .place(item: other)]) == [lamp])
        #expect(try ignores(after: [remove, .place(item: other), remove, .place(item: other)]) == [lamp])
        #expect(try ignores(after: [remove, .place(item: other), remove, .place(item: chair)]) == [lamp])

        // A rider goes and comes back with its support.
        let table = try #require(layout.item("side-table-1"))
        let light = try #require(layout.item("table-lamp-1"))
        #expect(try ignores(after: [.remove(itemID: "side-table-1"), .place(item: table)]) == [ignore])
        #expect(
            try ignores(after: [.remove(itemID: "side-table-1"), .place(item: table), .place(item: light)])
                == [lamp, ignore])
    }

    private func with(_ item: PlacedItem, _ change: (inout PlacedItem) -> Void) -> PlacedItem {
        var item = item
        change(&item)
        return item
    }

    /// The chair is named only in the hit set, and the lamp rides on the table removed.
    @Test func removingAnItemDropsItsIgnores() throws {
        let (room, layout, swing) = try chairInSwing()
        let lamp = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "surfaceSupported", key: "", itemIDs: ["table-lamp-1"], openingIDs: [], featureIDs: []),
            ignoredAt: Samples.date)
        let ignored = try #require(
            EditApplier.apply([.ignoreFinding(swing), .ignoreFinding(lamp)], to: layout, in: room).layout)
        let withoutTable = try #require(
            EditApplier.apply([.remove(itemID: "side-table-1")], to: ignored, in: room).layout)
        #expect(withoutTable.item("table-lamp-1") == nil)
        #expect(withoutTable.ignoredFindings == [swing])
        let withoutChair = try #require(
            EditApplier.apply([.remove(itemID: "armchair-1")], to: withoutTable, in: room).layout)
        #expect(withoutChair.ignoredFindings == nil)
        #expect(withoutChair.schemaVersion == layout.schemaVersion)
    }

    @Test func aNewItemWithTheSameIDIsNotCovered() throws {
        let (room, layout, ignore) = try chairInSwing()
        let chair = try #require(layout.item("armchair-1"))
        let ignored = try #require(EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room).layout)
        let replaced = try #require(
            EditApplier.apply([.remove(itemID: "armchair-1"), .place(item: chair)], to: ignored, in: room).layout)
        #expect(replaced.ignoredFindings == nil)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: replaced)
        #expect(report.finding(ignore.identity)?.status == .fail)
        #expect(!report.isValid)
    }

    /// An ignore left over from an item the layout lacks never covers the item placed with its ID.
    @Test func placingAnItemDropsADormantIgnoreNamingIt() throws {
        let (room, layout, ignore) = try chairInSwing()
        let chair = try #require(layout.item("armchair-1"))
        var dormant = layout
        dormant.items.removeAll { $0.id == "armchair-1" }
        dormant.ignoredFindings = [ignore]
        let placed = try #require(EditApplier.apply([.place(item: chair)], to: dormant, in: room).layout)
        #expect(placed.ignoredFindings == nil)
        #expect(placed.schemaVersion == layout.schemaVersion)
    }

    @Test func movingAnItemKeepsItsIgnores() throws {
        let (room, layout, ignore) = try chairInSwing()
        let ignored = try #require(EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room).layout)
        let moved = try #require(
            EditApplier.apply([.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))], to: ignored, in: room)
                .layout)
        #expect(moved.ignoredFindings == [ignore])
    }

    /// The chair and `plant-2` both stand in the swing, and the failure is ignored with both accepted.
    private func chairAndPlantInSwing() throws -> (PreparedRoom, Layout, IgnoredFinding, plant: PlacedItem) {
        var (room, layout, _) = try chairInSwing()
        try IgnoredFindingMatchTests.addPlant("plant-2", x: 3.3, z: 0.8, to: &layout)
        let ignore = try IgnoredReportTests.ignore("doorSwingClear", in: room, layout)
        #expect(ignore.acceptedItemIDs == ["armchair-1", "plant-2"])
        let ignored = try #require(EditApplier.apply([.ignoreFinding(ignore)], to: layout, in: room).layout)
        return (room, ignored, ignore, try #require(layout.item("plant-2")))
    }

    /// Taking one of two accepted items out leaves the finding ignored, as decision 1406 has it, with the shorter list.
    @Test func removingOneAcceptedItemKeepsTheIgnore() throws {
        let (room, ignored, ignore, _) = try chairAndPlantInSwing()
        let edited = try #require(EditApplier.apply([.remove(itemID: "plant-2")], to: ignored, in: room).layout)
        var shorter = ignore
        shorter.acceptedItemIDs = ["armchair-1"]
        #expect(edited.ignoredFindings == [shorter])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: edited)
        #expect(report.finding(ignore.identity)?.status == .ignored)
        #expect(report.isValid)
    }

    @Test func anItemPlacedWithARemovedAcceptedIDBringsTheFindingBack() throws {
        let (room, ignored, ignore, plant) = try chairAndPlantInSwing()
        let edited = try #require(
            EditApplier.apply([.remove(itemID: "plant-2"), .place(item: plant)], to: ignored, in: room).layout)
        #expect(edited.ignoredFindings?.map(\.acceptedItemIDs) == [["armchair-1"]])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: edited)
        #expect(report.finding(ignore.identity)?.status == .fail)
        #expect(report.ignores?.map(\.outcome) == [.worse])
        #expect(report.ignores?.first?.reason == "plant-2 is now in it too")
        #expect(!report.isValid)
    }

    /// The same for an ID accepted in an ignore whose item the layout already lacks.
    @Test func placingAnItemTakesItsIDOutOfTheAcceptedOnes() throws {
        let (room, ignored, ignore, plant) = try chairAndPlantInSwing()
        var without = ignored
        without.items.removeAll { $0.id == "plant-2" }
        let placed = try #require(EditApplier.apply([.place(item: plant)], to: without, in: room).layout)
        #expect(placed.ignoredFindings?.map(\.acceptedItemIDs) == [["armchair-1"]])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: placed)
        #expect(report.finding(ignore.identity)?.status == .fail)
    }

    @Test func bothOperationsRoundTripAtTheirHistoryVersion() throws {
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.ignoredFindingsSchemaVersion)
        for operation in [
            EditOperation.ignoreFinding(Samples.ignoredSwing), .restoreFinding(Samples.ignoredSwing.identity),
        ] {
            let entry = HistoryEntry(timestamp: Samples.date, variant: "good", operation: operation, actor: .user)
            #expect(entry.schemaVersion == HistoryEntry.ignoredFindingsSchemaVersion)
            let data = try ContractCoding.encoder.encode(entry)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == entry)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                ).isEmpty)
        }
        let object = try #require(
            try JSONSerialization.jsonObject(
                with: ContractCoding.encoder.encode(EditOperation.ignoreFinding(Samples.ignoredSwing)))
                as? [String: Any])
        #expect(Set(object.keys) == ["type", "ignore"])
        let move = HistoryEntry(
            timestamp: Samples.date, variant: "good", operation: .move(itemID: "a", position: Vec2(x: 1, z: 1)),
            actor: .user)
        #expect(move.schemaVersion == HistoryEntry.editSchemaVersion)
    }
}
