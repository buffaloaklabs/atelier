import Foundation
import Testing

@testable import AtelierCore

/// Deferral under a design profile (`Deferral`): which findings of `wallAnchoring`, `balance` and `alignment` defer,
/// what a deferred finding does to the report, and that nothing else changes.
struct DeferralTests {
    static let floatedTarget = ProfileTestSupport.profile(
        tendencies: [Tendency(measure: .floated, minimum: 0.5, maximum: nil)])
    /// A `symmetry` target every measured layout meets, so it defers `balance` in full (`share` 1).
    static let symmetryTarget = ProfileTestSupport.profile(
        tendencies: [Tendency(measure: .symmetry, minimum: 0, maximum: nil)])
    /// A profile that lets rugs turn off the room's directions and furniture stand on its extra yaws.
    static let bohemianLike = ProfileTestSupport.profile(
        tendencies: [Tendency(measure: .angledPieces, minimum: 0.15, maximum: nil)], allowsRugsOffDirections: true,
        allowsAngledFurniture: true)
    static let rugsOnly = ProfileTestSupport.profile(
        tendencies: [Tendency(measure: .angledPieces, minimum: 0.15, maximum: nil)], allowsRugsOffDirections: true)
    static let angledOnly = ProfileTestSupport.profile(
        tendencies: [Tendency(measure: .angledPieces, minimum: 0.15, maximum: nil)], allowsAngledFurniture: true)

    static let shippedProfiles: [DesignProfile] = {
        (try? Playbook.load(from: PlaybookTestSupport.repositoryPlaybook).profiles) ?? []
    }()

    /// `living-rect/good` with each item in `changes` moved or turned.
    static func livingRectGood(_ changes: [String: (position: Vec2?, yaw: Double?)]) throws -> (PreparedRoom, Layout) {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in layout.items.indices {
            guard let change = changes[layout.items[index].id] else { continue }
            if let position = change.position { layout.items[index].position = position }
            if let yaw = change.yaw { layout.items[index].yawDegrees = yaw }
        }
        return (room, layout)
    }

    /// `living-rect/good` with `sofa-1` and `coffee-table-1` moved `distance` off `wall-2`, the z = 4.88 wall behind
    /// the sofa, toward the room.
    static func floatedSofa(_ distance: Double) throws -> (PreparedRoom, Layout) {
        try livingRectGood([
            "sofa-1": (Vec2(x: 1.8, z: 4.405 - distance), nil),
            "coffee-table-1": (Vec2(x: 1.8, z: 3.2 - distance), nil),
        ])
    }

    static func findings(_ report: RuleReport, _ rule: RuleID, item: String? = nil) -> [RuleFinding] {
        report.findings.filter { $0.ruleID == rule && (item == nil || $0.itemIDs.contains(item!)) }
    }

    /// The finding with its status as it would be with no profile: a deferred finding is put back as it scored.
    static func undeferred(_ finding: RuleFinding, like plain: RuleFinding) -> RuleFinding {
        var finding = finding
        if finding.status == .deferred { finding.status = plain.status }
        return finding
    }

    /// The dimension each rule that can defer defers to.
    static let deferredTo: [RuleID: TendencyDimension] = [
        "wallAnchoring": .floated, "balance": .symmetry, "alignment": .angledPieces,
    ]

    static func encoded(_ value: some Encodable) throws -> Data {
        try ContractCoding.encoder.encode(value)
    }

