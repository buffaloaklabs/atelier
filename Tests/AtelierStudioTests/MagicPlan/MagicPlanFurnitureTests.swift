import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// MagicPlan furniture to owned pieces (decisions 570 to 576): the reader, the kind table, the plan and the catalog's
/// add, over hand-written and made-up plans.
final class MagicPlanFurnitureTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func catalog() -> PieceCatalog {
        PieceCatalog(url: directory.appending(path: "pieces"))
    }

    private func traps() throws -> Data {
        let rooms = try ["living-rect", "bedroom-rect"].map { try fixtureCatalog.room($0).validated() }
        return Data(SyntheticMagicPlanExport.withTraps(rooms).planXML().utf8)
    }

    /// A plan of one floor holding `floorContent` and one room labeled "Made-up Den" holding `roomContent`.
    private func plan(floor floorContent: String = "", room roomContent: String) -> Data {
        Data(
            """
            <plan mpVersion="1">
              <floor uid="floor-uid" floorType="0">
                <symbolInstance id="F-1-1" uid="uid-1" symbol="armchair"><values/></symbolInstance>
                <symbolInstance id="F-1-2" symbol="sofa"/>
                \(floorContent)
                <floorRoom uid="r" x="0" y="0" type="Living Room">
                  <label>Made-up Den</label>
                  <point interior_x="0" interior_y="0"/><point interior_x="3" interior_y="0"/>
                  <point interior_x="3" interior_y="3"/><point interior_x="0" interior_y="3"/>
                  \(roomContent)
                  <aggregationLastValidRoom>
                    <furniture symbolId="bed" uid="old" width="1" depth="2" height="0.5"/>
                  </aggregationLastValidRoom>
                </floorRoom>
              </floor>
            </plan>
            """.utf8)
    }

    // MARK: Reading

    @Test func furnitureIsReadAtBothLevelsAndNeverFromTheRepeatedRoom() throws {
        let data = plan(
            floor: #"<furniture symbolId="bench" uid="bench-uid" width="1.2" depth="0.4"/>"#,
            room: #"<furniture symbolInstance="F-1-1" width="0.85" depth="0.8" height="0.95"/>"#)
        let file = try MagicPlanPlanFile(data: data)
        #expect(file.floors[0].furniture.count == 1)
        #expect(file.floors[0].rooms[0].furniture.count == 1)
        let furniture = MagicPlanFurniture.read(file)
        #expect(furniture.problems == [])
        #expect(furniture.items.map(\.type) == ["bench", "armchair"])
        #expect(furniture.items.map(\.room) == [nil, "Made-up Den"])
        #expect(furniture.items.map(\.floor) == ["Floor 1", "Floor 1"])
        #expect(furniture.items[1].height == 0.95)
        #expect(furniture.items[0].height == nil)
    }

    @Test func theTypeAndTheIDFollowTheirChains() throws {
        let furniture = try MagicPlanFurniture.read(
            planXML: plan(
                room: """
                    <furniture symbolInstance="F-1-1" width="0.8" depth="0.8"/>
                    <furniture symbolId="Desk" symbolInstance="F-1-1" uid="own" width="1.4" depth="0.7"/>
                    <furniture symbolId="desk" uid="own-2" width="1.4" depth="0.7"/>
                    <furniture symbolInstance="F-1-2" width="2" depth="0.9"/>
                    """))
        let items = furniture.items
        #expect(items.map(\.type) == ["armchair", "desk", "sofa"])
        #expect(items.map(\.idSource) == [.instanceUID, .elementUID, .floorAndInstance])
        #expect(items.map(\.typeSource) == [.instance, .element, .instance])
        #expect(items.map(\.furnitureID) == ["uid-1", "own-2", "floor-uid/F-1-2"])
        // The second names the first's instance, so it has the first's ID, though it is typed on the element and has a
        // uid of its own: the instance's uid comes first.
        #expect(furniture.problems.count == 1)
        #expect(furniture.problems[0].contains("the ID of furniture read before it"))
    }

    @Test func furnitureThatCannotBeReadIsLeftOutAndSaysWhy() throws {
        let furniture = try MagicPlanFurniture.read(
            planXML: plan(
                room: """
                    <furniture symbolId="sofa" uid="a" depth="0.9"/>
                    <furniture symbolId="sofa" uid="b" width="inf" depth="0.9"/>
                    <furniture symbolId="sofa" uid="c" width="2" depth="0"/>
                    <furniture symbolId="sofa" uid="d" width="7" depth="0.9"/>
                    <furniture uid="e" width="2" depth="0.9"/>
                    <furniture symbolId="sofa" width="2" depth="0.9"/>
                    <furniture symbolId="sofa" uid="f" width="2" depth="0.9" height="nan"/>
                    <furniture symbolId="sofa" uid="g" width="2" depth="0.9" height="9"/>
                    """))
        #expect(furniture.items.map(\.furnitureID) == ["f", "g"])
        #expect(furniture.items.map(\.height) == [nil, nil])
        let reasons = furniture.problems
        #expect(reasons.count == 6)
        #expect(reasons[0].contains("no width"))
        #expect(reasons[1].contains("is not a finite number"))
        #expect(reasons[2].contains("depth 0.0 m is not a length"))
        #expect(reasons[3].contains("width 7.0 m is not a length above 0 and up to 6 m"))
        #expect(reasons[4].contains("no type"))
        #expect(reasons[5].contains("no ID MagicPlan keeps"))
        #expect(reasons.allSatisfy { $0.hasPrefix("Floor 1, Made-up Den: furniture ") && $0.hasSuffix("; left out.") })
        #expect(
            furniture.reasons == [
                .unreadableSize, .unreadableSize, .sizeOutOfRange, .sizeOutOfRange, .noType, .noStableID,
            ])
    }

    @Test func furnitureLeftOutForItsSizeDoesNotClaimItsID() throws {
        let furniture = try MagicPlanFurniture.read(
            planXML: plan(
                room: """
                    <furniture symbolInstance="F-1-1" width="0" depth="0.8"/>
                    <furniture symbolInstance="F-1-1" width="0.85" depth="0.8"/>
                    """))
        #expect(furniture.items.map(\.furnitureID) == ["uid-1"])
        #expect(furniture.problems.count == 1)
        #expect(furniture.problems[0].contains("width 0.0 m is not a length"))
    }

    @Test func theRoomsAreNamedAsTheRoomImporterNamesThem() throws {
        let data = try traps()
        let file = try MagicPlanPlanFile(data: data)
        let rooms = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms
        let names = file.floors.flatMap { MagicPlanImporter.roomNames($0) }
        #expect(names == rooms.map(\.extracted.room.name))
        #expect(file.floors.map(MagicPlanImporter.floorName) == ["Made-up Floor", "Floor 2", "Made-up Upstairs"])
    }

    @Test func aLongLabelIsCutBeforeItNamesARoomOrAPiece() throws {
        let label = String(repeating: "Made-up ", count: 40)
        let text = String(
            decoding: plan(room: #"<furniture symbolInstance="F-1-1" width="0.85" depth="0.8"/>"#), as: UTF8.self)
        let data = Data(text.replacingOccurrences(of: "Made-up Den", with: label).utf8)
        let furniture = try MagicPlanFurniture.read(planXML: data)
        let room = try #require(furniture.items.first?.room)
        #expect(room.count <= MagicPlanImporter.maximumNameLength)
        #expect(label.hasPrefix(room))
        let rooms = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms
        #expect(rooms.map(\.extracted.room.name) == [room])
        var piece = try #require(FurnitureImportPlan(furniture: furniture, catalog: []).additions.first)
        piece.id = "armchair"
        #expect(throws: Never.self) { try PieceList(pieces: [piece]).validated() }
    }

    @Test func aCatalogTooLargeToReadAgainIsNeverWritten() throws {
        let catalog = catalog()
        try catalog.add(PieceDraft(name: "Made-up Sofa", kind: .sofa, size: ItemSize(width: 2, depth: 1, height: 1)))
        var list = try catalog.list()
        list.pieces[0].notes = String(repeating: "x", count: Int(PieceCatalog.maximumCatalogBytes))
        #expect(throws: PieceCatalogError.self) { try catalog.write(list) }
        #expect(try catalog.pieces().first?.notes == nil)
    }

    // MARK: The table

    @Test func theTableMatchesByNameThenStemAndIgnoresCase() {
        #expect(MagicPlanFurnitureKinds.entry(for: "armchair") == .kind(.armchair, words: "Armchair"))
        #expect(MagicPlanFurnitureKinds.entry(for: "DoubleBed") == .kind(.bed, words: "Double bed"))
        #expect(MagicPlanFurnitureKinds.entry(for: "bathtub") == .notAPiece(words: "Bathtub"))
        for unmapped in ["sofa-modern", "chair", "table", "", " sofa", "2armchair", "armchair.2", "123"] {
            #expect(MagicPlanFurnitureKinds.entry(for: unmapped) == nil, "\(unmapped)")
        }
        for (symbol, entry) in MagicPlanFurnitureKinds.table {
            #expect(symbol == symbol.lowercased() && !symbol.contains(" "), "\(symbol)")
            switch entry {
            case .kind(_, let words), .notAPiece(let words), .feature(_, let words):
                #expect(!words.isEmpty && words.first!.isUppercase)
            }
        }
    }

    /// MagicPlan's own names from the owner's plan (decision 587): standard symbol names, nothing private.
    @Test(arguments: [
        ("couch2", FurnitureKind.sofa), ("sectionalcouch7", .sectional), ("armchair2", .armchair),
        ("tablecoffeerectangular", .coffeeTable), ("tablecoffeeround", .coffeeTable), ("tableroundining", .diningTable),
        ("deskwithchair", .desk), ("chestofdrawers", .dresser), ("chestofdrawers2", .dresser),
        ("2doorswardrobe", .wardrobe), ("shelvingunit", .shelvingUnit), ("bookcase", .bookshelf), ("carpet5", .rug),
        ("treepine", .plant), ("crib", .crib), ("woodtable", .diningTable), ("treadmills", .other),
    ])
    func theOwnersFurnitureNamesMap(symbol: String, kind: FurnitureKind) throws {
        guard case .kind(let found, _) = MagicPlanFurnitureKinds.entry(for: symbol) else {
            Issue.record("\(symbol) has no kind")
            return
        }
        #expect(found == kind)
    }

    @Test(arguments: [
        "basecabinet15.us", "basecabinet18.us", "basecabinetcarousel.us", "basecabinetadjustable.us",
        "basecabinetdrawers.us", "basecabinetdrawersadjustable.us", "basecabinetfiller.us", "cabinetwithhood",
        "counterkitchen2", "islandkitchen", "sinkdouble", "sinksingle", "ceilinglight", "wall", "staircaseupright",
        "appliances-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10", "plumbing-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10",
    ])
    func theOwnersKitchenAndBathFixturesAreNotPieces(symbol: String) {
        // Kitchen cabinets, islands and counters are now features a room update proposes (decision 1045): still never a
        // piece.
        switch MagicPlanFurnitureKinds.entry(for: symbol) {
        case .notAPiece, .feature: return
        default: break
        }
        guard case .notAPiece = MagicPlanFurnitureKinds.entry(for: symbol) else {
            Issue.record("\(symbol) is not marked as a fixture")
            return
        }
    }

    @Test func furnitureLibrarySymbolsStayUnmapped() {
        for symbol in [
            "furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10",
            "59c20c4f83fde@edit:0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10",
        ] {
            #expect(MagicPlanFurnitureKinds.entry(for: symbol) == nil, "\(symbol)")
        }
        #expect(MagicPlanFurnitureKinds.stem(of: "basecabinet15.us") == "basecabinet")
        #expect(MagicPlanFurnitureKinds.stem(of: "2doorswardrobe") == "2doorswardrobe")
    }

    @Test(arguments: [
        (
            "furniture-1519e280-8cf4-400e-9ff4-cfce103b5eff",
            MagicPlanFurnitureKinds.Entry.kind(.diningTable, words: "Dining table")
        ),
        ("furniture-213f35be-c876-4a87-8d78-ad64b7b31c57", .kind(.dresser, words: "Chest of drawers")),
        ("furniture-4358c9fa-f49e-4346-aa0c-c378c9178879", .kind(.bed, words: "Full bed")),
        ("furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", .feature(.shelving, words: "Wall shelf")),
        ("furniture-661c2ba9-1b87-4e86-883f-484a7cb531fb", .kind(.diningTable, words: "Dining table")),
        ("furniture-b2e77462-8a9b-4712-8879-e6b3e4709372", .kind(.bed, words: "King bed")),
        ("furniture-bfeb694b-ad83-4c4a-adf9-8765fd065047", .kind(.bench, words: "Bench")),
        ("furniture-cf19404d-d69c-4599-a9e2-16e0db9b9008", .kind(.sectional, words: "Sectional sofa")),
        ("furniture-d6344045-b235-4836-9605-8903f2852d79", .kind(.armchair, words: "Armchair")),
        ("furniture-e06a776d-dad4-4564-80d7-f0c2ebdad963", .kind(.bookshelf, words: "China cabinet")),
        ("furniture-e5f80d7e-d8c0-455a-a0c8-8b7da74669fd", .kind(.bed, words: "Bunk bed")),
        ("furniture-efd4293a-dfd4-4b7a-a568-ee9d5b023168", .kind(.floorLamp, words: "Floor lamp")),
    ])
    func libraryNamesFromMagicPlanMap(symbol: String, expected: MagicPlanFurnitureKinds.Entry) {
        #expect(MagicPlanFurnitureKinds.entry(for: symbol) == expected)
        #expect(MagicPlanFurnitureKinds.entry(for: symbol.uppercased()) == expected)
        #expect(MagicPlanFurnitureKinds.isLibrarySymbol(symbol))
    }

    @Test func aLibrarySymbolIsToldApart() {
        #expect(MagicPlanFurnitureKinds.isLibrarySymbol("furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10"))
        #expect(MagicPlanFurnitureKinds.isLibrarySymbol("plumbing-0B5E7C1A-2F4D-4C8E-9A61-3D2F7E8B9C10"))
        #expect(!MagicPlanFurnitureKinds.isLibrarySymbol("madeupwidget"))
        #expect(!MagicPlanFurnitureKinds.isLibrarySymbol("furniture-chair"))
        #expect(MagicPlanFurnitureKinds.isLibrarySymbol("59c20c4f83fde@edit:0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10"))
        #expect(!MagicPlanFurnitureKinds.isLibrarySymbol("@edit:"))
    }

    // MARK: The plan

    @Test func theTrapsGiveEveryOutcome() throws {
        let furniture = try MagicPlanFurniture.read(planXML: traps())
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [])
        #expect(
            plan.additions.map(\.name) == [
                "Bench · Made-up Floor", "Sofa · Made-up Hall", "Armchair · Made-up Hall", "Armchair 2 · Made-up Hall",
                "Coffee table · Made-up Hall", "Desk · Floor 2", "Double bed · Made-up Bedroom",
                "Nightstand · Made-up Bedroom", "Nightstand 2 · Made-up Bedroom",
            ])
        #expect(plan.additions.allSatisfy { $0.status == .owned && $0.heightUnconfirmed == true && $0.id.isEmpty })
        #expect(plan.alreadyInCatalog == 0)
        #expect(plan.notFurniture.map(\.type) == ["bathtub"])
        #expect(plan.notFurniture.map(\.words) == ["Bathtub"])
        #expect(plan.unmapped.map(\.type) == ["furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10", "madeupwidget"])
        #expect(plan.unmapped.map(\.isLibrarySymbol) == [true, false])
        #expect(plan.problems.count == 4)
        #expect(plan.furnitureCount == 16)
        #expect(Set(furniture.items.map(\.idSource)) == Set(MagicPlanFurniture.IDSource.allCases))
        #expect(Set(furniture.items.map(\.typeSource)) == Set(MagicPlanFurniture.TypeSource.allCases))
        let sofa = try #require(plan.additions.first { $0.kind == .sofa })
        #expect(sofa.size == ItemSize(width: 2.1, depth: 0.9, height: 0.85))
        #expect(sofa.magicPlan?.type == "sofa")
        #expect(sofa.magicPlan?.room == "Made-up Hall")
        #expect(sofa.magicPlan?.floor == "Made-up Floor")
        let bench = try #require(plan.additions.first { $0.kind == .bench })
        #expect(bench.magicPlan?.room == nil)
        // No height in the file: the middle of the kind's typical range.
        let table = try #require(plan.additions.first { $0.kind == .coffeeTable })
        let typical = FurnitureKind.coffeeTable.typicalSize.height
        #expect(table.size.height == (typical.lowerBound + typical.upperBound) / 2)
    }

    @Test func aNameTheCatalogHoldsIsNumberedPast() throws {
        let furniture = try MagicPlanFurniture.read(
            planXML: plan(room: #"<furniture symbolInstance="F-1-1" width="0.85" depth="0.8"/>"#))
        let existing = Piece(
            id: "armchair-made-up-den", name: "Armchair · Made-up Den", kind: .armchair,
            size: ItemSize(width: 0.8, depth: 0.8, height: 0.9), status: .chosen)
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [existing])
        #expect(plan.additions.map(\.name) == ["Armchair 2 · Made-up Den"])
    }

    // MARK: The catalog

    @Test func addingMakesOwnedPiecesWithIDsAndASecondImportAddsNothing() throws {
        let catalog = catalog()
        try catalog.add(
            PieceDraft(name: "Sofa · Made-up Hall", kind: .sofa, size: ItemSize(width: 2, depth: 1, height: 1)))
        let furniture = try MagicPlanFurniture.read(planXML: traps())
        let first = FurnitureImportPlan(furniture: furniture, catalog: try catalog.pieces())
        #expect(first.additions.first { $0.kind == .sofa }?.name == "Sofa 2 · Made-up Hall")
        let result = try catalog.addFurniture(first)
        #expect(result.added.count == 9 && result.skipped == 0)
        let pieces = try catalog.pieces()
        #expect(pieces.count == 10)
        #expect(pieces.dropFirst().map(\.id).contains("sofa-2-made-up-hall"))
        #expect(pieces.dropFirst().map(\.id).contains("armchair-2-made-up-hall"))
        #expect(pieces.dropFirst().allSatisfy { $0.status == .owned && $0.heightUnconfirmed == true })

        let second = FurnitureImportPlan(furniture: furniture, catalog: pieces)
        #expect(second.additions.isEmpty)
        #expect(second.alreadyInCatalog == 9)
        #expect(try catalog.addFurniture(second).added.isEmpty)
        #expect(try catalog.pieces().count == 10)
    }

    /// A cabinet recognized by its symbol, or only by MagicPlan's catalog name for it, is built in and becomes no piece.
    @Test func addingFurnitureMakesNoPieceOfACabinet() throws {
        let catalog = catalog()
        let library = "furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10"
        let types = ["basecabinet15.us", "wallcabinet", "islandkitchen", library, "sofa"]
        let items = types.enumerated().map { index, type in
            "<furniture uid=\"mu-\(index)\" symbolId=\"\(type)\" width=\"0.9\" depth=\"0.6\" height=\"0.9\"/>"
        }
        let furniture = try MagicPlanFurniture.read(planXML: plan(room: items.joined()))
        #expect(furniture.items.count == 5)
        let named = FurnitureImportPlan(
            furniture: furniture, catalog: [], names: SymbolNames([library: "Base Cabinet 15\""]))
        #expect(named.unmapped.isEmpty && named.notFurniture.map(\.count).reduce(0, +) == 4)
        #expect(named.furnitureCount == 5)
        #expect(FurnitureImportPlan(furniture: furniture, catalog: []).unmapped.map(\.type) == [library])
        #expect(try catalog.addFurniture(named).added.map(\.kind) == [.sofa])
        #expect(try catalog.pieces().map(\.kind) == [.sofa])
    }

    @Test func aPlanMadeBeforeAnotherAddAddsNothingTwice() throws {
        let catalog = catalog()
        let furniture = try MagicPlanFurniture.read(planXML: traps())
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [])
        try catalog.addFurniture(plan)
        let again = try catalog.addFurniture(plan)
        #expect(again.added.isEmpty && again.skipped == 9)
        #expect(try catalog.pieces().count == 9)
    }

    /// Two adds of one plan and four other writers at once, on threads of their own: every read-modify-write holds
    /// `pieces/.lock`, so each piece of furniture is added once and no other writer's piece is lost (decision 579).
    @Test func interleavedAddsAddEachPieceOnceAndLoseNothing() async throws {
        let catalog = catalog()
        let plan = FurnitureImportPlan(furniture: try MagicPlanFurniture.read(planXML: traps()), catalog: [])
        let results = await withTaskGroup(of: Int?.self) { group in
            for writer in 0..<6 {
                group.addTask {
                    await Task.detached {
                        if writer < 2 { return try? catalog.addFurniture(plan).added.count }
                        _ = try? catalog.add(
                            PieceDraft(
                                name: "Made-up Stool \(writer)", kind: .ottoman,
                                size: ItemSize(width: 0.4, depth: 0.4, height: 0.45)))
                        return nil
                    }.value
                }
            }
            var counts: [Int?] = []
            for await count in group { counts.append(count) }
            return counts
        }
        #expect(results.compactMap { $0 }.sorted() == [0, 9])
        let pieces = try catalog.pieces()
        #expect(pieces.filter { $0.magicPlan != nil }.count == 9)
        #expect(pieces.filter { $0.kind == .ottoman }.count == 4)
        #expect(FileManager.default.fileExists(atPath: catalog.url.appending(path: ".lock").path))
    }

    @Test func aDeletedPieceComesBackOnTheNextImport() throws {
        let catalog = catalog()
        let furniture = try MagicPlanFurniture.read(planXML: traps())
        try catalog.addFurniture(FurnitureImportPlan(furniture: furniture, catalog: []))
        var list = try catalog.list()
        list.pieces.removeAll { $0.kind == .desk }
        try catalog.write(list)
        let plan = FurnitureImportPlan(furniture: furniture, catalog: try catalog.pieces())
        #expect(plan.additions.map(\.name) == ["Desk · Floor 2"])
        #expect(plan.alreadyInCatalog == 8)
    }
}
