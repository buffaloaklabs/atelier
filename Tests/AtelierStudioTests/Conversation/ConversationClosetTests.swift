import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A request where items stand in closets (decisions 1219 and 1314 to 1317), in `bedroom-closets/dresser-in-walk-in`:
/// `dresser-2` faces −x against the east wall of `closet-2`, "Walk-in", 1.60 m by 1.80 m behind `wall-4` (z = 0).
struct ConversationClosetTests {
    private func context(_ change: (inout Layout) -> Void = { _ in }, pieces: [Piece] = []) throws
        -> EditResolverContext
    {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        var layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        change(&layout)
        layout = try layout.validated(in: room.room)
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "bedroom-closets", variant: "dresser-in-walk-in", profile: nil, profiles: [], pieces: pieces,
            alternativeSeed: 1,
            solverOptions: SolverOptions(
                count: 3, beamWidth: 3, posesPerItem: 8, hillClimbSteps: 5, evaluationBudget: 60, workers: 2,
                retryBudgetFactor: 1),
            now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private struct Mismatch: Error {}

    private func onlyProposal(_ edits: [RequestedEdit], in context: EditResolverContext) async throws -> EditProposal {
        let resolution = await EditResolver.resolve(edits, in: context)
        guard case .proposals(let proposals) = resolution, proposals.count == 1 else {
            Issue.record("Expected one proposal, got \(resolution)")
            throw Mismatch()
        }
        return proposals[0]
    }

    private func closet(of id: String, in layout: Layout, _ context: EditResolverContext) throws -> String? {
        ClosetRegions.closetID(of: try #require(layout.item(id)), in: context.room.room)
    }

    // MARK: Direct edits

    /// The closet's own walls stop its item, and keeping the proposal gives the layout shown.
    @Test func aClosetsItemMovesInItsCloset() async throws {
        let context = try context()
        let short = try await onlyProposal(
            [.move(itemID: "dresser-2", direction: .right, distance: 0.3)], in: context)
        #expect(abs(try #require(short.layout.item("dresser-2")).position.z - (-1.05)) < 1e-9)
        #expect(short.notes.isEmpty)

        let long = try await onlyProposal([.move(itemID: "dresser-2", direction: .right, distance: 2)], in: context)
        let moved = try #require(long.layout.item("dresser-2"))
        // Its side meets the closet's near wall, at z = −0.114.
        #expect(abs(moved.position.z - (-0.564)) < 1e-9)
        #expect(try closet(of: "dresser-2", in: long.layout, context) == "closet-2")
        #expect(long.notes.contains { $0.hasPrefix("Stopped at a wall of Walk-in, ") }, "\(long.notes)")

        guard case .apply(let operations) = long.action else { throw Mismatch() }
        var session = EditSession(layout: context.layout, variant: "main", room: context.room, profiles: [])
        let kept = try session.apply(
            operations, named: long.stepName, request: EditRequestRecord(words: "Move it", requested: long.requested))
        guard case .applied = kept else {
            Issue.record("\(kept)")
            return
        }
        #expect(session.layout.items == long.layout.items)
    }

    /// A wall of the room lies past the closet's own, which stops the move first.
    @Test func noMoveCrossesAClosetsWall() async throws {
        let context = try context()
        let out = try await onlyProposal(
            [.move(itemID: "dresser-2", direction: .towardWall(wallID: "wall-2"), distance: 3)], in: context)
        #expect(try closet(of: "dresser-2", in: out.layout, context) == "closet-2")

        let toward = try await onlyProposal(
            [.move(itemID: "nightstand-1", direction: .towardItem(itemID: "dresser-2"), distance: 3)], in: context)
        #expect(try closet(of: "nightstand-1", in: toward.layout, context) == nil)
        #expect(context.room.room.outlinePolygon.contains(try #require(toward.layout.item("nightstand-1")).position))
        #expect(toward.notes.contains { $0.hasPrefix("Stopped at wall-") }, "\(toward.notes)")
    }

    /// A drag may leave an item partly through the wall, where the sweep no longer meets it; the move is refused there
    /// rather than taking the item, or what rests on it, across.
    @Test(arguments: [
        ("dresser-1", 0.1, MoveDirection.back), ("dresser-1", -0.05, .back), ("dresser-2", -0.15, .forward),
    ])
    func noMoveCrossesFromADoorway(itemID: String, z: Double, direction: MoveDirection) async throws {
        let context = try context { layout in
            let index = layout.items.firstIndex { $0.id == itemID }!
            layout.items[index].position = Vec2(x: 0.58, z: z)
            layout.items[index].yawDegrees = 0
        }
        let resolution = await EditResolver.resolve(
            [.move(itemID: itemID, direction: direction, distance: 0.3048)], in: context)
        #expect(resolution == .refusal("That would take \(itemID) across the wall between the room and a closet."))
    }

    @Test func aClosetsItemIsHeldToItsClosetsSize() async throws {
        let context = try context()
        let wide = RequestedEdit.resize(itemID: "dresser-2", request: .size(width: 2, depth: nil, height: nil))
        guard case .refusal(let words) = await EditResolver.resolve([wide], in: context) else { throw Mismatch() }
        #expect(words.hasPrefix("Walk-in is "), "\(words)")
        #expect(words.hasSuffix("wide does not fit."), "\(words)")

        let turned = try await onlyProposal([.rotate(itemID: "dresser-2", target: .half)], in: context)
        #expect(turned.layout.item("dresser-2")?.yawDegrees == 90)
        let removed = try await onlyProposal([.remove(itemID: "dresser-2")], in: context)
        #expect(removed.layout.item("dresser-2") == nil)
    }

    /// `closet-1` lies beyond the hall's east wall, 3 m along it and 2 m deep, so its size along by across is not its
    /// x by z (decision 1434).
    @Test func aResizeRefusedInAClosetGivesItsSizeAlongByAcross() async throws {
        let room = try PreparedRoom(ClosetSamples.hallWithCloset())
        let dresser = PlacedItem(
            id: "dresser-1", kind: .dresser, name: "Dresser", size: ItemSize(width: 0.9, depth: 0.45, height: 0.8),
            position: Vec2(x: 7.8, z: 1.5), yawDegrees: 270, placedBy: .user)
        let layout = try Layout(
            id: "hall-main", roomID: "hall", name: "Hall", items: [dresser], zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        ).validated(in: room.room)
        let context = EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "hall", variant: "main", profile: nil, profiles: [], pieces: [], alternativeSeed: 1,
            solverOptions: SolverOptions(), now: Date(timeIntervalSince1970: 1_800_000_000))
        for (request, words) in [
            (ResizeRequest.size(width: 4, depth: nil, height: nil), "wide"),
            (.size(width: nil, depth: 4, height: nil), "deep"),
        ] {
            #expect(
                await EditResolver.resolve([.resize(itemID: "dresser-1", request: request)], in: context)
                    == .refusal("closet-1 is 9′ 10″ × 6′ 6½″; a dresser 13′ 1½″ \(words) does not fit."))
        }
    }

