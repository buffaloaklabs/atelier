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

    /// "Choose an armchair" is not a request for the armchair the owner has (decision 1890).
    @Test func aPieceTheWordsDoNotNameComesAfterAPlainItem() async throws {
        var context = try context()
        let piece = try #require(context.pieces.first { $0.kind == .armchair })
        context.words = "choose some armchairs to go by the window"
        guard case .proposals(let proposals) = await resolve([add(.armchair, piece: piece.id)], in: context) else {
            Issue.record("no proposals")
            return
        }
        #expect(proposals.count == 2)
        #expect(proposals.first?.plainAddedItemID != nil && proposals.last?.plainAddedItemID == nil)
        context.words = "add the \(piece.name)"
        let (named, item) = try await proposal([add(.armchair, piece: piece.id)], in: context)
        #expect(item.pieceID == piece.id && named.plainAddedItemID == nil)
    }

    @Test func wordsNameAPieceByMoreThanItsKind() {
        var piece = Self.hugeSofa()
        #expect(AddResolution.names("put the huge sofa here", piece))
        #expect(AddResolution.names("add made-up-huge-sofa", piece))
        #expect(!AddResolution.names("choose some sofas for the wall", piece))
        piece.maker = "Example Home"
        #expect(AddResolution.names("the Example Home one", piece))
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
        // Never on `tv-1`, the TV stand under it or `table-lamp-1`.
        #expect(supports[item.id] == "coffee-table-1")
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
                    "I found no place for Made-Up Huge Sofa among the ones I tried. Drag it onto the plan to place it by "
                        + "hand, or make room first."))
        // With a direct edit, the refusal is a note on its proposal.
        let resolution = await resolve(
            [.lock(itemID: "sofa-1"), add(.sofa, piece: "made-up-huge-sofa")], in: context)
        guard case .proposals(let proposals) = resolution else {
            Issue.record("\(resolution)")
            return
        }
        #expect(proposals.count == 1 && proposals[0].notes.contains { $0.hasPrefix("I found no place ") })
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

    /// The gap from `item` to the nearest floor item of `zoneID` (rugs excluded) in `layout`.
    private func gap(_ item: PlacedItem, toZone zoneID: String, in layout: Layout) -> Double {
        layout.items.filter { $0.zoneID == zoneID && $0.mount == .floor && $0.kind != .rug }
            .map { item.footprint.shape.distance(to: $0.footprint.shape) }.min() ?? .infinity
    }

    @Test(arguments: [FurnitureKind.armchair, .sideTable, .floorLamp, .plant])
    func aRequestedZoneDrawsTheItemToItsItems(_ kind: FurnitureKind) async throws {
        let context = try context()
        let (proposal, item) = try await proposal([add(kind, zone: "reading")], in: context)
        let reading = gap(item, toZone: "reading", in: context.layout)
        #expect(item.zoneID == "reading")
        #expect(reading < gap(item, toZone: "media", in: context.layout), "\(kind) at \(item.position)")
        #expect(reading <= RuleConstants.standard.besideDefaultGap + 1e-6, "\(kind) \(reading) m away")
        #expect(proposal.title == "Add \(item.id)" && proposal.notes.isEmpty)
        let before = Set(PiecePlacing.hardFailures(in: context.layout, room: context.room, profile: nil))
        #expect(
            Set(PiecePlacing.hardFailures(in: proposal.layout, room: context.room, profile: nil))
                .isSubset(of: before))
    }

    @Test func aDefaultedOrEmptyZoneRanksNothing() async throws {
        let context = try context()
        let size = ItemFactory.item(kind: .plant, at: .zero, in: context.layout).size
        let search = { (zoneID: String, layout: Layout) in
            PiecePlacing.findRoom(
                kind: .plant, size: size, pieceID: nil, zoneID: zoneID, near: nil, in: layout, room: context.room,
                profile: nil)
        }
        // No zone asked for: the first zone's label, and the plain search's place.
        let (_, defaulted) = try await proposal([add(.plant)], in: context)
        guard case .placed(let plain, _) = search("media", context.layout) else {
            Issue.record("the plain search found no room")
            return
        }
        #expect(defaulted == plain)
        // A zone asked for that holds no item.
        var emptied = context
        emptied.layout.zones.append(Zone(id: "games", purpose: .reading, focalPoint: nil))
        let (_, inGames) = try await proposal([add(.plant, zone: "games")], in: emptied)
        guard case .placed(let unranked, _) = search("games", emptied.layout) else {
            Issue.record("the plain search found no room")
            return
        }
        #expect(inGames == unranked)
    }

    @Test(arguments: [(FurnitureKind.armchair, "sofa-1"), (.tableLamp, "bookshelf-1")])
    func aPlaceOutOfReachIsNotCalledBeside(_ kind: FurnitureKind, _ besideID: String) async throws {
        let context = try context()
        let target = try #require(context.layout.item(besideID))
        let (proposal, item) = try await proposal([add(kind, beside: besideID)], in: context)
        let gap = item.footprint.shape.distance(to: target.footprint.shape)
        #expect(gap > RuleConstants.standard.besideDefaultGap)
        #expect(proposal.title == "Add \(item.id)")
        #expect(
            proposal.notes == ["Nothing fit beside \(besideID); this is \(ConversationText.length(gap)) away."])
    }

    @Test func aPlaceWithinReachIsCalledBeside() async throws {
        let (proposal, item) = try await proposal([add(.sideTable, beside: "sofa-1")], in: try context())
        #expect(proposal.title == "Add \(item.id) beside sofa-1")
        #expect(proposal.notes.isEmpty)
    }

    @Test func aLampOnAPieceBesideTheItemIsBesideIt() throws {
        var layout = try context().layout
        let sofa = try #require(layout.item("sofa-1"))
        var lamp = try #require(layout.item("table-lamp-1"))
        layout.items.removeAll { $0.id == lamp.id }
        let index = try #require(layout.items.firstIndex { $0.id == "side-table-1" })
        // A long table whose near end is 5 cm from the sofa, the lamp at its far end.
        layout.items[index].size.width = 1.2
        layout.items[index].position.x = 3.55
        lamp.position.x = 3.9
        #expect(lamp.footprint.shape.distance(to: sofa.footprint.shape) > ConversationConstants.besideReach)
        #expect(AddResolution.isBeside(lamp, sofa, in: layout, tolerance: RuleConstants.standard.restingTolerance))
        // The same table out of the sofa's reach.
        layout.items[index].position.x = 4.05
        #expect(!AddResolution.isBeside(lamp, sofa, in: layout, tolerance: RuleConstants.standard.restingTolerance))
    }

    @Test func aLayoutWithNoZonesTakesAnItemInNone() async throws {
        var context = try context()
        context.layout.zones = []
        for index in context.layout.items.indices { context.layout.items[index].zoneID = nil }
        context.report = RuleCatalog.standard.evaluate(prepared: context.room, layout: context.layout)
        let (proposal, item) = try await proposal([add(.plant)], in: context)
        #expect(item.zoneID == nil)
        // An add names its zone, so an item in none is recorded as the `place` it is.
        #expect(proposal.requested == .place(item: item))
        #expect((try? proposal.layout.validated(in: context.room.room)) != nil)
    }

    @Test func noRoomForAKindWithNoPieceIsARefusal() async throws {
        #expect(
            await resolve([add(.bed)], in: try context())
                == .refusal("I found no place for a new bed among the ones I tried. Make room first."))
    }

    @Test func aPieceWithNoUsableSizeIsRefusedForItsSize() async throws {
        var context = try context()
        context.pieces.append(
            Piece(
                id: "made-up-flat-chair", name: "Made-Up Flat Chair", kind: .armchair,
                size: ItemSize(width: 0, depth: 0.8, height: 0.8), status: .considering))
        #expect(
            await resolve([add(.armchair, piece: "made-up-flat-chair")], in: context)
                == .refusal("made-up-flat-chair has no usable size. Open the piece and give it one."))
    }

    /// `living-rect/good` without its rug.
    private func bare() throws -> EditResolverContext {
        var context = try context()
        context.layout.items.removeAll { $0.kind == .rug }
        context.report = RuleCatalog.standard.evaluate(prepared: context.room, layout: context.layout)
        return context
    }

    @Test func aRugLiesUnderItsZone() async throws {
        let context = try bare()
        let (proposal, rug) = try await proposal([add(.rug, zone: "media")], in: context)
        #expect(rug.zoneID == "media")
        #expect(proposal.title == "Add \(rug.id)" && proposal.notes.isEmpty)
        // Under the seats and the coffee table, not beside them.
        let table = try #require(context.layout.item("coffee-table-1"))
        #expect(rug.footprint.shape.contains(table.position))
        for id in ["sofa-1", "armchair-1"] {
            let seat = try #require(context.layout.item(id))
            #expect(rug.footprint.shape.distance(to: seat.footprint.shape) < 1e-9, "\(id)")
        }
        // A zone in the corner: as near under it as the walls allow.
        let (_, reading) = try await self.proposal([add(.rug, zone: "reading")], in: context)
        let chair = try #require(context.layout.item("reading-chair-1"))
        #expect(reading.footprint.shape.contains(chair.position), "\(reading.position)")
    }

    @Test func theCriticsRugLiesWhereTheOwnersDoes() async throws {
        let context = try bare()
        let (_, rug) = try await proposal([add(.rug, zone: "media")], in: context)
        #expect(
            CriticAddPlacer().place(kind: .rug, zoneID: "media", in: context.layout, room: context.room, profile: nil)
                == rug)
    }

    @Test func aLampWithNoSurfaceIsRefusedInWordsForThat() async throws {
        var context = try context()
        context.layout.items.removeAll { ["coffee-table-1", "side-table-1", "table-lamp-1"].contains($0.id) }
        context.report = RuleCatalog.standard.evaluate(prepared: context.room, layout: context.layout)
        #expect(
            await resolve([add(.tableLamp)], in: context)
                == .refusal(
                    "I found no free spot for a new table lamp on a table, dresser, desk, nightstand or sideboard. "
                        + "Make room on one, or add one first."))
    }

    @Test func aLampOnTheItemIsNotBesideIt() async throws {
        let (proposal, lamp) = try await proposal(
            [add(.tableLamp, beside: "side-table-1")], in: try context(variant: "no-lamps"))
        let supports = Resting.supports(
            of: proposal.layout.items, tolerance: RuleConstants.standard.restingTolerance)
        try #require(supports[lamp.id] == "side-table-1")
        #expect(proposal.title == "Add \(lamp.id) on side-table-1")
        #expect(proposal.notes.isEmpty)
    }
}
