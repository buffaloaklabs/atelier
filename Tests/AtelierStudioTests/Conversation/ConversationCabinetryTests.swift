import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A request in a room with built-in cabinets (decision 1368), in `dining-cabinets/good`: base cabinets and a tall one
/// along `wall-1` (x = 0) to x = 0.61, wall cabinets over the first three, and `island-1` over x 1.68 to 2.58 and
/// z 0.75 to 2.25.
struct ConversationCabinetryTests {
    private struct Mismatch: Error {}

    private func context(_ change: (inout Room, inout Layout) -> Void = { _, _ in }) throws -> EditResolverContext {
        var room = try fixtureCatalog.room("dining-cabinets")
        var layout = try fixtureCatalog.layout(room: "dining-cabinets", variant: "good")
        change(&room, &layout)
        let prepared = try PreparedRoom(room.validated())
        layout = try layout.validated(in: prepared.room)
        return EditResolverContext(
            room: prepared, layout: layout, report: RuleCatalog.standard.evaluate(prepared: prepared, layout: layout),
            roomSlug: "dining-cabinets", variant: "good", profile: nil, profiles: [], pieces: [], alternativeSeed: 1,
            now: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func onlyProposal(_ edits: [RequestedEdit], in context: EditResolverContext) async throws -> EditProposal {
        let resolution = await EditResolver.resolve(edits, in: context)
        guard case .proposals(let proposals) = resolution, proposals.count == 1 else {
            Issue.record("Expected one proposal, got \(resolution)")
            throw Mismatch()
        }
        return proposals[0]
    }

    private func refusal(_ edits: [RequestedEdit], in context: EditResolverContext) async throws -> String {
        let resolution = await EditResolver.resolve(edits, in: context)
        guard case .refusal(let words) = resolution else {
            Issue.record("Expected a refusal, got \(resolution)")
            throw Mismatch()
        }
        return words
    }

    /// The floor-standing cabinets `id` stands on.
    private func stoodOn(by id: String, in layout: Layout, _ context: EditResolverContext) throws -> [String] {
        let shape = try #require(layout.item(id)).footprint.shape
        return context.room.room.fixedFeatures.filter { $0.blocksFloor && $0.footprint.shape.overlaps(shape) }.map(\.id)
    }

    // MARK: A cabinet is not an item

    @Test func anEditOfACabinetSaysItIsBuiltIn() async throws {
        let context = try context()
        let edits: [RequestedEdit] = [
            .move(itemID: "island-1", direction: .left, distance: 0.3), .rotate(itemID: "the island", target: .half),
            .resize(itemID: "island-1", request: .smaller), .remove(itemID: "island-1"), .lock(itemID: "island-1"),
            .unlock(itemID: "island-1"),
            .swap(
                itemID: "island-1",
                constraint: SwapConstraint(
                    sizeWords: [.smaller], priceCeiling: nil, profileID: nil, otherWords: [], words: "made-up")),
            .tryAlternative(scope: .item(id: "island-1")),
        ]
        for edit in edits {
            #expect(
                try await refusal([edit], in: context)
                    == "island-1 is built in, so it stays as it is. I can change only the furniture.")
        }
    }

    /// Each cabinet is named once, whether the request names them one by one or together.
    @Test func severalCabinetsAreRefusedTogether() async throws {
        let context = try context()
        let words =
            "baseCabinet-1, baseCabinet-2, baseCabinet-3 and baseCabinet-4 are built in, so they stay as they are. "
            + "I can change only the furniture."
        #expect(try await refusal([.remove(itemID: "the base cabinets")], in: context) == words)
        let each = (1...4).map { RequestedEdit.remove(itemID: "baseCabinet-\($0)") }
        #expect(try await refusal(each + [.remove(itemID: "base cabinets")], in: context) == words)
        #expect(
            try await refusal([.remove(itemID: "cabinets")], in: context)
                == "baseCabinet-1, baseCabinet-2, baseCabinet-3 and 5 more cabinets are built in, so they stay as they "
                + "are. I can change only the furniture.")
    }

