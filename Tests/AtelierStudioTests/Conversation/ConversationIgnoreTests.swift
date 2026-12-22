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
}
