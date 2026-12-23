import Foundation
import Testing

@testable import AtelierCore

/// Ignored findings in a room with closets: the same rule about the room and about each closet is a finding of its own,
/// an ignore of one never covers another, and each is judged where it stands (decisions 1400, 1401, 1405, 1407 and 1409).
struct ClosetIgnoreTests {
    private static let modes: [EvaluationMode] = [.full, .scores, .hardOnly, .firstHardFailure]
    private static let catalog = RuleCatalog.standard

    /// The sample hall with a walk-in behind each of its east doors: `closet-1` through `door-6`, `closet-2` through
    /// `door-7`, each 2 m deep.
    private static func hall() throws -> PreparedRoom {
        var room = ClosetSamples.hallWithCloset()
        func closet(_ id: String, _ door: String, _ z: ClosedRange<Double>) -> Closet {
            Closet(
                id: id,
                outline: [
                    Vec2(x: 6.12, z: z.lowerBound), Vec2(x: 8.12, z: z.lowerBound), Vec2(x: 8.12, z: z.upperBound),
                    Vec2(x: 6.12, z: z.upperBound),
                ],
                ceilingHeight: 2.44, openingIDs: [door])
        }
        room.closets = [closet("closet-1", "door-6", 1.5...3), closet("closet-2", "door-7", 0...1.45)]
        return try PreparedRoom(room)
    }

    /// A dresser in the approach of an east door: in the hall at x = 5.6, in a closet at x = 6.6; `door-6` is at
    /// z = 2.2 and `door-7` at z = 0.8.
    private static func dresser(_ id: String, x: Double, z: Double) -> PlacedItem {
        var item = ClosetSamples.dresser(at: Vec2(x: x, z: z))
        item.id = id
        item.name = id
        return item
    }

    private static let inRoom = dresser("dresser-1", x: 5.6, z: 2.2)
    private static let inFirst = dresser("dresser-2", x: 6.6, z: 2.2)
    private static let inSecond = dresser("dresser-3", x: 6.6, z: 0.8)

    private static func layout(_ items: [PlacedItem]) -> Layout {
        makeLayout(items: items, roomID: "hall")
    }

    private static func report(
        _ room: PreparedRoom, _ layout: Layout, _ mode: EvaluationMode = .full, ignores: IgnorePolicy = .layout
    ) -> RuleReport {
        catalog.evaluate(prepared: room, layout: layout, mode: mode, ignores: ignores)
    }