    /// The rest of the request is still proposed, with the refusal as its note, and a search on a cabinet is not the
    /// request's one search.
    @Test func theRestOfTheRequestIsKept() async throws {
        let context = try context()
        let note = "island-1 is built in, so it stays as it is. I can change only the furniture."
        let direct = try await onlyProposal([.remove(itemID: "island-1"), .remove(itemID: "plant-1")], in: context)
        #expect(direct.layout.item("plant-1") == nil && direct.notes == [note])
        #expect(direct.layout.items.count == context.layout.items.count - 1)
        let search = try await onlyProposal(
            [
                .tryAlternative(scope: .item(id: "island-1")),
                .add(AddRequest(kind: .floorLamp, zoneID: nil, besideItemID: nil, pieceID: nil)),
            ], in: context)
        #expect(search.title.hasPrefix("Add floor-lamp") && search.notes == [note])
    }

    @Test func anItemWithACabinetsNameIsStillAnItem() async throws {
        let context = try context { _, layout in
            let index = layout.items.firstIndex { $0.id == "plant-1" }!
            layout.items[index].id = "island"
        }
        let proposal = try await onlyProposal([.remove(itemID: "island")], in: context)
        #expect(proposal.title == "Remove island")
    }

    @Test func aConversationsTurnIsTheRefusal() async throws {
        let context = try context()
        let script = ConversationScript(entries: [
            .init(words: "Take out the base cabinets", parsed: .edits([.remove(itemID: "base cabinets")], dropped: []))
        ])
        let turn = await ConversationJob.run(
            words: "Take out the base cabinets", parser: ScriptedEditParser(script: script), chosen: nil,
            request: EditParseRequest(
                room: context.room, layout: context.layout, selectedItemID: nil, profiles: [], housePieces: [],
                turns: [], words: ""),
            context: context, shouldStop: { false })
        guard case .refusal(let words) = turn.answer else {
            Issue.record("\(turn.answer)")
            return
        }
        #expect(words.contains("are built in") && words.hasPrefix("baseCabinet-1") && !turn.offersModelChoice)
    }

    // MARK: Nothing is placed on one

    /// `plant-1`, 0.5 m square, in the open between the runs and the island.
    private func withPlant(at position: Vec2) throws -> EditResolverContext {
        try context { _, layout in
            let index = layout.items.firstIndex { $0.id == "plant-1" }!
            layout.items[index].position = position
        }
    }

