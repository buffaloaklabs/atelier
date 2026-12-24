import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Requests over a layout with ignored findings: `living-rect/chair-in-door-swing` with the armchair's door swing
/// ignored (decisions 1206, 1210, 1404 and 1409).
struct ConversationIgnoreTests {
    /// A search small enough for a debug build.
    private static let small = SolverOptions(
        count: 3, beamWidth: 3, posesPerItem: 8, hillClimbSteps: 5, evaluationBudget: 60, workers: 2,
        retryBudgetFactor: 1)

    private func context(_ room: PreparedRoom, _ layout: Layout) throws -> EditResolverContext {
        EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: "chair-in-door-swing", profile: nil,
            profiles: try Playbook.load(from: repoRoot.appending(path: "Playbook")).profiles,
            pieces: try fixtureCatalog.pieces().pieces, solverOptions: Self.small, now: IgnoredFixture.date)
    }

    private func proposals(_ resolution: EditResolution) throws -> [EditProposal] {
        guard case .proposals(let proposals) = resolution else {
            Issue.record("Expected proposals, got \(resolution)")
            throw CancellationError()
        }
        return proposals
    }

    /// The solver judges the kept armchair's ignored failure as the session does, so the reading zone's other
    /// arrangements are found (decision 1409).
    @Test func anotherArrangementIsFoundAroundAnIgnoredFailure() async throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let context = try context(room, ignored)
        #expect(context.report.isValid)
        let made = try proposals(
            await EditResolver.resolve([.tryAlternative(scope: .zone(id: "reading"))], in: context))
        #expect(!made.isEmpty)
        for proposal in made {
            #expect(proposal.isValid)
            #expect(proposal.layout.ignoredFindings == ignored.ignoredFindings)
            #expect(proposal.report == RuleCatalog.standard.evaluate(prepared: room, layout: proposal.layout))
        }
    }

    /// An item placed again by its own arrangement keeps its ignores: an elevation change is a `remove` and a `place`
    /// (decision 1206).
    @Test func anItemRaisedKeepsItsIgnores() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        var target = ignored
        let index = try #require(target.items.firstIndex { $0.id == "armchair-1" })
        target.items[index].elevation = 0.02
        let operations = PoseOperations.operations(from: ignored, to: target, itemIDs: ["armchair-1"], room: room)
        #expect(operations.count == 2)
        let proposal = try EditResolver.proposal(
            operations, title: "Made-up title", stepName: "Made-up Step", notes: [],
            requested: .tryAlternative(scope: .room), in: context(room, ignored)
        ).get()
        #expect(proposal.layout.ignoredFindings == ignored.ignoredFindings)
        var session = EditSession(layout: ignored, variant: "chair-in-door-swing", room: room, profiles: [])
        _ = try session.apply(
            operations, named: proposal.stepName,
            request: EditRequestRecord(words: "Made-up words", requested: proposal.requested))
        #expect(session.layout == proposal.layout)
    }

    /// With no arrangement to offer, the words say the layout fails a hard rule only when a failure is not ignored.
    @Test func anIgnoredFailureIsNotTheReasonNothingWasFound() async throws {
        let (room, plain, ignored) = try IgnoredFixture.ignoredSwing()
        func words(_ layout: Layout) async throws -> String {
            let resolution = await EditResolver.resolve(
                [.tryAlternative(scope: .zone(id: "reading"))], in: try context(room, layout), shouldStop: { false },
                solve: { input in
                    #expect(input.ignoredFindings == layout.ignoredFindings)
                    return SolverOutput(
                        layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0,
                        seed: input.seed)
                })
            guard case .refusal(let words) = resolution else {
                Issue.record("Expected a refusal, got \(resolution)")
                throw CancellationError()
            }
            return words
        }
        #expect(try await words(ignored).hasSuffix("Ask again to try more."))
        #expect(try await words(plain).contains("hard rule"))
    }

    /// A move, a swap, a restyle, an add and a removal of something else keep the ignores, and each is judged as the
    /// session judges it: kept, the session has the proposal's layout, report and change.
    @Test func everyProposalKeepsTheIgnoresAndReadsThem() async throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let context = try context(room, ignored)
        let swap = SwapConstraint(
            sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [], words: "another chair")
        let requests: [RequestedEdit] = [
            .move(itemID: "coffee-table-1", direction: .left, distance: 0.1),
            .swap(itemID: "armchair-1", constraint: swap),
            .restyle(profileID: "japandi", instruction: ""),
            .add(AddRequest(kind: .sideTable, zoneID: nil, besideItemID: nil, pieceID: nil)),
            .remove(itemID: "plant-1"),
            .changeZoneIntent(zoneID: "reading", purpose: .storage),
        ]
        for request in requests {
            let made = try proposals(await EditResolver.resolve([request], in: context))
            #expect(!made.isEmpty, "\(request)")
            for proposal in made {
                guard case .apply(let operations) = proposal.action else {
                    Issue.record("\(request) made an import")
                    continue
                }
                #expect(proposal.layout.ignoredFindings == ignored.ignoredFindings, "\(proposal.title)")
                #expect(proposal.isValid, "\(proposal.title)")
                #expect(proposal.delta.scoreBefore == context.report.softScore)
                #expect(proposal.delta.validBefore)
                var session = EditSession(
                    layout: ignored, variant: "chair-in-door-swing", room: room, profiles: context.profiles)
                let outcome = try session.apply(
                    operations, named: proposal.stepName,
                    request: EditRequestRecord(words: "Made-up words", requested: proposal.requested))
                guard case .applied(let delta) = outcome else {
                    Issue.record("\(proposal.title): \(outcome)")
                    continue
                }
                #expect(session.layout.ignoredFindings == ignored.ignoredFindings)
                #expect(session.report == proposal.report, "\(proposal.title)")
                #expect(delta == proposal.delta, "\(proposal.title)")
            }
        }
    }

    /// The owner asked for the move, so it is offered, with the finding back among its failures. The turn a later
    /// prompt carries says nothing of it (decision 1407).
    @Test func aProposalThatMakesAnIgnoredFindingWorseIsOffered() async throws {
        let (room, _, plainIgnored) = try IgnoredFixture.ignoredSwing()
        var ignored = plainIgnored
        ignored.ignoredFindings?[0].note = "Made-up private note"
        let context = try context(room, ignored)
        // The chair faces −x, so its left is −z, deeper into the swing.
        let made = try proposals(
            await EditResolver.resolve([.move(itemID: "armchair-1", direction: .left, distance: 0.08)], in: context))
        let proposal = try #require(made.first)
        #expect(!proposal.isValid)
        let identity = try #require(ignored.ignoredFindings?.first?.identity)
        let change = try #require(proposal.delta.changed.first { $0.identity == identity })
        #expect(change.change == .newHardFailure)
        #expect(change.after?.message.contains("Worse than when you ignored it") == true)
        #expect(proposal.layout.ignoredFindings == ignored.ignoredFindings)

        let nothing = await EditResolver.resolve(
            [.tryAlternative(scope: .item(id: "armchair-1"))], in: context, shouldStop: { false },
            solve: { input in
                SolverOutput(
                    layouts: [], unplaced: [], failedRelationships: [], roomProblem: nil, evaluations: 0,
                    seed: input.seed)
            })
        guard case .refusal(let refusal) = nothing else {
            Issue.record("Expected a refusal, got \(nothing)")
            return
        }
        for answer in [ConversationTurn.Answer.proposals(made), .refusal(refusal)] {
            let summary = ConversationTurn(words: "Made-up words", answer: answer, modelName: nil).summary.lowercased()
            for hidden in ["private note", "ignore", "worse than", "it was "] {
                #expect(!summary.contains(hidden), "\(summary)")
            }
        }
    }

    /// A removal asked for forgets the ignores that name the item, as every edit's does (decision 1404).
    @Test func removingTheItemForgetsItsIgnore() async throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let made = try proposals(
            await EditResolver.resolve([.remove(itemID: "armchair-1")], in: try context(room, ignored)))
        #expect(made.count == 1 && made.first?.layout.ignoredFindings == nil)
    }

    /// An item removed and one just like it added in the same request: the new one has an ID of its own, so it takes none
    /// of the old one's ignores (decision 1500).
    @Test func anItemAddedInPlaceOfOneRemovedTakesNoneOfItsIgnores() async throws {
        var (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let index = try #require(ignored.items.firstIndex { $0.id == "armchair-1" })
        // Just what an add makes: the kind's own name and usual size.
        let usual = ItemFactory.item(kind: .armchair, at: .zero, in: ignored)
        ignored.items[index].name = usual.name
        ignored.items[index].size = usual.size
        ignored.ignoredFindings = nil
        ignored.ignoredFindings = [try IgnoredFixture.ignore("doorSwingClear", in: room, ignored)]
        let zoneID = try #require(ignored.items[index].zoneID)
        let made = try proposals(
            await EditResolver.resolve(
                [
                    .remove(itemID: "armchair-1"),
                    .add(AddRequest(kind: .armchair, zoneID: zoneID, besideItemID: nil, pieceID: nil)),
                ], in: try context(room, ignored)))
        let proposal = try #require(made.first)
        #expect(proposal.layout.item("armchair-1") == nil)
        #expect(proposal.layout.item("armchair-2") != nil)
        #expect(proposal.layout.ignoredFindings == nil)
    }

    /// The critic's placer reads the ignores as the loop does: what it adds leaves the layout valid.
    @Test func theCriticsAddReadsTheIgnores() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let item = try #require(
            CriticAddPlacer().place(kind: .sideTable, zoneID: "reading", in: ignored, room: room, profile: nil))
        let result = EditApplier.apply([.place(item: item)], to: ignored, in: room)
        let layout = try #require(result.layout)
        #expect(layout.ignoredFindings == ignored.ignoredFindings)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(report.isValid)
        #expect(report.ignores?.map(\.outcome) == [.ignored])
    }

    /// The conversation makes no ignore and removes none: its folder names the two operations only where it refuses
    /// them.
    @Test func theConversationNamesNoIgnore() throws {
        let folder = repoRoot.appending(path: "Sources/AtelierStudio/Conversation")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count > 10)
        for file in files where file.lastPathComponent != "ConversationText.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for name in ["ignoreFinding", "restoreFinding", "IgnoredFinding("] {
                #expect(!source.contains(name), "\(file.lastPathComponent) names \(name)")
            }
        }
    }
}