    @Test func balanceDefersToSymmetry() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let profile = Self.symmetryTarget
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let deferred = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        #expect(plain.summaries.first { $0.ruleID == "balance" }?.status == .fail)
        #expect(deferred.summaries.first { $0.ruleID == "balance" }?.status == .deferred)
        #expect(deferred.findings.filter { $0.ruleID == "balance" }.allSatisfy { $0.status == .deferred })
        #expect(deferred.deferrals?.map(\.ruleID) == ["balance"])
        #expect(deferred.softScoreWithoutDeferrals == plain.softScore)
        #expect(deferred.softScore > plain.softScore)
        #expect(deferred.isValid == plain.isValid)
    }

    /// `bedroom-rect/good` has no conversation or media zone with a focal point, so `symmetry` reads `nil` and a
    /// `symmetry` target leaves `balance` as it is with no profile.
    @Test func balanceIsNotDeferredWhereSymmetryHasNothingToMeasure() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-rect"))
        let layout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        #expect(TendencyReadings.measure(layout, in: room)[.symmetry] == nil)
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let profiled = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.symmetryTarget)
        let balance = Self.findings(plain, "balance")
        #expect(!balance.isEmpty)
        #expect(balance.allSatisfy { $0.status != .notApplicable })
        #expect(try Self.encoded(Self.findings(profiled, "balance")) == Self.encoded(balance))
        #expect(profiled.summaries.first { $0.ruleID == "balance" } == plain.summaries.first { $0.ruleID == "balance" })
        #expect(profiled.deferrals?.isEmpty ?? true)
        #expect(profiled.softScore == plain.softScore)
    }

    @Test func aDeferredRuleLeavesTheMeanAsANotApplicableOneDoes() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let deferred = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.symmetryTarget)
        let summary = try #require(deferred.summaries.first { $0.ruleID == "balance" })
        #expect(summary.score == nil)
        #expect(summary.failureCount == 0)
        let deferral = try #require(deferred.deferrals?.first)
        #expect(deferral.dimension == .symmetry)
        #expect(deferral.itemIDs.isEmpty)
        #expect(deferral.score == Self.findings(deferred, "balance").first?.score)
        #expect(deferred.profileID == Self.symmetryTarget.id)

        // The weighted mean over every other soft rule.
        var weighted = 0.0
        var total = 0.0
        for (rule, summary) in zip(RuleCatalog.standard.rules, deferred.summaries) {
            guard let weight = rule.severity.weight, let score = summary.score else { continue }
            weighted += weight * score
            total += weight
        }
        #expect(abs(deferred.softScore - weighted / total) < 1e-4)
    }

    /// With no profile, the three entry points agree byte for byte with the plain `evaluate(room:layout:mode:)` in
    /// `.full` and `.scores`, and no report carries a profile or deferral field. That the plain report itself is what
    /// it was before profiles is not provable here, since every entry point now runs the same code: it was checked once,
    /// for every fixture layout's `atelier check --json` report and every golden, against a copy taken at `84dc24d`
    /// (Task 4's report, "How byte-identity was proved"; the copy was kept in the session's scratch directory, outside
    /// the repo), and `goldenReportsMatch` guards it from here on.
    @Test(arguments: fixtureCatalog.rooms())
    func noProfileReportsAreByteIdentical(room name: String) throws {
        let validRoom = try fixtureCatalog.room(name)
        let room = try PreparedRoom(validRoom)
        for variant in fixtureCatalog.layouts(forRoom: name) {
            let layout = try fixtureCatalog.layout(room: name, variant: variant)
            for mode in [EvaluationMode.full, .scores] {
                let plain = RuleCatalog.standard.evaluate(room: validRoom, layout: layout, mode: mode)
                let prepared = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, profile: nil)
                let context = RuleCatalog.standard.evaluate(
                    context: RuleContext(
                        prepared: room, layout: layout, buildsDetail: mode.buildsDetail,
                        runsSoftRules: mode.runsSoftRules),
                    mode: mode, profile: nil)
                let expected = try Self.encoded(plain)
                #expect(try Self.encoded(prepared) == expected, "\(name)/\(variant) in \(mode)")
                // A context checks every item against the room, so one in a closet would fail (decision 1315).
                if ClosetRegions.closetItems(of: layout, in: validRoom).isEmpty {
                    #expect(try Self.encoded(context) == expected, "\(name)/\(variant) in \(mode)")
                }
                #expect(plain.profileID == nil && plain.deferrals == nil && plain.softScoreWithoutDeferrals == nil)
                let text = String(decoding: expected, as: UTF8.self)
                #expect(!text.contains("deferr") && !text.contains("profileID"))
            }
        }
    }

    @Test func aProfileWithoutTheTargetDefersNothing() throws {
        let profile = ProfileTestSupport.profile(tendencies: [Tendency(measure: .plants, minimum: 1, maximum: 2)])
        let (room, layout) = try Self.floatedSofa(0.70)
        let lopsided = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let askew = try fixtureCatalog.layout(room: "living-rect", variant: "armchair-askew")
        for layout in [layout, lopsided, askew] {
            let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            #expect(report.deferrals == [])
            #expect(report.profileID == profile.id)
            #expect(report.softScoreWithoutDeferrals == plain.softScore)
            #expect(report.softScore == plain.softScore)
            #expect(try Self.encoded(report.findings) == Self.encoded(plain.findings))
            #expect(try Self.encoded(report.summaries) == Self.encoded(plain.summaries))
        }
    }

    @Test func aFloatedSofaDefersToFloated() throws {
        let (room, layout) = try Self.floatedSofa(0.70)
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.floatedTarget)
        let finding = try #require(Self.findings(report, "wallAnchoring", item: "sofa-1").first)
        let before = try #require(Self.findings(plain, "wallAnchoring", item: "sofa-1").first)
        #expect(finding.status == .deferred)
        #expect(Self.undeferred(finding, like: before) == before)
        #expect(
            report.deferrals
                == [
                    RuleDeferral(ruleID: "wallAnchoring", dimension: .floated, itemIDs: ["sofa-1"], score: before.score)
                ])
        // The bookshelf's finding stays; so the rule still has a score.
        #expect(report.summaries.first { $0.ruleID == "wallAnchoring" }?.status != .deferred)
    }

    @Test func aSofaTooCloseToFloatIsNotDeferred() throws {
        let (room, layout) = try Self.floatedSofa(0.20)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.floatedTarget)
        let finding = try #require(Self.findings(report, "wallAnchoring", item: "sofa-1").first)
        #expect(finding.status == .fail)
        #expect(finding.measurements.map(\.key) == ["sofaAgainstWall"])
        #expect(report.deferrals == [])
    }

    @Test func casePiecesNeverDefer() throws {
        let (room, layout) = try Self.livingRectGood(["bookshelf-1": (Vec2(x: 0.575, z: 3.3), nil)])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.floatedTarget)
        let finding = try #require(Self.findings(report, "wallAnchoring", item: "bookshelf-1").first)
        #expect(finding.measurements.map(\.key) == ["backGap"])
        #expect(finding.status == .fail)
        #expect(report.deferrals?.contains { $0.itemIDs.contains("bookshelf-1") } == false)
    }

    @Test(arguments: fixtureCatalog.rooms())
    func deferralChangesOnlyTheFindingsItDefers(room name: String) throws {
        #expect(Self.shippedProfiles.count == 16)
        let room = try PreparedRoom(fixtureCatalog.room(name))
        for variant in fixtureCatalog.layouts(forRoom: name) {
            let layout = try fixtureCatalog.layout(room: name, variant: variant)
            let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            for profile in Self.shippedProfiles {
                let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
                let label = "\(name)/\(variant) under \(profile.id)"
                #expect(report.isValid == plain.isValid, "\(label)")
                #expect(report.hardFailureCount == plain.hardFailureCount, "\(label)")
                #expect(report.softScoreWithoutDeferrals == plain.softScore, "\(label)")
                try #require(report.findings.count == plain.findings.count, "\(label)")
                var deferred: [RuleDeferral] = []
                for (finding, before) in zip(report.findings, plain.findings) {
                    if finding.status == .deferred {
                        #expect(finding.severity != .hard, "\(label)")
                        #expect(try Self.encoded(Self.undeferred(finding, like: before)) == Self.encoded(before))
                        // Only `balance` is graded, by a share above 0 and at most 1.
                        let share =
                            finding.ruleID == "balance"
                            ? report.deferrals?.first { $0.ruleID == "balance" }?.share : nil
                        if finding.ruleID == "balance" {
                            #expect(share.map { $0 > 0 && $0 <= 1 } == true, "\(label)")
                        }
                        deferred.append(
                            RuleDeferral(
                                ruleID: finding.ruleID,
                                dimension: try #require(Self.deferredTo[finding.ruleID], "\(finding.ruleID)"),
                                itemIDs: finding.itemIDs, score: finding.score, share: share))
                    } else {
                        #expect(try Self.encoded(finding) == Self.encoded(before), "\(label): \(finding.ruleID)")
                    }
                }
                #expect(report.deferrals == deferred, "\(label)")
                #expect(report.deferrals?.map(\.ruleID) == deferred.map(\.ruleID), "\(label)")
                #expect(report.deferrals?.map(\.itemIDs) == deferred.map(\.itemIDs), "\(label)")
                #expect(report.deferrals?.map(\.score) == deferred.map(\.score), "\(label)")
            }
        }
    }

    @Test func aFloatedSofaKeepsEveryOtherFinding() throws {
        let (room, layout) = try Self.floatedSofa(0.40)
        let profile = try #require(Self.shippedProfiles.first { $0.id == "classical-symmetry" })
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        #expect(Self.findings(report, "wallAnchoring", item: "sofa-1").map(\.status) == [.deferred])
        #expect(report.deferrals?.contains { $0.ruleID == "wallAnchoring" && $0.itemIDs == ["sofa-1"] } == true)
        // Every finding that did not defer, hard and soft, encodes as with no profile.
        try #require(report.findings.count == plain.findings.count)
        var kept = 0
        for (finding, before) in zip(report.findings, plain.findings) where finding.status != .deferred {
            #expect(try Self.encoded(finding) == Self.encoded(before), "\(finding.ruleID) \(finding.itemIDs)")
            kept += 1
        }
        #expect(kept == plain.findings.count - (report.deferrals?.count ?? 0))
        for rule: RuleID in ["passageConnectivity", "primaryWalkway", "routeAvoidsSeating"] {
            #expect(!Self.findings(report, rule).isEmpty)
            #expect(Self.findings(report, rule).allSatisfy { $0.status != .deferred })
        }
        #expect(report.isValid == plain.isValid)
        #expect(report.hardFailureCount == plain.hardFailureCount)
    }

    @Test func aPartlyDeferredRuleScoresItsRemainingFindings() throws {
        let (room, layout) = try Self.floatedSofa(0.70)
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.floatedTarget)
        let anchoring = Self.findings(report, "wallAnchoring")
        let remaining = anchoring.filter { $0.status != .deferred && $0.status != .notApplicable }
        #expect(anchoring.filter { $0.status == .deferred }.map(\.itemIDs) == [["sofa-1"]])
        try #require(!remaining.isEmpty)
        let expected = try #require(RuleReport.ruleScore(remaining.compactMap(\.score)))
        let summary = try #require(report.summaries.first { $0.ruleID == "wallAnchoring" })
        let plainSummary = try #require(plain.summaries.first { $0.ruleID == "wallAnchoring" })
        #expect(summary.score == roundedForReport(expected))
        #expect(summary.status == (remaining.contains { $0.status == .fail } ? .fail : .pass))
        #expect(summary.findingCount == plainSummary.findingCount)
        // The sofa scored below 1, so leaving it out changes the rule's score.
        #expect(try #require(Self.findings(plain, "wallAnchoring", item: "sofa-1").first?.score) < 1)
        #expect(summary.score != plainSummary.score)
        #expect(report.softScoreWithoutDeferrals == plain.softScore)
        #expect(report.softScore != plain.softScore)
    }

    @Test func aRugTurnedOffDirectionsDefersOnlyWhereAllowed() throws {
        let (room, layout) = try Self.livingRectGood(["rug-1": (nil, 20)])
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(Self.findings(plain, "alignment", item: "rug-1").map(\.status) == [.fail])
        for (profile, defers) in [(Self.rugsOnly, true), (Self.bohemianLike, true), (Self.angledOnly, false)] {
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            let status = Self.findings(report, "alignment", item: "rug-1").first?.status
            #expect(status == (defers ? .deferred : .fail), "\(profile.allowsRugsOffDirections)")
            #expect(
                report.deferrals
                    == (defers
                        ? [RuleDeferral(ruleID: "alignment", dimension: .angledPieces, itemIDs: ["rug-1"], score: 0)]
                        : []))
        }
    }

    @Test func furnitureOffTheProfilesYawsNeverDefers() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "armchair-askew")
        let chair = try #require(layout.item("armchair-1"))
        let zone = layout.zones.first { $0.id == chair.zoneID }
        let yaws = ProfileYaws.yaws(for: chair, zone: zone, in: room, layout: layout, profile: Self.bohemianLike)
        #expect(yaws.allSatisfy { RoomDirections.difference($0, chair.yawDegrees, period: 360) > 1 })
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.bohemianLike)
        #expect(Self.findings(report, "alignment", item: "armchair-1").map(\.status) == [.fail])
        // Only the rug's finding defers, as every rug's does under a profile that lets rugs turn.
        #expect(report.deferrals?.map(\.itemIDs) == [["rug-1"]])
    }

    @Test func aChairOnAFifteenDegreeStepDefersOnlyUnderAnAngledProfile() throws {
        // 255° is a 15° step, 15° from the room's 270° and 30° from 225°, and not the yaw facing the TV (about 206°).
        let (room, layout) = try Self.livingRectGood(["armchair-1": (nil, 255)])
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(Self.findings(plain, "alignment", item: "armchair-1").map(\.status) == [.fail])
        for (profile, defers) in [(Self.angledOnly, true), (Self.bohemianLike, true), (Self.rugsOnly, false)] {
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            #expect(
                Self.findings(report, "alignment", item: "armchair-1").map(\.status) == [defers ? .deferred : .fail])
            let chairs = report.deferrals?.filter { $0.itemIDs != ["rug-1"] }
            #expect(chairs?.map(\.itemIDs) == (defers ? [["armchair-1"]] : []))
        }
        let none = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: nil)
        #expect(try Self.encoded(none) == Self.encoded(plain))
    }

    @Test func aChairOnTheRoomsDirectionsNeverDefers() throws {
        let (room, layout) = try Self.livingRectGood([:])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.angledOnly)
        #expect(Self.findings(report, "alignment").allSatisfy { $0.status != .deferred })
        #expect(report.deferrals == [])
    }

    @Test func aChairFacingItsFocalPointDefers() throws {
        // Turned 25° off the room's 180° to face the TV from 3 m, a yaw on no 15° step (195° and 210° are the nearest).
        let tv = Vec2(x: 1.775, z: 0.25)
        let yaw = 205.0
        let facing = Vec2(x: sin(yaw * .pi / 180), z: cos(yaw * .pi / 180))
        let (room, layout) = try Self.livingRectGood(["armchair-1": (tv - facing * 3, yaw)])
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(Self.findings(plain, "alignment", item: "armchair-1").map(\.status) == [.fail])
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.angledOnly)
        #expect(Self.findings(report, "alignment", item: "armchair-1").map(\.status) == [.deferred])
        #expect(report.deferrals?.map(\.ruleID) == ["alignment"])
        let unangled = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.rugsOnly)
        #expect(Self.findings(unangled, "alignment", item: "armchair-1").map(\.status) == [.fail])
    }

    @Test func everyModeDefersAlike() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let lopsided = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let (_, floated) = try Self.floatedSofa(0.70)
        let (_, rugTurned) = try Self.livingRectGood(["rug-1": (nil, 20), "armchair-1": (nil, 255)])
        let profile = ProfileTestSupport.profile(
            tendencies: [
                Tendency(measure: .symmetry, minimum: 0, maximum: nil),
                Tendency(measure: .floated, minimum: 0.5, maximum: nil),
            ], allowsRugsOffDirections: true, allowsAngledFurniture: true)
        for layout in [lopsided, floated, rugTurned] {
            let full = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
            let scores = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores, profile: profile)
            #expect(full.deferrals?.isEmpty == false)
            #expect(full.deferrals == scores.deferrals)
            #expect(full.findings.map(\.status) == scores.findings.map(\.status))
            #expect(full.findings.map(\.score) == scores.findings.map(\.score))
            #expect(full.summaries.map(\.status) == scores.summaries.map(\.status))
            #expect(full.summaries.map(\.score) == scores.summaries.map(\.score))
            #expect(full.softScore == scores.softScore)
            #expect(full.softScoreWithoutDeferrals == scores.softScoreWithoutDeferrals)
            for mode in [EvaluationMode.hardOnly, .firstHardFailure] {
                let hard = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, profile: profile)
                #expect(hard.deferrals == [])
                #expect(hard.findings.allSatisfy { $0.status != .deferred })
            }
        }
    }

    @Test func aDeferredFindingDrawsNothing() throws {
        let validRoom = try fixtureCatalog.room("living-rect")
        let room = try PreparedRoom(validRoom)
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.symmetryTarget)
        var withoutDeferred = report
        withoutDeferred.findings.removeAll { $0.status == .deferred }
        for clearances in [PlanOptions.ClearanceDisplay.failing, .all] {
            var options = PlanOptions()
            options.showClearances = clearances
            let scene = PlanSceneBuilder.build(room: validRoom, layout: layout, report: report, options: options)
            let expected = PlanSceneBuilder.build(
                room: validRoom, layout: layout, report: withoutDeferred, options: options)
            #expect(scene == expected)
            let plainScene = PlanSceneBuilder.build(room: validRoom, layout: layout, report: plain, options: options)
            func soft(_ scene: PlanScene) -> Int { scene.elements.filter { $0.style == .softViolation }.count }
            #expect(soft(scene) < soft(plainScene))
        }
    }

    @Test func aDeferredFindingOnAnItemDrawsNothing() throws {
        let validRoom = try fixtureCatalog.room("living-rect")
        let cases: [((PreparedRoom, Layout), DesignProfile, String)] = [
            (try Self.floatedSofa(0.70), Self.floatedTarget, "sofa-1"),
            (try Self.livingRectGood(["rug-1": (nil, 20)]), Self.rugsOnly, "rug-1"),
        ]
        for ((room, layout), profile, item) in cases {
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            let deferred = report.findings.filter { $0.status == .deferred }
            #expect(deferred.contains { $0.itemIDs == [item] }, "\(item)")
            var withoutDeferred = report
            withoutDeferred.findings.removeAll { $0.status == .deferred }
            for clearances in PlanOptions.ClearanceDisplay.allCases {
                var options = PlanOptions()
                options.showClearances = clearances
                let scene = PlanSceneBuilder.build(room: validRoom, layout: layout, report: report, options: options)
                let expected = PlanSceneBuilder.build(
                    room: validRoom, layout: layout, report: withoutDeferred, options: options)
                #expect(scene == expected, "\(item), \(clearances)")
            }
        }
    }

    /// The soft score `report`'s summaries give with `balance` at `keep` of its weight: what a graded deferral must
    /// equal.
    static func scoreKeepingBalance(_ report: RuleReport, keep: Double) -> Double {
        var weighted = 0.0
        var total = 0.0
        for (rule, summary) in zip(RuleCatalog.standard.rules, report.summaries) {
            guard let weight = rule.severity.weight, let score = summary.score else { continue }
            let factor = rule.id == "balance" ? keep : 1
            weighted += weight * factor * score
            total += weight * factor
        }
        return total > 0 ? weighted / total : 1
    }

    /// A fully met `symmetry` target defers `balance` in full, and a fully missed one not at all.
    @Test func aMetSymmetryTargetDefersBalanceFullyAndAMissedOneNotAtAll() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let symmetry = try #require(TendencyReadings.measure(layout, in: room)[.symmetry])
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout)

        let met = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: Self.symmetryTarget)
        let full = try #require(met.deferrals?.first { $0.ruleID == "balance" })
        #expect(full.share == 1)
        #expect(met.summaries.first { $0.ruleID == "balance" }?.score == nil)
        #expect(abs(met.softScore - Self.scoreKeepingBalance(plain, keep: 0)) < 1e-4)

        // A minimum more than one scale above the reading: missed in full, so `balance` is not deferred.
        let minimum = min(symmetry + RuleConstants.standard.tendencyRatioScale + 0.01, 1)
        try #require(minimum - symmetry > RuleConstants.standard.tendencyRatioScale)
        let missed = RuleCatalog.standard.evaluate(
            prepared: room, layout: layout,
            profile: ProfileTestSupport.profile(
                tendencies: [Tendency(measure: .symmetry, minimum: minimum, maximum: nil)]))
        #expect(missed.deferrals == [])
        #expect(missed.findings.allSatisfy { $0.status != .deferred })
        #expect(missed.softScore == plain.softScore)
        #expect(try Self.encoded(missed.findings) == Self.encoded(plain.findings))
    }

    /// Between the two, the share deferred is `1 − miss` and `balance` counts at the share not deferred, so as the
    /// target rises past the reading the score runs linearly from fully deferred to as with no profile; and as a
    /// chair moves off its mirror image in 1 cm steps the share moves in small steps and the score is always that sum.
    @Test func aBalanceDeferralIsGradedWithNoStep() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let base = try fixtureCatalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let symmetry = try #require(TendencyReadings.measure(base, in: room)[.symmetry])
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: base)
        let scale = RuleConstants.standard.tendencyRatioScale
        var previous: Double?
        for step in 0...20 {
            let minimum = min(symmetry + scale * Double(step) / 20, 1)
            let miss = min(max(minimum - symmetry, 0) / scale, 1)
            let report = RuleCatalog.standard.evaluate(
                prepared: room, layout: base,
                profile: ProfileTestSupport.profile(
                    tendencies: [Tendency(measure: .symmetry, minimum: minimum, maximum: nil)]))
            let expected = Self.scoreKeepingBalance(plain, keep: miss)
            #expect(abs(report.softScore - expected) < 1e-4, "step \(step)")
            if let share = report.deferrals?.first(where: { $0.ruleID == "balance" })?.share {
                #expect(abs(share - (1 - miss)) < 1e-9, "step \(step)")
            }
            if let previous { #expect(abs(report.softScore - previous) < 0.01, "step \(step)") }
            previous = report.softScore
        }

        // A layout moving from asymmetric to symmetric: `living-rect/good`'s armchair slid onto the TV's axis
        // (x = 1.775), where it is its own mirror image; past half `symmetryReach` from the axis it has no partner.
        let profile = ProfileTestSupport.profile(tendencies: [Tendency(measure: .symmetry, minimum: 0.75, maximum: nil)]
        )
        var lastShare: Double?
        var shares: [Double] = []
        for step in 0...70 {
            let (_, layout) = try Self.livingRectGood([
                "armchair-1": (Vec2(x: 2.475 - 0.01 * Double(step), z: 3.425), nil)
            ])
            let plainHere = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
            let share = report.deferrals?.first { $0.ruleID == "balance" }?.share ?? 0
            shares.append(share)
            #expect(abs(report.softScore - Self.scoreKeepingBalance(plainHere, keep: 1 - share)) < 1e-4, "step \(step)")
            if let lastShare { #expect(abs(share - lastShare) < 0.05, "step \(step): \(lastShare) → \(share)") }
            lastShare = share
        }
        #expect((shares.max() ?? 0) - (shares.min() ?? 0) > 0.1, "\(shares)")
    }

    /// Every styled sample (decision 284) is hard-valid under the profile it names, and its report carries that ID.
    @Test func everyStyleSampleIsValidUnderItsOwnProfile() throws {
        var checked = 0
        for room in fixtureCatalog.rooms() {
            for variant in fixtureCatalog.layouts(forRoom: room)
            where variant.hasPrefix("style-") && variant != "style-none" {
                let profileID = String(variant.dropFirst("style-".count))
                let layout = try fixtureCatalog.layout(room: room, variant: variant)
                #expect(layout.provenance.profileID == profileID, "\(room)/\(variant)")
                let profile = try #require(Self.shippedProfiles.first { $0.id == profileID }, "\(profileID)")
                let report = RuleCatalog.standard.evaluate(
                    room: try fixtureCatalog.room(room), layout: layout, profile: profile)
                #expect(report.isValid, "\(room)/\(variant)")
                #expect(report.profileID == profileID, "\(room)/\(variant)")
                checked += 1
            }
        }
        #expect(checked == 16)
    }
}