    @Test func aMoveStopsAtACabinetOnTheFloor() async throws {
        let context = try withPlant(at: Vec2(x: 1.2, z: 1.5))
        let island = try await onlyProposal([.move(itemID: "plant-1", direction: .right, distance: 0.9)], in: context)
        #expect(abs(try #require(island.layout.item("plant-1")).position.x - 1.43) < 1e-9)
        #expect(try stoodOn(by: "plant-1", in: island.layout, context).isEmpty)
        #expect(island.notes == ["Stopped at island-1, 2′ 2½″ short of what was asked."], "\(island.notes)")
        #expect(island.report.findings.allSatisfy { $0.ruleID != "fixedFeatureClear" || $0.status == .pass })

        let run = try await onlyProposal(
            [.move(itemID: "plant-1", direction: .towardWall(wallID: "wall-1"), distance: 3)], in: context)
        #expect(abs(try #require(run.layout.item("plant-1")).position.x - 0.86) < 1e-9)
        #expect(try stoodOn(by: "plant-1", in: run.layout, context).isEmpty)
        #expect(run.notes.count == 1 && run.notes[0].hasPrefix("Stopped at baseCabinet-"), "\(run.notes)")

        let against = try withPlant(at: Vec2(x: 1.43, z: 1.5))
        #expect(
            try await refusal([.move(itemID: "plant-1", direction: .right, distance: 0.3)], in: against)
                == "plant-1 already stands against island-1.")
    }

    /// Beyond a cabinet the floor is free, and beside one an item slides along it.
    @Test func aMovePastACabinetIsNotStopped() async throws {
        let past = try withPlant(at: Vec2(x: 2.1, z: 0.4))
        let beyond = try await onlyProposal([.move(itemID: "plant-1", direction: .forward, distance: 2.3)], in: past)
        #expect(abs(try #require(beyond.layout.item("plant-1")).position.z - 2.7) < 1e-9 && beyond.notes.isEmpty)
        let beside = try withPlant(at: Vec2(x: 1.43, z: 0.4))
        let along = try await onlyProposal([.move(itemID: "plant-1", direction: .forward, distance: 1)], in: beside)
        #expect(abs(try #require(along.layout.item("plant-1")).position.z - 1.4) < 1e-9 && along.notes.isEmpty)
    }

    /// One already standing on a cabinet may leave it, and a move that leaves it there is refused.
    @Test func aMoveOffACabinetIsNotStopped() async throws {
        let context = try withPlant(at: Vec2(x: 1.8, z: 1.5))
        let off = try await onlyProposal([.move(itemID: "plant-1", direction: .left, distance: 0.5)], in: context)
        #expect(try stoodOn(by: "plant-1", in: off.layout, context).isEmpty && off.notes.isEmpty)
        #expect(
            try await refusal([.move(itemID: "plant-1", direction: .left, distance: 0.1)], in: context)
                == "That would put plant-1 on island-1, which is built in.")
    }

    /// Under a wall cabinet with no base cabinet below, the floor is free up to the wall; a light over an island hangs.
    @Test func aHungCabinetStopsNothing() async throws {
        let open = try context { room, layout in
            room.fixedFeatures.removeAll { $0.kind == .baseCabinet || $0.kind == .tallCabinet }
            let index = layout.items.firstIndex { $0.id == "plant-1" }!
            layout.items[index].position = Vec2(x: 1.2, z: 0.9)
        }
        let under = try await onlyProposal(
            [.move(itemID: "plant-1", direction: .towardWall(wallID: "wall-1"), distance: 3)], in: open)
        #expect(abs(try #require(under.layout.item("plant-1")).position.x - 0.25) < 1e-9)
        #expect(under.notes.count == 1 && under.notes[0].hasPrefix("Stopped at wall-1"), "\(under.notes)")
        let light = try await onlyProposal(
            [.move(itemID: "ceiling-light-1", direction: .left, distance: 1.7)], in: try context())
        #expect(abs(try #require(light.layout.item("ceiling-light-1")).position.x - 2.19) < 1e-9)
    }

    /// Where an item is added with no cabinets, a cabinet hung over the spot changes nothing and one standing there does.
    @Test func anAddGoesUnderAHungCabinetAndNeverOnAStandingOne() async throws {
        let add = RequestedEdit.add(AddRequest(kind: .floorLamp, zoneID: nil, besideItemID: nil, pieceID: nil))
        func added(_ features: [FixedFeature]) async throws -> (item: PlacedItem, context: EditResolverContext) {
            let context = try context { room, _ in room.fixedFeatures += features }
            let proposal = try await onlyProposal([add], in: context)
            let item = try #require(proposal.layout.items.first { context.layout.item($0.id) == nil })
            #expect(try stoodOn(by: item.id, in: proposal.layout, context).isEmpty)
            return (item, context)
        }
        let spot = try await added([]).item
        func cabinet(_ kind: FixedFeature.Kind) -> FixedFeature {
            FixedFeature(
                id: "made-up-cabinet", kind: kind, footprint: spot.footprint, height: 0.7,
                blocksFloor: kind.defaultBlocksFloor, elevation: kind == .wallCabinet ? 1.4 : nil)
        }
        #expect(try await added([cabinet(.wallCabinet)]).item.position == spot.position)
        #expect(try await added([cabinet(.baseCabinet)]).item.position != spot.position)
    }
}
