import Foundation
import Testing

@testable import AtelierCore

/// An ignore covers the problems its finding had, not another that shares its identity, value and score (decision 1406).
struct FindingProblemTests {
    /// What the first finding of `rule` that can be ignored in `before`, ignored there, comes to in `after`: its record,
    /// `nil` with none, and whether any finding of the rule is still marked down.
    static func judge(
        _ rule: RuleID, in room: PreparedRoom, before: Layout, after: Layout
    ) throws -> (record: RuleIgnore?, comesBack: Bool) {
        let ignore = try IgnoredReportTests.ignore(rule, in: room, before) { $0.canBeIgnored }
        var after = after
        after.ignoredFindings = [ignore]
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: after)
        let isMarkedDown = report.findings.contains {
            $0.ruleID == rule && $0.status != .ignored && $0.canBeIgnored
        }
        return (report.ignores?.first, isMarkedDown)
    }

    static func changed(_ layout: Layout, _ id: String, _ change: (inout PlacedItem) -> Void) throws -> Layout {
        var layout = layout
        change(&layout.items[try #require(layout.items.firstIndex { $0.id == id })])
        return layout
    }

    static func worse(_ record: RuleIgnore?) throws -> String {
        let record = try #require(record)
        #expect(record.outcome == .worse)
        return record.reason ?? ""
    }

    // MARK: Containment

    /// `living-rect` with a second window on wall-3, and `good` with art `width` wide hung there, centered at `z`.
    private func art(width: Double, z: Double) throws -> (PreparedRoom, Layout) {
        var room = try fixtureCatalog.room("living-rect")
        var window = try #require(room.opening("window-2"))
        window.id = "window-3"
        window.offset = 3.2
        window.width = 0.8
        room.openings.append(window)
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.append(
            makeItem(
                id: "art-9", kind: .wallArt, size: ItemSize(width: width, depth: 0.04, height: 0.6),
                position: Vec2(x: 4.25, z: z), yawDegrees: 270, elevation: 1.3, mount: .wall))
        return (try PreparedRoom(room), layout)
    }

    @Test func artMovedOntoAnotherWindowComesBack() throws {
        let (room, before) = try art(width: 0.8, z: 3.0)
        let after = try art(width: 0.8, z: 1.0).1
        #expect(try Self.judge("containment", in: room, before: before, after: before).comesBack == false)
        #expect(try Self.judge("containment", in: room, before: before, after: after).comesBack)
    }

    /// The finding names the first window alone, by as much as before.
    @Test func artReachingASecondWindowIsWorse() throws {
        let (room, one) = try art(width: 2.6, z: 3.0)
        let both = try art(width: 2.6, z: 2.5).1
        let record = try Self.judge("containment", in: room, before: one, after: both).record
        #expect(try Self.worse(record) == "it now hangs across window-3 too")
        #expect(try Self.judge("containment", in: room, before: both, after: one).comesBack == false)
    }

    // MARK: Lighting

    @Test func removingTheCeilingLightBringsBackAnIgnoredMissingLamp() throws {
        let (room, noLamps) = try IgnoredReportTests.livingRect("no-lamps")
        var neither = noLamps
        neither.items.removeAll { $0.kind == .ceilingLight }
        let record = try Self.judge("lightingLayers", in: room, before: noLamps, after: neither).record
        #expect(try Self.worse(record) == "the room now has no ceiling light")
    }

    @Test func solvingOneOfTwoLightingProblemsKeepsItIgnored() throws {
        let (room, noLamps) = try IgnoredReportTests.livingRect("no-lamps")
        var neither = noLamps
        neither.items.removeAll { $0.kind == .ceilingLight }
        var lampOnly = neither
        lampOnly.items.append(
            makeItem(
                id: "floor-lamp-9", kind: .floorLamp, size: ItemSize(width: 0.3, depth: 0.3, height: 1.6),
                position: Vec2(x: 0.4, z: 1.7)))
        for after in [noLamps, lampOnly] {
            let (record, comesBack) = try Self.judge("lightingLayers", in: room, before: neither, after: after)
            #expect(record?.outcome == .ignored)
            #expect(!comesBack)
        }
    }

    // MARK: Other rules that read the layout

    @Test func aDeskTurnedAboutBeforeAWindowIsWorse() throws {
        let room = try PreparedRoom(fixtureCatalog.room("office-small"))
        let before = try fixtureCatalog.layout(room: "office-small", variant: "desk-facing-window")
        let after = try Self.changed(before, "desk-1") { $0.yawDegrees = Angle.normalized($0.yawDegrees + 180) }
        let record = try Self.judge("deskGlare", in: room, before: before, after: after).record
        #expect(
            ["the desk now faces window-1", "the desk now has window-1 behind it"].contains(try Self.worse(record)))
    }

    @Test func aSecondWindowInLineWithTheDeskIsAProblemOfItsOwn() throws {
        var room = try fixtureCatalog.room("office-small")
        var window = try #require(room.opening("window-1"))
        window.id = "window-2"
        window.wallID = "wall-4"
        window.offset = 1.2
        window.width = 0.5
        room.openings.append(window)
        let prepared = try PreparedRoom(room)
        let layout = try fixtureCatalog.layout(room: "office-small", variant: "desk-facing-window")
        let ignore = try IgnoredReportTests.ignore("deskGlare", in: prepared, layout)
        #expect(ignore.problems.count == 2)
        #expect(ignore.problems.map { $0.split(separator: " ").last } == ["window-1", "window-2"])
    }

    @Test func aLampFloatingOverAnotherTableIsWorse() throws {
        let (room, good) = try IgnoredReportTests.livingRect("good")
        let before = try Self.changed(good, "table-lamp-1") { $0.elevation = 0.7 }
        let table = try #require(good.item("coffee-table-1"))
        let after = try Self.changed(good, "table-lamp-1") {
            $0.position = table.position
            $0.elevation = table.size.height + 0.1
        }
        let sunk = try Self.changed(good, "table-lamp-1") { $0.elevation = 0.5 }
        #expect(
            try Self.worse(Self.judge("surfaceSupported", in: room, before: before, after: after).record)
                == "it is now above the top of coffee-table-1")
        #expect(
            try Self.worse(Self.judge("surfaceSupported", in: room, before: before, after: sunk).record)
                == "it is now below the top of side-table-1")
    }

    @Test func aZoneWithNoMembersIsNamed() throws {
        let (room, good) = try IgnoredReportTests.livingRect("good")
        var before = good
        before.zones += [Zone(id: "a", purpose: .conversation), Zone(id: "b", purpose: .conversation)]
        var after = before
        after.zones.removeAll { $0.id == "a" }
        let record = try Self.judge("focalPointDefined", in: room, before: before, after: after).record
        #expect(try Self.worse(record) == "it is now zone 'b' that has no focal point")
    }

    @Test func aBedsSidesAreNamedWhenBothAreUsed() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        let wide = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        let narrow = try Self.changed(wide, "bed-1") { $0.size.width = 1 }
        func words(_ layout: Layout, _ occurrence: Int) -> [String] {
            let finding = RuleFinding(
                ruleID: "passageConnectivity", status: .fail, severity: .hard, itemIDs: ["bed-1"], message: "")
            let identity = FindingIdentity(
                ruleID: "passageConnectivity", key: "walkwayWidth", itemIDs: ["bed-1"], openingIDs: [], featureIDs: [],
                occurrence: occurrence)
            return FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout).map(\.words)
        }
        #expect(words(wide, 0) == ["side left"])
        #expect(words(wide, 1) == ["side right"])
        #expect(words(narrow, 0) == ["oneSide"])
    }

    // MARK: Measurements

    @Test func theOtherSideOfTheBedClosingInsteadIsWorse() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        let good = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        func plant(z: Double) -> Layout {
            var layout = good
            layout.items.append(
                makeItem(
                    id: "plant-9", kind: .plant, size: ItemSize(width: 0.35, depth: 0.35, height: 1),
                    position: Vec2(x: 1.6, z: z)))
            return layout
        }
        let bed = try #require(good.item("bed-1"))
        let out = bed.size.width / 2 + 0.3 + 0.175
        let (before, after) = (plant(z: bed.position.z + out), plant(z: bed.position.z - out))
        let record = try Self.judge("bedSideAccess", in: room, before: before, after: after).record
        let reason = try Self.worse(record)
        #expect(reason.hasPrefix("clear beside the ") && reason.hasSuffix(", too little"), "\(reason)")
        #expect(try Self.judge("bedSideAccess", in: room, before: before, after: before).record?.outcome == .ignored)
    }

    @Test func aTableTooNearIsNotTheOneIgnoredAsTooFar() throws {
        let (room, base) = try IgnoredReportTests.livingRect("good")
        let measured = RuleCatalog.standard.evaluate(prepared: room, layout: base).findings("coffeeTableGap").first
        let gap = try #require(measured?.measurements.first).value
        func withGap(_ target: Double) throws -> Layout {
            try Self.changed(base, "coffee-table-1") { $0.position.z += gap - target }
        }
        // 0.14 m past the ideal range, then 0.11 m short of it.
        let record = try Self.judge(
            "coffeeTableGap", in: room, before: try withGap(0.60), after: try withGap(0.25)
        ).record
        #expect(
            try Self.worse(record) == "gap from the sofa is now \(Length.feetAndInches(0.25)), too little")
    }

    /// Made-up findings of rules whose measurements name what they read: another door, table, wall or nightstand is
    /// another problem at the same value, and one short by less than the score tolerance brings nothing back. Another
    /// entry is not, where the policy leaves openings unread.
    @Test(arguments: [
        ("sofaBackToEntry", "clear behind sofa-1 to the approach of door-1", "backGap under sofa-1"),
        (
            "seatSidesClear", "clear beside the left side of sofa-1 to coffee-table-1",
            "sideGap under left coffee-table-1 sofa-1"
        ),
        ("nightstandPairing", "gap between side-table-1 and the bed", "gap under side-table-1"),
        (
            "groupOpensToEntry", "near side of zone 'media' closed by seat backs from door-1",
            "closedShare under media"
        ),
        ("furnitureScale", "share of wall-1 it spans", "sofaToWall under wall-1"),
        (
            "doorwayUncrowded", "clear along wall-4 from door-1 to tv-stand-1",
            "clearBeside under door-1 tv-stand-1 wall-4"
        ),
        ("conversationDistance", "distance between seat centers", "distance under"),
        ("tvViewingDistance", "distance in screen diagonals", "diagonals under"),
        ("seatingFacesFocal", "sideways offset from the focal point", "offset under"),
        ("seatFacesRoom", "angle to the focal point of zone 'reading'", "focalAngle under reading"),
        ("rugSizing", "past the left end of sofa-1", "pastSofaEnd under left sofa-1"),
        ("deskChairAtDesk", "turn from facing sofa-1", "chairAngle under sofa-1"),
        ("diningClearance", "clear behind the diners on the left side", "clearBehindDiners under left"),
        (
            "ceilingLightCentered", "offset from the middle of zone 'media' as a share of its extent",
            "groupShare under media"
        ),
    ])
    func aMeasurementIsNamedByItsKeyAndIDs(rule: String, name: String, words: String) throws {
        let (room, layout) = try IgnoredReportTests.livingRect("good")
        let key = String(words.prefix { $0 != " " })
        func problems(_ value: Double) -> [FindingProblem] {
            let finding = RuleFinding(
                ruleID: RuleID(rawValue: rule), status: .pass, severity: .soft(weight: 1), itemIDs: ["sofa-1"],
                measurements: [
                    RuleMeasurement(key: key, name: name, value: value, unit: .meters, ideal: 1...2, acceptable: 0...3),
                    RuleMeasurement(key: "share", name: "a share of window-1", value: 0.1, unit: .ratio),
                ], score: value, message: "")
            let identity = FindingIdentity(
                ruleID: RuleID(rawValue: rule), key: key, itemIDs: ["sofa-1"], openingIDs: [], featureIDs: [])
            return FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout)
        }
        #expect(problems(0.5).map(\.words) == [words])
        #expect(problems(0.5).map(\.isPlain) == [true])
        #expect(problems(0.97).map(\.isPlain) == [false])
        #expect(problems(1).isEmpty)
    }

    /// Every standard rule is one whose findings can have several problems or one known to have one, so a new rule has
    /// to be sorted here and, when it can have several, in `FindingProblems`.
    @Test func everyStandardRuleIsSorted() {
        let several: Set<RuleID> = [
            "containment", "surfaceSupported", "passageConnectivity", "focalPointDefined", "deskGlare",
            "lightingLayers", "groupOpensToEntry", "sofaBackToEntry", "doorwayUncrowded", "coffeeTableGap",
            "seatSidesClear", "conversationDistance", "tvViewingDistance", "seatingFacesFocal", "seatFacesRoom",
            "bedSideAccess", "nightstandPairing", "rugSizing", "furnitureScale", "deskChairAtDesk", "diningClearance",
            "ceilingLightCentered",
        ]
        let one: Set<RuleID> = [
            "noOverlap", "fixedFeatureClear", "doorSwingClear", "doorApproachClear", "fireplaceClear", "primaryWalkway",
            "routeAvoidsSeating", "doorClearDepth", "wallAnchoring", "frontIsOpen", "alignment", "balance", "deadZone",
            "windowBlocking", "deskChairClearance", "pendantHeadClearance",
        ]
        #expect(several.isDisjoint(with: one))
        #expect(several.union(one) == Set(RuleCatalog.standard.rules.map(\.id)))
    }

    // MARK: The record

    @Test func problemsAreCodedCheckedAndLeftOutWhenEmpty() throws {
        let (room, layout) = try IgnoredReportTests.livingRect("no-lamps")
        var bare = layout
        bare.items.removeAll { $0.kind == .ceilingLight }
        let ignore = try IgnoredReportTests.ignore("lightingLayers", in: room, bare)
        #expect(ignore.problems == ["noCeilingLight", "noLamp"])
        bare.ignoredFindings = [ignore]
        bare.schemaVersion = Layout.ignoredFindingsSchemaVersion
        let data = try ContractCoding.encoder.encode(bare)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == bare)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        #expect(try bare.validated(in: room.room).ignoredFindings == [ignore])
        bare.ignoredFindings?[0].problems = ["noLamp", "noCeilingLight"]
        #expect(IgnoredFindingTests.issues(bare).contains { $0.path == "/ignoredFindings/0/problems" })
        bare.ignoredFindings?[0].problems = []
        #expect(!String(decoding: try ContractCoding.encoder.encode(bare), as: UTF8.self).contains("\"problems\""))
    }

    /// A new table with the old one's ID is not the one accepted beside the sofa.
    @Test func removingAnItemDropsTheProblemsNamingIt() throws {
        let (room, layout) = try IgnoredReportTests.livingRect("good")
        let ignore = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "seatSidesClear", key: "sideGap", itemIDs: ["sofa-1"], openingIDs: [], featureIDs: []),
            problems: ["sideGap under left coffee-table-1 sofa-1", "sideGap under left console-1 sofa-1"], value: 0.1,
            unit: .meters, score: 0.2, ignoredAt: IgnoredReportTests.date)
        let edited = try #require(
            EditApplier.apply(
                [.ignoreFinding(ignore), .remove(itemID: "coffee-table-1")], to: layout, in: room
            ).layout)
        #expect(edited.ignoredFindings?.map(\.problems) == [["sideGap under left console-1 sofa-1"]])
    }
}
