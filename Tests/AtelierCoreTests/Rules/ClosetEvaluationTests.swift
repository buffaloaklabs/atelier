import Foundation
import Testing

@testable import AtelierCore

/// A closet's items checked against the closet as a small room, their findings joined into the room's report
/// (decision 1315). The sample hall's closet is 2.0 m deep from its doors' wall, so a walk-in.
struct ClosetEvaluationTests {
    private static let walkInRuleIDs: Set<RuleID> = ["primaryWalkway", "frontIsOpen", "doorClearDepth"]

    private func layout(_ items: [PlacedItem]) -> Layout {
        makeLayout(items: items, roomID: "hall")
    }

    /// A dresser like `ClosetSamples.dresser(at:)` under another ID.
    private func dresser(_ id: String, at center: Vec2, yaw: Double = 270) -> PlacedItem {
        var item = ClosetSamples.dresser(at: center)
        item.id = id
        item.name = id
        item.yawDegrees = yaw
        return item
    }

    /// A room item against the hall's north wall (z = 3), facing into the hall.
    private var roomDresser: PlacedItem {
        dresser("dresser-1", at: Vec2(x: 3, z: 2.775), yaw: 180)
    }

    private var walkInDresser: PlacedItem {
        ClosetSamples.dresser(at: Vec2(x: 7.895, z: 1.5))
    }

