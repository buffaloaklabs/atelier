import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// An `add` resolved through Add to Room's placer (decision 1209), in `living-rect/good` (4.27 m by 4.88 m, zones
/// `media` and `reading`; `reading-chair-1` in `reading` at the TV wall's west end, `bookshelf-1` in no zone on the
/// west wall).
struct AddResolutionTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private static func hugeSofa() -> Piece {
        Piece(
            id: "made-up-huge-sofa", name: "Made-Up Huge Sofa", kind: .sofa,
            size: ItemSize(width: 5.5, depth: 1.0, height: 0.8), status: .considering)
    }

    private func context(variant: String = "good", sofaPiece: String? = nil) throws -> EditResolverContext {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let pieces = try fixtureCatalog.pieces().pieces + [Self.hugeSofa()]
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: variant)
        if let sofaPiece, let piece = pieces.first(where: { $0.id == sofaPiece }) {
            layout = try #require(
                EditApplier.apply([.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece))], to: layout, in: room)
                    .layout)
        }
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: variant, profile: nil, profiles: [], pieces: pieces, now: Self.now)
    }

    private func add(
        _ kind: FurnitureKind, zone: String? = nil, beside: String? = nil, piece: String? = nil
    ) -> RequestedEdit {
        .add(AddRequest(kind: kind, zoneID: zone, besideItemID: beside, pieceID: piece))
    }

    private func resolve(_ edits: [RequestedEdit], in context: EditResolverContext) async -> EditResolution {
        await EditResolver.resolve(edits, in: context)
    }

    /// The one proposal `edits` resolve to, and the item it places.
    private func proposal(_ edits: [RequestedEdit], in context: EditResolverContext) async throws
        -> (EditProposal, PlacedItem)
    {
        let resolution = await resolve(edits, in: context)
        guard case .proposals(let proposals) = resolution, proposals.count == 1, let proposal = proposals.first,
            case .apply(let operations) = proposal.action,
            case .place(let item) = operations.last
        else {
            Issue.record("Expected one placing proposal, got \(resolution)")
            throw CancellationError()
        }
        return (proposal, item)
    }

    @Test func aTableLampLandsOnASurface() async throws {
        let context = try context()
        let (proposal, item) = try await proposal([add(.tableLamp)], in: context)
        #expect(item.id == "table-lamp-2" && item.kind == .tableLamp && item.pieceID == nil)
        let typical = FurnitureKind.tableLamp.typicalSize
        #expect(
            item.size
                == ItemSize(
                    width: (typical.width.lowerBound + typical.width.upperBound) / 2,
                    depth: (typical.depth.lowerBound + typical.depth.upperBound) / 2,
                    height: (typical.height.lowerBound + typical.height.upperBound) / 2))
        let landed = try #require(proposal.layout.item(item.id))
        #expect(landed.mount == .surface && landed.elevation > 0)
        let supports = Resting.supports(of: proposal.layout.items, tolerance: context.room.constants.restingTolerance)
        #expect(supports[item.id] != nil)
        #expect(proposal.title == "Add table-lamp-2")
        #expect(proposal.stepName == "Add table-lamp-2")
        // No zone or item named: the layout's first zone.
        #expect(item.zoneID == "media")
    }

    @Test func besidePrefersAPlaceNearTheItem() async throws {
        let context = try context()
        let sofa = try #require(context.layout.item("sofa-1"))
        let gap = { (item: PlacedItem) in item.footprint.shape.distance(to: sofa.footprint.shape) }
        let (_, plain) = try await proposal([add(.sideTable)], in: context)
        let (proposal, beside) = try await proposal([add(.sideTable, beside: "sofa-1")], in: context)
        #expect(gap(beside) < gap(plain))
        #expect(gap(beside) <= 0.3 + 1e-6, "gap \(gap(beside)) at \(beside.position)")
        #expect(proposal.title == "Add \(beside.id) beside sofa-1")
        #expect(beside.zoneID == "media")
        // An item in a zone gives its zone, and the request's zone wins; an item in no zone leaves the first zone.
        let (_, inReading) = try await self.proposal([add(.floorLamp, beside: "reading-chair-1")], in: context)
        #expect(inReading.zoneID == "reading")
        let (_, named) = try await self.proposal(
            [add(.floorLamp, zone: "media", beside: "reading-chair-1")], in: context)
        #expect(named.zoneID == "media")
        let (_, byShelf) = try await self.proposal([add(.plant, beside: "bookshelf-1")], in: context)
        #expect(byShelf.zoneID == "media")
    }

    @Test func anUnknownBesideItemOrZoneIsRefused() async throws {
        let context = try context()
        #expect(
            await resolve([add(.armchair, beside: "ottoman-9")], in: context)
                == .refusal("ottoman-9 is not in this layout."))
        #expect(
            await resolve([add(.armchair, zone: "dining")], in: context)
                == .refusal("dining is not a zone in this layout."))
    }

    @Test func aNamedPieceTakesItsSize() async throws {
        let context = try context()
        let chair = try #require(context.pieces.first { $0.id == "reading-lounge-chair" })
        let (proposal, item) = try await proposal([add(.armchair, piece: chair.id)], in: context)
        #expect(item.size == chair.size && item.pieceID == chair.id && item.id == "armchair-2")
        #expect(proposal.title == "Add Reading Lounge Chair as armchair-2")
        // The piece's kind is the item's.
        let (_, asKind) = try await self.proposal([add(.sofa, piece: chair.id)], in: context)
        #expect(asKind.kind == .armchair)
    }

    @Test func aPieceAlreadyOnAnItemOrNotInTheHouseIsRefused() async throws {
        let onSofa = try context(sofaPiece: "harbor-sofa")
        let name = try #require(onSofa.pieces.first { $0.id == "harbor-sofa" }).name
        #expect(
            await resolve([add(.sofa, piece: "harbor-sofa")], in: onSofa)
                == .refusal("\(name) is already on sofa-1."))
        #expect(
            await resolve([add(.sofa, piece: "made-up-nothing")], in: try context())
                == .refusal("made-up-nothing is not one of the house's pieces."))
    }

    @Test func noRoomIsARefusal() async throws {
        let context = try context()
        #expect(
            await resolve([add(.sofa, piece: "made-up-huge-sofa")], in: context)
                == .refusal(
                    "Nowhere in this layout takes Made-Up Huge Sofa without failing a rule. Drag it onto the plan to "
                        + "place it by hand, or make room first."))
        // With a direct edit, the refusal is a note on its proposal.
        let resolution = await resolve(
            [.lock(itemID: "sofa-1"), add(.sofa, piece: "made-up-huge-sofa")], in: context)
        guard case .proposals(let proposals) = resolution else {
            Issue.record("\(resolution)")
            return
        }
        #expect(proposals.count == 1 && proposals[0].notes.contains { $0.hasPrefix("Nowhere in this layout takes") })
        // Stopped: nothing.
        let stopped = await EditResolver.resolve([add(.armchair)], in: context, shouldStop: { true })
        #expect(stopped == .proposals([]))
        let direct = AddResolution.proposals(
            AddRequest(kind: .armchair, zoneID: nil, besideItemID: nil, pieceID: nil), base: context.layout,
            in: context, shouldStop: { true })
        #expect(direct == .proposals([]))
    }

    @Test func theRequestedOperationIsAnAddWithFixedRanges() async throws {
        let context = try context()
        let (proposal, item) = try await proposal([add(.armchair, beside: "reading-chair-1")], in: context)
        let fixed = { (value: Double) in LengthRange(min: value, max: value) }
        #expect(
            proposal.requested
                == .add(
                    item: ItemIntent(
                        id: item.id, kind: .armchair, zoneID: "reading", widthRange: fixed(item.size.width),
                        depthRange: fixed(item.size.depth), heightRange: fixed(item.size.height), required: true,
                        isAnchor: false, mount: item.mount)))
        #expect(proposal.action == .apply([.place(item: item)]))
        // The same request lands in the same place.
        let (again, _) = try await self.proposal([add(.armchair, beside: "reading-chair-1")], in: context)
        #expect(again.layout == proposal.layout && again.title == proposal.title && again.action == proposal.action)
    }

    @Test func addFailsNoNewHardRule() async throws {
        let context = try context(variant: "chair-in-door-swing")
        let before = Set(PiecePlacing.hardFailures(in: context.layout, room: context.room, profile: nil))
        #expect(!before.isEmpty)
        for kind in [FurnitureKind.armchair, .tableLamp, .plant] {
            let (proposal, _) = try await proposal([add(kind)], in: context)
            let after = Set(PiecePlacing.hardFailures(in: proposal.layout, room: context.room, profile: nil))
            #expect(after.isSubset(of: before), "\(kind)")
            #expect((try? proposal.layout.validated(in: context.room.room)) != nil)
        }
    }

    @Test func directEditsComeFirst() async throws {
        let context = try context()
        let (proposal, item) = try await proposal([.lock(itemID: "sofa-1"), add(.plant)], in: context)
        #expect(proposal.action == .apply([.lock(itemID: "sofa-1"), .place(item: item)]))
        #expect(proposal.layout.item("sofa-1")?.locked == true)
    }
}
