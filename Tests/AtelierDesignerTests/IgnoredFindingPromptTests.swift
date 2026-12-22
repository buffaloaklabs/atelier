import AtelierCore
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierDesigner

/// What a critic and the blind judge read of the findings the owner ignored: their names, and nothing the owner wrote
/// (decision 1410).
struct IgnoredFindingPromptTests {
    private static let note = "we never use this door"
    private static let line = "The owner accepted: Door swing clear on door-1"

    private let brief = DesignBrief(
        text: "A living room for movie nights.", roomType: .livingRoom, requiredZones: [], requiredKinds: [],
        keptItems: [])

    /// `living-rect/chair-in-door-swing` with its door-swing failure ignored, with a note.
    private func ignoredSwing() throws -> (room: PreparedRoom, layout: Layout) {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("living-rect"))
        var layout = try fixtures.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        let identity = try #require(report.findingIdentities[index])
        layout.ignoredFindings = [
            try #require(
                IgnoredFinding(
                    report.findings[index], identity: identity, note: Self.note,
                    at: Date(timeIntervalSince1970: 1_800_000_000)))
        ]
        return (room, layout)
    }

    private func review(_ room: PreparedRoom, _ layout: Layout) -> String {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let table = CandidateComparison.table([
            CandidateComparison.Row(
                id: "a", profileTitle: nil, report: report, fit: ProfileFit.measure(layout, in: room, profile: nil),
                itemCount: layout.items.count)
        ])
        let (instructions, prompt) = CritiquePrompt.review(
            room: room.room, brief: brief, candidate: CritiquePrompt.Candidate(id: "a", layout: layout, report: report),
            comparison: table, selection: nil)
        return instructions + "\n" + prompt
    }

    private func count(_ text: String, in whole: String) -> Int {
        whole.components(separatedBy: text).count - 1
    }

    @Test func theReviewPromptNamesWhatTheOwnerAccepted() throws {
        let (room, layout) = try ignoredSwing()
        let prompt = review(room, layout)
        // Under the table by the candidate's ID, and in the candidate's own report.
        #expect(count("a: " + Self.line, in: prompt) == 1)
        #expect(count("\n" + Self.line + "\n", in: prompt) == 1)
        #expect(count(Self.line, in: prompt) == 2)
        for hidden in [
            Self.note, "ignoredFindings", "swingReach", "reach into the swing", "2027-01-15", "FAIL doorSwing",
        ] {
            #expect(!prompt.contains(hidden), "\(hidden)")
        }
        #expect(prompt.contains("Every hard rule passes but for what the owner accepted."))
        #expect(!review(room, layout.withoutIgnoredFindings()).contains("owner accepted"))
    }

    /// Verbose too, a report for a model gives no measurement of an ignored finding, and its header says nothing of the
    /// score without ignores.
    @Test func aReportForAModelGivesNoNumberForAnIgnoredFinding() throws {
        let (room, layout) = try ignoredSwing()
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        for verbose in [false, true] {
            let text = ReportFormatter.text(
                report, room: room.room, layout: layout, verbose: verbose, units: .meters)
            #expect(count(Self.line, in: text) == 1)
            for hidden in [Self.note, "reach into the swing", "without them", "Ignored:", "′"] {
                #expect(!text.contains(hidden), "\(hidden), verbose \(verbose)")
            }
        }
    }

    @Test func thePlacementJSONHoldsNoIgnores() throws {
        let (_, layout) = try ignoredSwing()
        let placement = CritiquePrompt.placement(layout)
        #expect(!placement.contains("ignoredFindings"))
        #expect(!placement.contains(Self.note))
        #expect(placement == CritiquePrompt.placement(layout.withoutIgnoredFindings()))
    }

    @Test func theJudgePromptHoldsNoIgnores() throws {
        let (room, layout) = try ignoredSwing()
        let canonical = JudgePrompt.canonical(layout, letter: "A")
        #expect(canonical.ignoredFindings == nil)
        #expect(canonical == JudgePrompt.canonical(layout.withoutIgnoredFindings(), letter: "A"))
        let prompt = JudgePrompt.prompt(
            room: room.room, brief: brief, layouts: [("A", canonical)],
            labels: [JudgePrompt.Label(profile: nil, noneID: "none")])
        #expect(!prompt.prompt.contains("accepted"))
        #expect(!prompt.prompt.contains(Self.note))
    }

    /// A revision that takes the chair 10 cm deeper into the swing makes the accepted finding a hard failure again, so
    /// the placement it asks for never replaces the candidate's: the loop keeps only what repair makes valid of it, in
    /// which the accepted finding is no worse than it was.
    @Test func aRevisionThatWorsensAnAcceptedFindingIsNotKept() async throws {
        let (room, layout) = try ignoredSwing()
        let chair = try #require(layout.item("armchair-1")).position
        let deeper = Vec2(x: chair.x, z: chair.z - 0.1)
        let edited = try #require(
            EditApplier.apply([.move(itemID: "armchair-1", position: deeper)], to: layout, in: room).layout)
        let worse = RuleCatalog.standard.evaluate(prepared: room, layout: edited)
        #expect(!worse.isValid)
        #expect(worse.ignores?.map(\.outcome) == [.worse])

        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move("armchair-1", deeper.x, deeper.z)),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: brief, candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)],
            playbook: nil)
        let review = try #require(outcome.rounds.first?.reviews.first)
        #expect(review.applied == [0])
        let kept = outcome.candidates[0].layout
        #expect(kept.item("armchair-1")?.position != deeper)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: kept)
        #expect(report.isValid)
        #expect(report.ignores?.contains { $0.outcome == .worse } == false)
        // Repair keeps the owner's ignores, so the layout chosen still holds them.
        #expect(kept.ignoredFindings == layout.ignoredFindings)
        #expect(outcome.chosen?.ignoredFindings == layout.ignoredFindings)
    }

    /// Moving the ceiling light farther off center makes an accepted soft finding worse and leaves the layout valid
    /// and over the floor, so only the accepted finding stops it. The record says how for a person; the critic is told
    /// the rule and the items alone.
    @Test func aValidRevisionThatWorsensAnAcceptedSoftFindingIsNotKept() async throws {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("living-rect"))
        var layout = try fixtures.layout(room: "living-rect", variant: "ceiling-light-off-center")
        let light = try #require(layout.item("ceiling-light-1")).position
        let ignore = try ignore("ceilingLightCentered", in: room, layout)
        layout.ignoredFindings = [ignore]
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)

        let (record, prompt) = try await secondReview(
            room, layout, moving: "ceiling-light-1", to: Vec2(x: light.x + 0.3, z: light.z))
        #expect(record.repairRejection == nil)
        let after = try #require(record.softScoreAfter)
        #expect(after >= 0.95 * record.softScoreBefore)
        let worse = try #require(record.worsenedIgnore)
        #expect(worse.identity == ignore.identity)
        let reason = try #require(worse.reason)
        #expect(reason.contains(String(format: "%.2f", try #require(ignore.value))), "\(reason)")
        #expect(!prompt.contains(reason))
        #expect(
            prompt.contains(
                "- The revised layout was not kept: it makes a finding the owner accepted worse, ceilingLightCentered for "
                    + "\(ignore.identity.subjectIDs.joined(separator: ", ")), so the candidate stays as it was."),
            "\(prompt.suffix(5000))")
    }

    // MARK: - The critic's add

    /// One critique of `living-rect/ceiling-light-off-center` with its light's finding ignored: `answers`, then a
    /// review that keeps it and the choice, with a placer that answers `placed`. The ignores the placer was given are
    /// `given`.
    private func critiqueWithAdds(
        _ revision: String..., placing placed: PlacedItem?
    ) async throws -> (outcome: CritiqueOutcome, layout: Layout, given: [IgnoredFinding]?, prompt: String) {
        let fixtures = FixtureCatalog(root: fixturesRoot)
        let room = try PreparedRoom(fixtures.room("living-rect"))
        var layout = try fixtures.layout(room: "living-rect", variant: "ceiling-light-off-center")
        layout.ignoredFindings = [try ignore("ceilingLightCentered", in: room, layout)]
        let model = ScriptedLanguageModel(responses: [
            #"{"keep": false, "rationale": "Made up.", "revisions": [\#(revision.joined(separator: ", "))]}"#,
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("a"),
        ])
        let given = Locked<[IgnoredFinding]?>(nil)
        var loop = CritiqueLoop.scripted(model)
        loop.addPlacer = ClosureCriticAddPlacer { _, _, layout, _, _ in
            given.withLock { $0 = layout.ignoredFindings }
            return placed
        }
        let outcome = await loop.run(
            room: room, brief: brief, candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)],
            playbook: nil)
        let prompts = model.requests.map(\.prompt)
        try #require(prompts.count == 3)
        for prompt in prompts {
            for hidden in [Self.note, "ignored it", "it was "] { #expect(!prompt.contains(hidden), "\(hidden)") }
        }
        return (outcome, layout, given.withLock { $0 }, prompts[1])
    }

    private static let lamp = PlacedItem(
        id: "table-lamp-2", kind: .tableLamp, name: "Table lamp", size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
        position: Vec2(x: 1.8, z: 3.2), yawDegrees: 180, elevation: 0.43, mount: .surface, locked: false,
        placedBy: .designer, zoneID: "media")

    /// A revision with an add is refused for an accepted finding it makes worse, as one without is, add and all.
    @Test func aRevisionWithAnAddThatWorsensAnAcceptedFindingIsNotKept() async throws {
        let light = try #require(
            FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "ceiling-light-off-center")
                .item("ceiling-light-1")
        ).position
        let (outcome, layout, given, prompt) = try await critiqueWithAdds(
            ScriptedCritiqueAnswers.move("ceiling-light-1", light.x + 0.3, light.z),
            ScriptedCritiqueAnswers.add("tableLamp", zone: "media"), placing: Self.lamp)
        let record = try #require(outcome.rounds.first?.reviews.first)
        #expect(record.applied == [0, 1])
        #expect(!record.revisionKept)
        #expect(record.worsenedIgnore?.identity.ruleID == "ceilingLightCentered")
        #expect(given == layout.ignoredFindings)
        #expect(outcome.chosen?.items == layout.items)
        #expect(outcome.chosen?.ignoredFindings == layout.ignoredFindings)
        #expect(
            prompt.contains("it makes a finding the owner accepted worse, ceilingLightCentered for "),
            "\(prompt.suffix(3000))")
    }

    /// An add nowhere takes is reported in the words it always was, which say nothing of what is accepted.
    @Test func anAddWithNoPlaceSaysNothingOfTheIgnores() async throws {
        let (outcome, _, _, prompt) = try await critiqueWithAdds(
            ScriptedCritiqueAnswers.add("bed", zone: "media"), placing: nil)
        let issue = try #require(outcome.rounds.first?.reviews.first?.issues.first)
        #expect(issue.problem == "is 'bed', and nowhere takes one without failing a hard rule")
        #expect(prompt.contains(issue.problem))
    }

    // MARK: - Rejected revisions

    /// `living-rect` with a sofa and an armchair at (`x`, `z`) facing it, and a locked side table when `table` is true.
    private func seats(_ room: PreparedRoom, x: Double, z: Double, table: Bool = false) -> Layout {
        func item(
            _ id: String, _ kind: FurnitureKind, _ size: ItemSize, _ position: Vec2, yaw: Double = 0,
            locked: Bool = false, zoneID: String? = nil
        ) -> PlacedItem {
            PlacedItem(
                id: id, kind: kind, name: id, size: size, position: position, yawDegrees: yaw, elevation: 0,
                mount: .floor, locked: locked, placedBy: locked ? .user : .designer, zoneID: zoneID)
        }
        var items = [
            item(
                "sofa-1", .sofa, ItemSize(width: 2.2, depth: 0.95, height: 0.85), Vec2(x: 1.8, z: 4.405), yaw: 180,
                locked: true, zoneID: "seating"),
            item(
                "armchair-1", .armchair, ItemSize(width: 0.85, depth: 0.85, height: 0.85), Vec2(x: x, z: z),
                zoneID: "seating"),
        ]
        if table {
            items.append(
                item(
                    "side-table-1", .sideTable, ItemSize(width: 0.45, depth: 0.45, height: 0.55),
                    Vec2(x: 1.225, z: 2.905), locked: true))
        }
        return Layout(
            id: "seats", roomID: room.room.id, name: "Seats", items: items,
            zones: [Zone(id: "seating", purpose: .conversation)],
            provenance: LayoutProvenance(path: .direct, model: nil, createdAt: Date(timeIntervalSince1970: 0)))
    }

    /// The ignore of the one finding of `rule` in `layout`, with the note.
    private func ignore(_ rule: RuleID, in room: PreparedRoom, _ layout: Layout) throws -> IgnoredFinding {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == rule && $0.canBeIgnored }, "no \(rule)")
        let identity = try #require(report.findingIdentities[index])
        let problems = FindingProblems.problems(
            of: report.findings[index], identity: identity, in: room, layout: layout)
        return try #require(
            IgnoredFinding(
                report.findings[index], identity: identity, problems: problems, note: Self.note,
                at: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    /// Two rounds over `layout`, the first moving the chair to (`x`, `z`), which is not kept: the first review's
    /// record and the second review's prompt.
    private func secondReview(
        _ room: PreparedRoom, _ layout: Layout, movingTo x: Double, _ z: Double
    ) async throws -> (record: CandidateReviewRecord, prompt: String) {
        try await secondReview(room, layout, moving: "armchair-1", to: Vec2(x: x, z: z))
    }

    private func secondReview(
        _ room: PreparedRoom, _ layout: Layout, moving itemID: String, to position: Vec2
    ) async throws -> (record: CandidateReviewRecord, prompt: String) {
        let model = ScriptedLanguageModel(responses: [
            ScriptedCritiqueAnswers.revise(ScriptedCritiqueAnswers.move(itemID, position.x, position.z)),
            ScriptedCritiqueAnswers.keep, ScriptedCritiqueAnswers.choose("a"),
        ])
        let outcome = await CritiqueLoop.scripted(model).run(
            room: room, brief: brief, candidates: [CritiqueCandidate(id: "a", layout: layout, profile: nil)],
            playbook: nil)
        #expect(outcome.rounds.count == 2)
        let record = try #require(outcome.rounds.first?.reviews.first)
        #expect(record.applied == [0])
        #expect(!record.revisionKept)
        let prompts = model.requests.map(\.prompt)
        try #require(prompts.count == 3)
        for prompt in prompts {
            for hidden in [Self.note, "ignored it", "it was ", "makes the ignored", "2027-01-15"] {
                #expect(!prompt.contains(hidden), "\(hidden)")
            }
        }
        return (record, prompts[1])
    }

    /// An ignored overlap the critic makes far worse comes back as a hard failure repair cannot clear. The person's
    /// record says how it got worse; the critic is told the rule and the items alone.
    @Test func aRejectionForAWorseHardFindingTellsTheCriticNoValue() async throws {
        let room = try PreparedRoom(FixtureCatalog(root: fixturesRoot).room("living-rect"))
        // The chair stands about 0.09 m into the sofa's front, at its end, where both can still be reached.
        var layout = seats(room, x: 2.9, z: 3.6)
        let ignore = try ignore("noOverlap", in: room, layout)
        layout.ignoredFindings = [ignore]
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)

        let (record, prompt) = try await secondReview(room, layout, movingTo: 1.8, 4.405)
        let stored = Length.feetAndInches(try #require(ignore.value))
        let rejection = try #require(record.repairRejection)
        #expect(rejection.contains("Worse than when you ignored it: it was \(stored)"), "\(rejection)")
        #expect(!prompt.contains(stored))
        #expect(prompt.contains("- Repair could not make the edited layout valid, so the candidate stays as it was: "))
        #expect(prompt.contains("stays as it was: noOverlap fails for "), "\(prompt.suffix(5000))")
    }

    /// The one move that clears the chair off the locked table would make the ignored distance worse, so repair
    /// rejects the revision. The person's message gives the distances; the critic's does not.
    @Test func aRejectionForAWorseSoftFindingTellsTheCriticNoValue() async throws {
        let room = try PreparedRoom(FixtureCatalog(root: fixturesRoot).room("living-rect"))
        let ignore = try ignore("conversationDistance", in: room, seats(room, x: 1.8, z: 4.405 - 2.12))
        var layout = seats(room, x: 1.9, z: 4.405 - 2.12, table: true)
        layout.ignoredFindings = [ignore]
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)

        let (record, prompt) = try await secondReview(room, layout, movingTo: 1.8, 4.405 - 2.12)
        let stored = Length.feetAndInches(try #require(ignore.value))
        let rejection = try #require(record.repairRejection)
        #expect(rejection.contains("makes the ignored conversationDistance (armchair-1, sofa-1) worse"), "\(rejection)")
        #expect(rejection.contains(stored), "\(rejection)")
        #expect(!prompt.contains(stored))
        #expect(prompt.contains("stays as it was: noOverlap fails for "), "\(prompt.suffix(5000))")
        #expect(prompt.contains("a finding the owner accepted worse"))
    }

    /// A layout with nothing ignored gives the critic repair's own message.
    @Test func aRejectionWithoutIgnoresIsRepairsOwnMessage() async throws {
        let room = try PreparedRoom(FixtureCatalog(root: fixturesRoot).room("living-rect"))
        let (record, prompt) = try await secondReview(room, seats(room, x: 1.3, z: 3.2), movingTo: 1.8, 4.405)
        let rejection = try #require(record.repairRejection)
        #expect(
            prompt.contains(
                "- Repair could not make the edited layout valid, so the candidate stays as it was: \(rejection)\n"))
    }
}