    private func evaluate(
        _ items: [PlacedItem], in room: Room = ClosetSamples.hallWithCloset(), mode: EvaluationMode = .full,
        profile: DesignProfile? = nil
    ) throws -> RuleReport {
        let prepared = try PreparedRoom(room)
        let layout = try layout(items).validated(in: prepared.room)
        return RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: mode, profile: profile)
    }

    private func findings(_ report: RuleReport, _ rule: RuleID) -> [RuleFinding] {
        report.findings.filter { $0.ruleID == rule }
    }

    private func score(_ report: RuleReport, _ rule: RuleID) -> Double? {
        report.summaries.first { $0.ruleID == rule }?.score
    }

    /// The sample hall with its closet `depth` deep from the doors' wall.
    private func hall(closetDepth depth: Double) throws -> Room {
        var room = ClosetSamples.hallWithCloset()
        room.closets = [
            Closet(
                id: "closet-1",
                outline: [
                    Vec2(x: 6.12, z: 0), Vec2(x: 6.12 + depth, z: 0), Vec2(x: 6.12 + depth, z: 3),
                    Vec2(x: 6.12, z: 3),
                ],
                ceilingHeight: 2.44, openingIDs: ["door-6", "door-7"])
        ]
        return try room.validated()
    }

    /// The sample hall with `door-6` hinged and opening `direction`.
    private func hall(door6 direction: DoorSwing.Direction) throws -> Room {
        var room = ClosetSamples.hallWithCloset()
        let index = try #require(room.openings.firstIndex { $0.id == "door-6" })
        room.openings[index].swing = DoorSwing(style: .hinged, hinge: .nearStart, direction: direction)
        return try room.validated()
    }

    // MARK: - Byte for byte

    @Test func aLayoutWithNoClosetItemReportsByteForByteAsBefore() throws {
        var bare = ClosetSamples.hallWithCloset()
        bare.closets = nil
        let items = [roomDresser, dresser("dresser-2", at: Vec2(x: 0.225, z: 2.4), yaw: 90)]
        for mode in EvaluationMode.allCases {
            let withCloset = try evaluate(items, mode: mode)
            let without = try evaluate(items, in: try bare.validated(), mode: mode)
            #expect(try ContractCoding.encoder.encode(withCloset) == ContractCoding.encoder.encode(without))
        }
    }

    @Test func theClosetPassStepsAsideWhenNoItemStandsInACloset() throws {
        let prepared = try PreparedRoom(ClosetSamples.hallWithCloset())
        let roomOnly = try layout([roomDresser]).validated(in: prepared.room)
        #expect(
            ClosetEvaluation.evaluate(.standard, prepared: prepared, layout: roomOnly, mode: .full, profile: nil) == nil
        )
        let withCloset = try layout([roomDresser, walkInDresser]).validated(in: prepared.room)
        #expect(
            ClosetEvaluation.evaluate(.standard, prepared: prepared, layout: withCloset, mode: .full, profile: nil)
                != nil)
    }

    @Test func aRoomWithoutClosetsPreparesNone() throws {
        #expect(try PreparedRoom(ClosetSamples.hall()).closets.isEmpty)
        let prepared = try PreparedRoom(ClosetSamples.hallWithCloset())
        #expect(prepared.closets.map(\.closetID) == ["closet-1"])
        #expect(prepared.closets.first?.isWalkIn == true)
    }

    /// A layout whose items all stand in closets is not one with no items, and the room's rules say so.
    @Test func aRoomWithItemsOnlyInItsClosetsSaysSo() throws {
        let words = "The room has no items outside its closets."
        let report = try evaluate([walkInDresser])
        #expect(findings(report, "balance").map(\.message) == [words])
        #expect(!report.findings.contains { $0.message == "The layout has no items." })
        #expect(findings(try evaluate([walkInDresser], mode: .scores), "balance").map(\.message) == [""])
        #expect(try evaluate([]).findings.allSatisfy { $0.message == "The layout has no items." })
        #expect(!(try evaluate([roomDresser, walkInDresser])).findings.contains { $0.message == words })
    }

    // MARK: - Hard rules in a closet

    @Test func aDresserInAWalkInIsValid() throws {
        let report = try evaluate([roomDresser, walkInDresser])
        #expect(report.isValid)
        #expect(
            findings(report, "containment").contains { $0.itemIDs == ["dresser-9"] && $0.status == .pass })
    }

    @Test func anItemThroughAClosetWallFailsContainment() throws {
        let report = try evaluate([roomDresser, ClosetSamples.dresser(at: Vec2(x: 8.0, z: 1.5))])
        #expect(!report.isValid)
        let failure = try #require(
            findings(report, "containment").first { $0.status == .fail && $0.itemIDs.contains("dresser-9") })
        #expect(failure.message.hasPrefix("In closet-1: "))
    }

    @Test func anItemAcrossTheDoorwayFailsContainment() throws {
        let report = try evaluate([roomDresser, ClosetSamples.dresser(at: Vec2(x: 6.2, z: 0.8))])
        #expect(!report.isValid)
        let failure = try #require(
            findings(report, "containment").first { $0.status == .fail && $0.itemIDs.contains("dresser-9") })
        #expect(failure.message.hasPrefix("In closet-1: "))
    }

    @Test func twoClosetItemsMayNotOverlap() throws {
        let report = try evaluate([walkInDresser, dresser("dresser-8", at: Vec2(x: 7.895, z: 1.9))])
        #expect(!report.isValid)
        #expect(
            findings(report, "noOverlap").contains {
                $0.status == .fail && Set($0.itemIDs) == ["dresser-8", "dresser-9"]
            })
    }

    @Test func anItemInTheClosetDoorsSwingFails() throws {
        let inSwing = dresser("dresser-9", at: Vec2(x: 6.6, z: 2.2))
        let outward = try evaluate([inSwing], in: try hall(door6: .outward))
        #expect(
            findings(outward, "doorSwingClear").contains {
                $0.status == .fail && $0.itemIDs.contains("dresser-9") && $0.message.hasPrefix("In closet-1: ")
            })
        let inward = try evaluate([inSwing], in: try hall(door6: .inward))
        #expect(!findings(inward, "doorSwingClear").contains { $0.status == .fail })
    }

    @Test func aRoomItemAndAClosetItemNeverOverlap() throws {
        let report = try evaluate([
            dresser("dresser-1", at: Vec2(x: 5.7, z: 1.5)), ClosetSamples.dresser(at: Vec2(x: 6.4, z: 1.5)),
        ])
        #expect(
            !findings(report, "noOverlap").contains {
                $0.status == .fail && $0.itemIDs.contains("dresser-1") && $0.itemIDs.contains("dresser-9")
            })
    }

    // MARK: - Soft rules in a closet

    @Test func aWalkInScoresTheFloorInFrontOfItsDresser() throws {
        let alone = try evaluate([roomDresser, walkInDresser])
        // 0.3 m clear in front of dresser-9's front at x = 7.67.
        let crowded = try evaluate([roomDresser, walkInDresser, dresser("dresser-8", at: Vec2(x: 7.145, z: 1.5))])
        let aloneScore = try #require(score(alone, "frontIsOpen"))
        let crowdedScore = try #require(score(crowded, "frontIsOpen"))
        #expect(crowdedScore < aloneScore)
        #expect(
            findings(crowded, "frontIsOpen").contains {
                ($0.itemIDs.contains("dresser-9") || $0.itemIDs.contains("dresser-8"))
                    && $0.message.hasPrefix("In closet-1: ") && ($0.score ?? 1) < 1
            })
        let restored = try evaluate([roomDresser, walkInDresser])
        #expect(score(restored, "frontIsOpen") == aloneScore)
    }

    @Test func aReachInAsksForNoFloorInFront() throws {
        let room = try hall(closetDepth: 0.61)
        #expect(room.closets?.first?.isWalkIn(in: room) == false)
        let report = try evaluate([roomDresser, ClosetSamples.dresser(at: Vec2(x: 6.505, z: 1.5))], in: room)
        #expect(report.isValid)
        #expect(findings(report, "containment").contains { $0.itemIDs == ["dresser-9"] && $0.status == .pass })
        for rule: RuleID in ["frontIsOpen", "primaryWalkway", "doorApproachClear", "passageConnectivity"] {
            #expect(!findings(report, rule).contains { $0.itemIDs.contains("dresser-9") }, "\(rule)")
        }
    }

    @Test func noOtherSoftRuleReadsAClosetItem() throws {
        let without = try evaluate([roomDresser])
        let with = try evaluate([roomDresser, walkInDresser])
        for rule in RuleCatalog.standard.rules where rule.severity != .hard && !Self.walkInRuleIDs.contains(rule.id) {
            #expect(score(with, rule.id) == score(without, rule.id), "\(rule.id)")
            #expect(findings(with, rule.id) == findings(without, rule.id), "\(rule.id)")
        }
    }

    @Test func closetFindingsCarryNoDeferral() throws {
        let profile = try #require(DeferralTests.shippedProfiles.first)
        let without = try evaluate([roomDresser], profile: profile)
        let with = try evaluate([roomDresser, walkInDresser], profile: profile)
        #expect(with.deferrals == without.deferrals)
        #expect(!with.findings.contains { $0.message.hasPrefix("In closet-1: ") && $0.status == .deferred })
        let roomFindings = with.findings.filter {
            !$0.message.hasPrefix("In closet-1: ") && $0.status != .notApplicable
        }
        #expect(roomFindings == without.findings.filter { $0.status != .notApplicable })
    }

    // MARK: - The fixture (decision 1319)

    @Test func theFixturesDresserIsCheckedInItsCloset() throws {
        let with = try fixtureReport("bedroom-closets", "dresser-in-walk-in")
        let good = try fixtureReport("bedroom-closets", "good")
        #expect(with.isValid && good.isValid)
        for rule in ["containment", "frontIsOpen"] as [RuleID] {
            let finding = try #require(with.findings(rule).first { $0.itemIDs.contains("dresser-2") }, "\(rule)")
            #expect(finding.status == .pass, "\(finding.message)")
            #expect(finding.message.hasPrefix("In closet-2: "))
        }
        // The dresser moves the score through the walk-in's soft rules alone.
        for (one, other) in zip(with.summaries, good.summaries)
        where one.severity != .hard && !ClosetEvaluation.walkInSoftRuleIDs.contains(one.ruleID) {
            #expect(one == other)
        }
    }

    // MARK: - Modes and determinism

    @Test func everyModeAgreesOnValidity() throws {
        let layouts: [(items: [PlacedItem], valid: Bool)] = [
            ([roomDresser, walkInDresser], true),
            ([roomDresser, ClosetSamples.dresser(at: Vec2(x: 8.0, z: 1.5))], false),
            ([roomDresser, ClosetSamples.dresser(at: Vec2(x: 6.2, z: 0.8))], false),
        ]
        for (items, valid) in layouts {
            for mode in EvaluationMode.allCases {
                let report = try evaluate(items, mode: mode)
                #expect(report.isValid == valid, "\(mode)")
                if mode == .scores {
                    #expect(report.findings.allSatisfy { $0.message.isEmpty })
                }
            }
        }
    }

    @Test func firstHardFailureStopsAtTheClosetsFailure() throws {
        let report = try evaluate(
            [roomDresser, ClosetSamples.dresser(at: Vec2(x: 8.0, z: 1.5))], mode: .firstHardFailure)
        #expect(report.findings.last?.status == .fail)
        #expect(report.findings.last?.itemIDs.contains("dresser-9") == true)
        #expect(report.hardFailureCount == 1)
    }

    @Test func theSameInputEncodesToTheSameBytes() throws {
        let items = [roomDresser, walkInDresser, dresser("dresser-8", at: Vec2(x: 7.145, z: 1.5))]
        let first = try evaluate(items)
        let second = try evaluate(items)
        #expect(try ContractCoding.encoder.encode(first) == ContractCoding.encoder.encode(second))
    }

    @Test func theRuleListsNameTheCatalogsRules() {
        let walkIn = ClosetEvaluation.walkInRules(of: .standard).map(\.id)
        let hard = RuleCatalog.standard.rules.filter { $0.severity == .hard }.map(\.id)
        #expect(walkIn == hard + ["primaryWalkway", "doorClearDepth", "frontIsOpen"])
        #expect(
            ClosetEvaluation.reachInRules(of: .standard).map(\.id)
                == ["containment", "noOverlap", "fixedFeatureClear", "doorSwingClear", "surfaceSupported"])
    }
}