    /// `layout` with every finding of its report that can be ignored and passes `test` ignored.
    private static func ignoring(
        _ layout: Layout, in room: PreparedRoom, where test: (RuleFinding) -> Bool
    ) throws -> Layout {
        let report = report(room, layout, ignores: .none)
        var ignored = layout
        ignored.ignoredFindings = try zip(report.findings, report.findingIdentities).compactMap { finding, identity in
            guard finding.canBeIgnored, test(finding) else { return nil }
            let identity = try #require(identity)
            return try #require(
                IgnoredFinding(
                    finding, identity: identity,
                    problems: FindingProblems.problems(of: finding, identity: identity, in: room, layout: layout),
                    note: nil, at: IgnoredReportTests.date))
        }
        #expect(ignored.ignoredFindings?.isEmpty == false)
        ignored.schemaVersion = Layout.ignoredFindingsSchemaVersion
        return try ignored.validated(in: room.room)
    }

    /// The identities of the failing `doorApproachClear` findings, by closet.
    private static func approaches(_ room: PreparedRoom, _ items: [PlacedItem]) -> [FindingIdentity] {
        let report = report(room, layout(items))
        return zip(report.findings, report.findingIdentities)
            .filter { $0.0.ruleID == "doorApproachClear" && $0.0.status == .fail }.compactMap(\.1)
    }

    // MARK: - Identity

    @Test func theRoomAndEachClosetHaveTheirOwnIdentities() throws {
        let room = try Self.hall()
        let all = Self.approaches(room, [Self.inRoom, Self.inFirst, Self.inSecond])
        #expect(all.map(\.closetID) == [nil, "closet-1", "closet-2"])
        #expect(all.map(\.openingIDs) == [["door-6"], ["door-6"], ["door-7"]])
        #expect(Set(all).count == 3)
        #expect(all.allSatisfy { $0.occurrence == 0 })
        // The room's and the first closet's differ by the closet alone.
        var bare = all[1]
        bare.closetID = nil
        #expect(bare == all[0])
        // Another region's findings coming and going move none.
        #expect(Self.approaches(room, [Self.inRoom]) == [all[0]])
        #expect(Self.approaches(room, [Self.inFirst]) == [all[1]])
        #expect(Self.approaches(room, [Self.inSecond]) == [all[2]])
        #expect(Self.approaches(room, [Self.inSecond, Self.inFirst]) == [all[1], all[2]])
    }

    /// Findings of one rule about the same subject are numbered within their own region.
    @Test func occurrencesCountWithinOneCloset() {
        func finding(_ closetID: String?) -> RuleFinding {
            var finding = RuleFinding(
                ruleID: "passageConnectivity", status: .fail, severity: .hard, itemIDs: ["bed-1"], message: "")
            finding.closetID = closetID
            return finding
        }
        let identities = RuleReport.identities(
            of: [nil, "closet-1", "closet-2", nil, "closet-1", "closet-2"].map(finding))
        #expect(identities.map { $0?.occurrence } == [0, 0, 0, 1, 1, 1])
        #expect(Set(identities.compactMap { $0 }).count == 6)
        let alone = RuleReport.identities(of: ["closet-2", "closet-2"].map(finding))
        #expect(alone == [identities[2], identities[5]])
    }

    @Test func everyModeCarriesTheClosetsID() throws {
        let room = try Self.hall()
        for mode in Self.modes {
            let report = Self.report(room, Self.layout([Self.inFirst]), mode)
            #expect(report.findings.contains { $0.closetID == "closet-1" }, "\(mode)")
        }
        let text = String(
            decoding: try ContractCoding.encoder.encode(Self.report(room, Self.layout([Self.inRoom]))), as: UTF8.self)
        #expect(!text.contains("closetID"))
    }

    // MARK: - Evaluation

    @Test func anIgnoreCoversItsOwnRegionAlone() throws {
        let room = try Self.hall()
        let plain = Self.layout([Self.inRoom, Self.inFirst])
        for ignoredCloset in [nil, "closet-1"] {
            let layout = try Self.ignoring(plain, in: room) {
                $0.ruleID == "doorApproachClear" && $0.closetID == ignoredCloset
            }
            #expect(layout.ignoredFindings?.count == 1)
            for mode in [EvaluationMode.full, .scores, .hardOnly] {
                let approaches = Self.report(room, layout, mode).findings.filter {
                    $0.ruleID == "doorApproachClear" && $0.openingIDs == ["door-6"]
                }
                #expect(approaches.count == 2, "\(mode)")
                for finding in approaches {
                    #expect(finding.status == (finding.closetID == ignoredCloset ? .ignored : .fail), "\(mode)")
                }
            }
        }
    }

    /// An ignored item moved out of its closet leaves the ignore dormant.
    @Test func anIgnoreDoesNotFollowAnItemOutOfItsCloset() throws {
        let room = try Self.hall()
        var layout = try Self.ignoring(Self.layout([Self.inFirst]), in: room) { $0.ruleID == "doorApproachClear" }
        layout.items = [Self.dresser("dresser-2", x: 5.6, z: 2.2)]
        let report = Self.report(room, layout)
        #expect(report.ignores == [])
        #expect(report.findings.contains { $0.ruleID == "doorApproachClear" && $0.status == .fail })
    }

    @Test func everyModeGivesTheSameVerdict() throws {
        let room = try Self.hall()
        let plain = Self.layout([Self.inRoom, Self.inFirst, Self.inSecond])
        /// The regions whose hard failures are ignored, and where the first uncovered one is then found.
        let cases: [(ignored: [String?], stopsIn: String??)] = [
            ([], .some(nil)), ([nil], "closet-1"), ([nil, "closet-1"], "closet-2"), ([nil, "closet-2"], "closet-1"),
            (["closet-1", "closet-2"], .some(nil)), ([nil, "closet-1", "closet-2"], nil),
        ]
        for (ignored, stopsIn) in cases {
            let layout =
                ignored.isEmpty
                ? plain
                : try Self.ignoring(plain, in: room) { $0.severity == .hard && ignored.contains($0.closetID) }
            let full = Self.report(room, layout)
            #expect(full.isValid == (stopsIn == nil), "\(ignored)")
            for mode in Self.modes { #expect(Self.report(room, layout, mode).isValid == full.isValid, "\(mode)") }
            let hard = full.ignores?.filter { full.finding($0.identity)?.severity == .hard }
            #expect(Self.report(room, layout, .hardOnly).ignores == hard)
            #expect(Self.report(room, layout, .scores).ignores == full.ignores)
            // `.firstHardFailure` ends at the first failure nothing covers, past every ignored one before it.
            let first = Self.report(room, layout, .firstHardFailure)
            let failures = first.findings.filter { $0.status == .fail }
            #expect(failures.count == (stopsIn == nil ? 0 : 1), "\(ignored)")
            if let stopsIn { #expect(failures.first?.closetID == stopsIn, "\(ignored)") }
        }
    }

    @Test func theScoresWithoutIgnoresCoverTheClosets() throws {
        let room = try Self.hall()
        let plain = Self.layout([Self.inRoom, Self.inFirst])
        let before = Self.report(room, plain)
        let layout = try Self.ignoring(plain, in: room) { $0.closetID == "closet-1" }
        #expect(layout.ignoredFindings?.contains { $0.score != nil } == true)
        for mode in [EvaluationMode.full, .scores] {
            let report = Self.report(room, layout, mode)
            #expect(report.softScoreWithoutIgnores == before.softScore)
            #expect(report.isValidWithoutIgnores == false)
            #expect(report.softScore != before.softScore)
        }
        // The room's own failures aside, the closet's leave the layout as valid as the room is.
        let alone = try Self.ignoring(Self.layout([Self.inFirst]), in: room) { $0.severity == .hard }
        #expect(Self.report(room, alone).isValid)
        #expect(Self.report(room, alone).isValidWithoutIgnores == false)
        #expect(Self.report(room, alone, ignores: .none) == Self.report(room, Self.layout([Self.inFirst])))
    }

    /// Records follow the joined findings, rule by rule, the room's before each closet's.
    @Test func recordsFollowTheJoinedFindings() throws {
        let room = try Self.hall()
        var layout = try Self.ignoring(Self.layout([Self.inSecond, Self.inRoom, Self.inFirst]), in: room) { _ in true }
        layout.ignoredFindings?.reverse()
        let report = Self.report(room, layout)
        let order = report.findingIdentities.compactMap { $0 }
        let places = try #require(report.ignores).map { order.firstIndex(of: $0.identity) ?? -1 }
        #expect(places == places.sorted() && !places.contains(-1))
        #expect(places.count == layout.ignoredFindings?.count)
    }

    @Test func aClosetFindingThatGetsWorseComesBack() throws {
        let room = try Self.hall()
        let plain = Self.layout([Self.dresser("dresser-2", x: 8.0, z: 2.2)])
        var layout = try Self.ignoring(plain, in: room) { $0.ruleID == "containment" }
        #expect(Self.report(room, layout).ignores?.map(\.outcome) == [.ignored])
        layout.items[0].position.x = 8.1
        for mode in Self.modes {
            let report = Self.report(room, layout, mode)
            #expect(!report.isValid, "\(mode)")
            #expect(report.ignores?.map(\.outcome) == [.worse], "\(mode)")
        }
        let finding = Self.report(room, layout).findings.first { $0.ruleID == "containment" && $0.status == .fail }
        #expect(finding?.message.hasPrefix("In closet-1: ") == true)
        #expect(finding?.message.contains(" Worse than when you ignored it: it was ") == true)
    }

    /// A lamp above a dresser in the closet, and a room's cabinet standing in the wall and reaching under it: the lamp is
    /// judged against the closet's pieces alone, although the cabinet's top is nearer.
    @Test func aClosetsProblemsAreReadInItsRegion() throws {
        let room = try Self.hall()
        var lamp = Self.dresser("table-lamp-1", x: 6.5, z: 2.2)
        lamp.kind = .tableLamp
        lamp.size = ItemSize(width: 0.2, depth: 0.2, height: 0.4)
        lamp.elevation = 1.0
        lamp.mount = .surface
        var cabinet = Self.dresser("dresser-1", x: 6.05, z: 2.2)
        cabinet.size = ItemSize(width: 0.9, depth: 1.1, height: 0.95)
        #expect(ClosetRegions.closetID(of: cabinet, in: room.room) == nil)
        let plain = Self.layout([cabinet, Self.inFirst, lamp])
        let layout = try Self.ignoring(plain, in: room) { $0.ruleID == "surfaceSupported" }
        #expect(layout.ignoredFindings?.map(\.problems) == [["above dresser-2"]])
        #expect(Self.report(room, layout).ignores?.map(\.outcome) == [.ignored])
        // Taking the cabinet away changes nothing in the closet.
        var without = layout
        without.items.removeFirst()
        #expect(Self.report(room, without).ignores?.map(\.outcome) == [.ignored])
    }

    // MARK: - Repair, improve and solve

    /// A nightstand against the closet's far wall, overlapping `dresser-2` of `throughTheWall`.
    private static func nightstand() -> PlacedItem {
        RepairFixtures.item("nightstand-1", .nightstand, width: 0.5, depth: 0.4, x: 7.9, z: 2.55, yaw: 270)
    }

    /// `others` and `dresser-2`, which reaches through the closet's far wall, that failure ignored.
    private static func throughTheWall(_ others: [PlacedItem], in room: PreparedRoom) throws -> Layout {
        try ignoring(layout([dresser("dresser-2", x: 8.0, z: 1.97)] + others), in: room) {
            $0.ruleID == "containment" && $0.itemIDs == ["dresser-2"]
        }
    }

    @Test func repairKeepsTheListWhateverMoves() throws {
        let room = try Self.hall()
        let benches = [3.0, 3.6].enumerated().map { index, x in
            RepairFixtures.item("bench-\(index + 1)", .bench, width: 1.2, depth: 0.4, x: x, z: 2.7, yaw: 180)
        }
        // Nothing to clear; the room's part alone; and the closet's alone, where the ignored dresser stays put.
        for (others, moves) in [([], false), (benches, true), ([Self.nightstand()], true)] {
            var layout = try Self.throughTheWall(others, in: room)
            let dormant = IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "containment", key: "outside", itemIDs: ["dresser-2"], openingIDs: [], featureIDs: []),
                ignoredAt: IgnoredReportTests.date)
            layout.ignoredFindings?.insert(dormant, at: 0)
            #expect(Self.report(room, layout).isValid != moves)
            let result = LayoutRepairer.repair(layout, in: room)
            let repaired = try #require(result.layout, "\(String(describing: result.rejection))")
            #expect(repaired.ignoredFindings == layout.ignoredFindings)
            #expect((result.itemsMoved > 0) == moves)
            #expect(repaired.item("dresser-2") == layout.item("dresser-2"))
            #expect(result.report.isValid && result.report.ignores?.map(\.outcome) == [.ignored])
        }
    }

    /// `nightstand-2` stands in the approach of `door-6` and the owner accepted it. The shortest move that parts
    /// `nightstand-1` from the locked one takes it into that approach too: repair refuses that while the ignore does not
    /// cover it, and makes the move once it does.
    @Test func aClosetPartMakesNoIgnoredFindingWorse() throws {
        let room = try PreparedRoom(ClosetSamples.hallWithCloset())
        func item(_ id: String, x: Double, z: Double, yaw: Double) -> PlacedItem {
            RepairFixtures.item(id, .nightstand, width: 0.5, depth: 0.4, x: x, z: z, yaw: yaw)
        }
        let nightstand = item("nightstand-1", x: 7.09, z: 2.0, yaw: 270)
        let accepted = item("nightstand-2", x: 6.6, z: 2.6, yaw: 180)
        var fixed = item("nightstand-3", x: 7.49, z: 2.0, yaw: 180)
        fixed.locked = true
        let layout = try Self.ignoring(Self.layout([accepted, nightstand, fixed]), in: room) {
            $0.ruleID == "doorApproachClear"
        }
        #expect(layout.ignoredFindings?.map(\.acceptedItemIDs) == [["nightstand-2"]])
        var pushed = layout
        pushed.items[1].position.x -= 0.05
        let worse = Self.report(room, pushed)
        #expect(!worse.findings.contains { $0.ruleID == "noOverlap" && $0.status == .fail })
        #expect(worse.ignores?.map(\.outcome) == [.worse])
        let refused = LayoutRepairer.repair(layout, in: room)
        #expect(refused.layout == nil)
        #expect(refused.rejection?.ruleID == "noOverlap")
        #expect(refused.rejection?.message.hasPrefix("In closet-1: ") == true)

        var both = layout
        both.ignoredFindings?[0].acceptedItemIDs = ["nightstand-1", "nightstand-2"]
        let result = LayoutRepairer.repair(both, in: room)
        let repaired = try #require(result.layout, "\(String(describing: result.rejection))")
        #expect(try #require(repaired.item("nightstand-1")).position.x < nightstand.position.x - 0.04)
        #expect(repaired.item("nightstand-2") == accepted)
        #expect(repaired.ignoredFindings == both.ignoredFindings)
        #expect(result.report.isValid && result.report.ignores?.map(\.outcome) == [.ignored])
    }

    @Test func aJoinedLayoutThatWorsensAnIgnoredFindingIsNoRepair() throws {
        let room = try Self.hall()
        let valid = Self.report(room, Self.layout([Self.dresser("dresser-2", x: 7.88, z: 2.2)]))
        #expect(valid.isValid)
        let worse = RuleIgnore(
            identity: FindingIdentity(
                ruleID: "frontIsOpen", key: "clearInFront", itemIDs: ["dresser-2"], openingIDs: [], featureIDs: [],
                closetID: "closet-1"),
            outcome: .worse, score: 0.2, reason: "it scored 0.40 and now scores 0.20")
        let rejection = try #require(
            ClosetRepair.jointRejection(of: valid, from: valid.softScore, floor: 0, worsened: worse))
        #expect(rejection.ruleID == "frontIsOpen" && rejection.itemIDs == ["dresser-2"])
        #expect(
            rejection.message == ClosetRegions.jointRepairOpening
                + " would make the ignored frontIsOpen (closet-1 · dresser-2) worse (it scored 0.40 and now scores "
                + "0.20); the original is kept.")
    }

    /// Two dressers overlapping in the walk-in stop Improve until the owner ignores that; then it raises the room's score,
    /// leaves them where they stand and returns the list as it was.
    @Test func improveWorksPastAnIgnoredClosetFailure() throws {
        let room = try PreparedRoom(ClosetImproveTests.livingRoomWithCloset())
        var plain = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
        let pair = [
            Self.dresser("dresser-9", x: 5.555, z: 0.6), Self.dresser("dresser-10", x: 5.555, z: 1.4),
        ]
        plain.items += pair
        #expect(ClosetRegions.failingClosets(in: Self.report(room, plain), of: room.room).map(\.id) == ["walk-in-1"])
        #expect(
            LayoutImprover.improve(prepared: room, layout: plain, profile: nil, options: LayoutImproverTests.small)
                == nil)
        let layout = try Self.ignoring(plain, in: room) { $0.severity == .hard && $0.status == .fail }
        #expect(ClosetRegions.failingClosets(in: Self.report(room, layout), of: room.room).isEmpty)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: LayoutImproverTests.small))
        #expect(improvement.report.isValid)
        #expect(improvement.report.softScore > Self.report(room, layout).softScore)
        #expect(improvement.layout.ignoredFindings == layout.ignoredFindings)
        #expect(pair.allSatisfy { improvement.layout.item($0.id) == $0 })
    }

    /// A solve carries no ignores, its closet items rejoined or not (decision 1409).
    @Test func aSolveWithClosetItemsCarriesNoIgnores() async throws {
        let room = try ClosetSolving.bedroomWithCloset()
        let output = await LayoutSolver.solve(
            try ClosetSolving.input(in: room, kept: [ClosetSolving.bedroomClosetDresser()]))
        #expect(!output.layouts.isEmpty)
        for scored in output.layouts {
            #expect(scored.layout.ignoredFindings == nil && scored.report.ignores == nil)
        }
    }

    // MARK: - Storage and edits

    @Test func aClosetIgnoreRoundTrips() throws {
        let room = try Self.hall()
        let layout = try Self.ignoring(Self.layout([Self.inFirst, Self.inRoom]), in: room) {
            $0.ruleID == "doorApproachClear"
        }
        let data = try ContractCoding.encoder.encode(layout)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.components(separatedBy: "\"closetID\" : \"closet-1\"").count == 2)
        let read = try ContractCoding.decoder.decode(Layout.self, from: data)
        #expect(read == layout)
        #expect(try ContractCoding.encoder.encode(read) == data)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
        var empty = layout
        empty.ignoredFindings?[0].identity.closetID = ""
        #expect(throws: ValidationError.self) { try empty.validated(in: room.room) }
    }

    /// An ignore as a layout stored it before closets were merged, written out by hand.
    @Test func anIgnoreFromBeforeClosetsReadsTheSame() throws {
        let stored = """
            {
              "acceptedItemIDs" : [
                "dresser-1"
              ],
              "identity" : {
                "featureIDs" : [

                ],
                "itemIDs" : [

                ],
                "key" : "clearDepth",
                "openingIDs" : [
                  "door-6"
                ],
                "ruleID" : "doorApproachClear"
              },
              "ignoredAt" : "2026-12-21T20:00:00.000Z",
              "unit" : "meters",
              "value" : 0.1
            }
            """
        let ignore = try ContractCoding.decoder.decode(IgnoredFinding.self, from: Data(stored.utf8))
        #expect(ignore.identity.closetID == nil)
        #expect(String(decoding: try ContractCoding.encoder.encode(ignore), as: UTF8.self) == stored)
        let room = try Self.hall()
        // Both dressers in the approach of `door-6`, the closet's accepted by name too, so only the closet tells them
        // apart.
        var both = ignore
        both.acceptedItemIDs = ["dresser-1", "dresser-2"]
        for ignore in [ignore, both] {
            var layout = Self.layout([Self.inRoom, Self.inFirst])
            layout.ignoredFindings = [ignore]
            let findings = Self.report(room, layout).findings.filter {
                $0.ruleID == "doorApproachClear" && $0.openingIDs == ["door-6"]
            }
            #expect(findings.map(\.closetID) == [nil, "closet-1"])
            #expect(findings.map(\.status) == [.ignored, .fail])
        }
    }

    @Test func removingAnItemForgetsItsClosetIgnores() throws {
        let room = try Self.hall()
        let layout = try Self.ignoring(
            Self.layout([Self.inRoom, Self.dresser("dresser-2", x: 8.0, z: 2.2)]), in: room
        ) { $0.closetID == "closet-1" && $0.severity == .hard }
        let result = EditApplier.apply([.remove(itemID: "dresser-2")], to: layout, in: room)
        #expect(try #require(result.layout).ignoredFindings == nil)
    }

    @Test func anIgnoreNamingNoClosetOfTheRoomIsRefused() throws {
        let room = try Self.hall()
        let plain = Self.layout([Self.inFirst])
        var ignore = try #require(
            try Self.ignoring(plain, in: room) { $0.ruleID == "doorApproachClear" }.ignoredFindings?.first)
        let kept = EditApplier.apply([.ignoreFinding(ignore)], to: plain, in: room)
        #expect(kept.refused.isEmpty && kept.layout?.ignoredFindings == [ignore])
        ignore.identity.closetID = "closet-9"
        let refused = EditApplier.apply([.ignoreFinding(ignore)], to: plain, in: room).refused
        #expect(refused.map(\.reason) == [.unknownSubject])
        #expect(refused.first?.message.contains("the closet 'closet-9', which is not in the room") == true)
    }

    // MARK: - A new closet's ID (decision 1432)

    @Test func aNewClosetSkipsAnIDAnIgnoreStillNames() throws {
        let hall = ClosetSamples.hall()
        let added = try hall.answering(
            .addCloset(ClosetSamples.hallCloset(), door: nil), reservingClosetIDs: ["closet-1"])
        #expect(added.closets?.map(\.id) == ["closet-2"])
        // A reserved ID and one in use are both skipped.
        #expect(added.nextClosetID(reserving: ["closet-1", "closet-3"]) == "closet-4")
        #expect(added.nextClosetID == "closet-1")
    }

    @Test func withNothingReservedANewClosetTakesTheLowestFreeID() throws {
        let added = try ClosetSamples.hall().answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        #expect(added.closets?.map(\.id) == ["closet-1"])
    }

    /// Removing the closet leaves its ignore dormant, and the layout still validates. The closet added again under its
    /// old ID has the ignore back; under a new one, with the old reserved, the ignore stays dormant.
    @Test func anIgnoreOnARemovedClosetStaysDormant() throws {
        let room = try Self.hall()
        let layout = try Self.ignoring(Self.layout([Self.inFirst]), in: room) { $0.ruleID == "doorApproachClear" }
        let without = try PreparedRoom(room.room.answering(.removeCloset(closetID: "closet-1")))
        let kept = try layout.validated(in: without.room)
        #expect(kept.ignoredFindings == layout.ignoredFindings)
        #expect(Self.report(without, kept).ignores == [])
        let closet = try #require(room.room.closets?.first)
        var wider = closet
        wider.ceilingHeight = 2.3
        let again = try PreparedRoom(without.room.answering(.addCloset(wider, door: nil)))
        #expect(Self.report(again, kept).ignores?.map(\.outcome) == [.ignored])
        let renamed = try PreparedRoom(
            without.room.answering(.addCloset(wider, door: nil), reservingClosetIDs: ["closet-1"]))
        #expect(renamed.room.closets?.map(\.id) == ["closet-2", "closet-3"])
        #expect(Self.report(renamed, kept).ignores == [])
        let changed = try PreparedRoom(room.room.answering(.setCloset(wider)))
        #expect(Self.report(changed, kept).ignores?.map(\.outcome) == [.ignored])
    }
}