    /// A swap's piece goes on the item where it stands.
    @Test func aClosetsItemIsSwappedInPlace() async throws {
        let piece = Piece(
            id: "made-up-dresser", name: "Made-up Dresser", kind: .dresser,
            size: ItemSize(width: 0.7, depth: 0.4, height: 0.8), status: .owned)
        let context = try context(pieces: [piece])
        let swap = SwapConstraint(
            sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: [], words: "another one")
        let proposal = try await onlyProposal([.swap(itemID: "dresser-2", constraint: swap)], in: context)
        #expect(proposal.layout.item("dresser-2")?.pieceID == "made-up-dresser")
        #expect(try closet(of: "dresser-2", in: proposal.layout, context) == "closet-2")
    }

    // MARK: Adds

    @Test func anAddStandsInTheRoom() async throws {
        let context = try context()
        let beside = RequestedEdit.add(
            AddRequest(kind: .floorLamp, zoneID: nil, besideItemID: "dresser-2", pieceID: nil))
        #expect(
            await EditResolver.resolve([beside], in: context)
                == .refusal("dresser-2 stands in Walk-in, and I add items only to the room itself."))

        let plain = RequestedEdit.add(AddRequest(kind: .floorLamp, zoneID: nil, besideItemID: nil, pieceID: nil))
        let added = try await onlyProposal([plain], in: context)
        let new = try #require(added.layout.items.first { context.layout.item($0.id) == nil })
        #expect(ClosetRegions.closetID(of: new, in: context.room.room) == nil)
        #expect(context.room.room.outlinePolygon.contains(new.position))
    }

    // MARK: Another arrangement

    @Test func anotherArrangementLeavesTheClosets() async throws {
        let context = try context()
        let original = try #require(context.layout.item("dresser-2"))
        #expect(
            await EditResolver.resolve([.tryAlternative(scope: .item(id: "dresser-2"))], in: context)
                == .refusal("dresser-2 stands in Walk-in, and I arrange only what stands in the room itself."))

        let inputs = Mutex<[SolverInput]>([])
        for scope in [AlternativeScope.room, .zone(id: "storage")] {
            let resolution = await EditResolver.resolve(
                [.tryAlternative(scope: scope)], in: context, shouldStop: { false },
                solve: { input in
                    inputs.withLock { $0.append(input) }
                    return await LayoutSolver.solve(input)
                })
            guard case .proposals(let proposals) = resolution else { continue }
            for proposal in proposals { #expect(proposal.layout.item("dresser-2") == original) }
        }
        let asked = inputs.withLock { $0 }
        #expect(asked.count == 2)
        for input in asked {
            #expect(!input.intent.items.contains { $0.id == "dresser-2" })
            #expect(input.keptItems.contains { $0.id == "dresser-2" && $0.position == original.position })
        }
    }

    /// Everything that could move stands in a closet, so nothing is said to be locked.
    @Test func aRoomWithOnlyClosetItemsHasNothingToArrange() async throws {
        let context = try context { layout in
            layout.items.removeAll { $0.id != "dresser-2" }
            layout.zones = []
        }
        #expect(
            await EditResolver.resolve([.tryAlternative(scope: .room)], in: context)
                == .refusal("The room holds no items outside its closets."))
    }

    // MARK: Ignored findings

    /// A closet's ignore survives a request about its item, and the proposal reads it (decisions 1404 and 1410).
    @Test func aClosetsIgnoreSurvivesARequest() async throws {
        // The dresser's back stands 5 cm into the closet's far wall.
        func pushedBack(_ layout: inout Layout) {
            guard let index = layout.items.firstIndex(where: { $0.id == "dresser-2" }) else { return }
            layout.items[index].position.x += 0.05
        }
        let plain = try context { pushedBack(&$0) }
        let index = try #require(
            plain.report.findings.firstIndex { $0.closetID == "closet-2" && $0.canBeIgnored })
        let identity = try #require(plain.report.findingIdentities[index])
        let ignore = try #require(
            IgnoredFinding(
                plain.report.findings[index], identity: identity,
                problems: FindingProblems.problems(
                    of: plain.report.findings[index], identity: identity, in: plain.room, layout: plain.layout),
                note: nil, at: IgnoredFixture.date))
        let context = try context {
            pushedBack(&$0)
            $0.ignoredFindings = [ignore]
        }
        #expect(context.report.finding(identity)?.status == .ignored)
        let moved = try await onlyProposal(
            [.move(itemID: "dresser-2", direction: .right, distance: 0.02)], in: context)
        #expect(moved.layout.ignoredFindings == [ignore])
        #expect(moved.report == RuleCatalog.standard.evaluate(prepared: context.room, layout: moved.layout))
        #expect(moved.report.ignores?.count == 1)
    }
}
