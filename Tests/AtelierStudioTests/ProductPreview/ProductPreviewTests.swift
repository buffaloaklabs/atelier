import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// See the Room with These's logic (decisions 1891 to 1896), over made-up products and `living-rect/good`.
struct ProductPreviewTests {
    private static let photo = URL(filePath: "/made-up/photo.png")

    private static func dollars(_ amount: String) -> Money {
        Money(amount: Decimal(string: amount)!, currency: "USD")
    }

    private static func candidate(_ product: SuggestionProduct) -> SuggestionCandidate {
        SuggestionCandidate(
            product: product, judgment: nil, sizeCloseness: 1, swapped: false, style: .noProfile, tasteMatches: [],
            score: 1, heightPosition: nil, fit: nil)
    }

    private static func item(
        _ itemIDs: [String], in layout: Layout, size: ItemSize? = nil, state: ProductPreview.State = .waiting
    ) throws -> ProductPreview.Item {
        let first = try #require(layout.item(itemIDs[0]))
        let candidate = candidate(ProductPlanBuilderTests.product("made-up-\(itemIDs[0])", like: first))
        var item = try #require(ProductPreview.items(of: [(itemIDs, candidate)], in: layout).first)
        if let size { item.piece.size = size }
        item.state = state
        return item
    }

    private static func offer(_ price: String = "0.30", isSure: Bool = true, photos: Int = 1) -> ProductPreview.Offer {
        ProductPreview.Offer(
            photos: (0..<photos).map { URL(filePath: "/made-up/\($0).png") }, photo: 0, price: dollars(price),
            isSure: isSure)
    }

    private static func good() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    /// One product on several rows is one item, so its model is paid for once and Keep adds one piece.
    @Test func oneProductOnTwoRowsIsOneItem() throws {
        let (_, layout) = try Self.good()
        let chair = Self.candidate(
            ProductPlanBuilderTests.product("made-up-chair", like: try #require(layout.item("armchair-1"))))
        let items = ProductPreview.items(of: [(["armchair-1"], chair), (["reading-chair-1"], chair)], in: layout)
        #expect(items.map(\.itemIDs) == [["armchair-1", "reading-chair-1"]])
        #expect(items.first?.piece.id == "preview-armchair-1")
    }

    // MARK: The question

    @Test func theQuestionAddsUpWhatIsChecked() throws {
        let (_, layout) = try Self.good()
        var preview = ProductPreview(
            roomSlug: "living-rect", variant: "good",
            items: [
                try Self.item(
                    ["sofa-1"], in: layout,
                    state: .ready(.model(entryID: "made-up", source: .saved, turn: 0, file: Self.photo))),
                try Self.item(["armchair-1"], in: layout), try Self.item(["coffee-table-1"], in: layout),
            ])
        #expect(preview.isFinding && !preview.canShow)
        #expect(ProductPreviewText.summary(preview) == "Looking for each product's model: 1 of 3.")
        let month = ProductPreview.Month(spent: Self.dollars("1.20"), cap: Self.dollars("10"))
        preview.offer(Self.offer(), for: "armchair-1", month: month)
        preview.offer(Self.offer(isSure: false, photos: 2), for: "coffee-table-1", month: month)
        // Only the product whose photo shows it alone is checked for the owner.
        #expect(preview.checked.map(\.rowID) == ["armchair-1"])
        #expect(preview.price == Self.dollars("0.30"))
        #expect(
            ProductPreviewText.summary(preview)
                == "1 has a model or picture already. 2 need a model made, $0.60 for both.")
        var three = ProductPreview(
            roomSlug: "living-rect", variant: "good",
            items: try ["armchair-1", "coffee-table-1", "sofa-1"].map { try Self.item([$0], in: layout) })
        for item in three.items { three.offer(Self.offer(), for: item.rowID, month: month) }
        #expect(ProductPreviewText.summary(three) == "3 need a model made, $0.90 for all 3.")
        #expect(ProductPreviewText.showButton(preview) == "Make 1 Model for $0.30 and See the Room")
        // Choosing another photo of a product is asking for it.
        preview.useNextPhoto(of: "coffee-table-1")
        #expect(preview.item("coffee-table-1")?.offer?.photo == 1)
        #expect(ProductPreviewText.showButton(preview) == "Make 2 Models for $0.60 and See the Room")
        #expect(preview.canShow)
        preview.update("armchair-1") { $0.isChecked = false }
        #expect(preview.startShowing() == ["coffee-table-1"])
        #expect(preview.item("armchair-1")?.state == .ready(.box(nil)))
        #expect(preview.item("coffee-table-1")?.state == .inLine)
        #expect(!preview.canKeep)
    }

    @Test func theMonthsCapHoldsTheButton() throws {
        let (_, layout) = try Self.good()
        var preview = ProductPreview(
            roomSlug: "living-rect", variant: "good",
            items: [try Self.item(["sofa-1"], in: layout), try Self.item(["armchair-1"], in: layout)])
        let month = ProductPreview.Month(spent: Self.dollars("9.50"), cap: Self.dollars("10"))
        preview.offer(Self.offer(), for: "sofa-1", month: month)
        preview.offer(Self.offer(), for: "armchair-1", month: month)
        #expect(preview.isOverCap && !preview.canShow)
        #expect(
            ProductPreviewText.month(preview)
                == "This month: $9.50 of $10.00 spent. $0.50 is left, so uncheck some, or raise the cap in Settings.")
        preview.update("sofa-1") { $0.isChecked = false }
        #expect(!preview.isOverCap && preview.canShow)
    }

    // MARK: The room

    @Test func productsGoOnTheirItemsAndTheLayoutIsUntouched() throws {
        let (room, layout) = try Self.good()
        let items = [try Self.item(["sofa-1"], in: layout), try Self.item(["armchair-1"], in: layout)]
        let made = ProductPreviewRoom.make(placing: items, in: layout, room: room, profile: nil)
        #expect(made.basis == layout)
        #expect(made.placedRows == ["sofa-1", "armchair-1"])
        #expect(made.layout.item("sofa-1")?.pieceID == items[0].piece.id)
        #expect(made.layout.item("sofa-1")?.size == items[0].piece.size)
        #expect(made.problems.isEmpty && made.movedItemIDs.isEmpty)
        let kept = made.kept(as: [items[0].piece.id: "made-up-sofa"])
        #expect(kept.item("sofa-1")?.pieceID == "made-up-sofa")
        #expect(kept.item("armchair-1")?.pieceID == items[1].piece.id)
    }

    @Test func excludedLockedAndPiecedItemsAreLeftAlone() throws {
        var (room, layout) = try Self.good()
        var items = [
            try Self.item(["sofa-1"], in: layout), try Self.item(["armchair-1"], in: layout),
            try Self.item(["coffee-table-1"], in: layout),
        ]
        items[0].isIncluded = false
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].locked = true
        let table = try #require(layout.items.firstIndex { $0.id == "coffee-table-1" })
        layout.items[table].pieceID = "made-up-table"
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let made = ProductPreviewRoom.make(placing: items, in: layout, room: room, profile: nil)
        #expect(made.layout == layout && made.placedRows.isEmpty)
        // A change in the headset replaces a piece that is there; a locked item still stays (decision 2109).
        let replaced = ProductPreviewRoom.make(
            placing: items, in: layout, room: room, profile: nil, replacing: true)
        #expect(replaced.placedRows == ["coffee-table-1"])
        #expect(replaced.layout.item("coffee-table-1")?.pieceID == items[2].piece.id)
        #expect(replaced.layout.item("armchair-1") == layout.item("armchair-1"))
    }

    @Test func aRoomThatCannotHoldAProductSaysWhichRuleFails() throws {
        let (room, layout) = try Self.good()
        let vast = try Self.item(["sofa-1"], in: layout, size: ItemSize(width: 9, depth: 3, height: 0.8))
        let made = ProductPreviewRoom.make(placing: [vast], in: layout, room: room, profile: nil)
        #expect(made.placedRows == ["sofa-1"])
        #expect(!made.problems.isEmpty)
        #expect(made.layout.item("sofa-1")?.size.width == 9)
    }

    /// A product that breaks a hard rule a small move clears is made room for, and the panel names what moved (decision
    /// 1894).
    @Test func makingRoomNamesWhatMoved() throws {
        let (room, layout) = try Self.good()
        let sofa = try #require(layout.item("sofa-1"))
        let made = try #require(
            (1...20).lazy.map { step in
                var size = sofa.size
                size.depth += Double(step) * 0.05
                let item = try? Self.item(["sofa-1"], in: layout, size: size)
                return ProductPreviewRoom.make(placing: item.map { [$0] } ?? [], in: layout, room: room, profile: nil)
            }.first { $0.problems.isEmpty && Self.stands($0.layout, apartFrom: layout) })
        let moved = layout.items.map(\.id).filter { id in
            made.layout.item(id)?.position != layout.item(id)?.position
        }
        #expect(!moved.isEmpty && Set(moved).isSubset(of: made.movedItemIDs))
        let preview = ProductPreview(
            roomSlug: "living-rect", variant: "good", items: [try Self.item(["sofa-1"], in: layout)])
        let notes = ProductPreviewText.notes(preview, room: made) { "Made-Up \($0)" }
        #expect(notes.contains { note in moved.allSatisfy { note.contains("Made-Up \($0)") } })
    }

    /// Whether any item but the sofa stands elsewhere in `layout` than in `other`.
    private static func stands(_ layout: Layout, apartFrom other: Layout) -> Bool {
        other.items.contains { $0.id != "sofa-1" && layout.item($0.id)?.position != $0.position }
    }

    // MARK: Pictures

    /// A rug's picture may be up to 35% from its size's shape, and no more (decision 1893).
    @Test func aRugsPictureIsStretchedAThirdAtMost() {
        let inside = Self.photographed(width: 2010, height: 1000, whole: nil)
        let outside = Self.photographed(width: 2055, height: 1000, whole: nil)
        #expect(ProductPreviewPicture.choose([inside], kind: .rug, width: 3, height: 2)?.quarterTurns == 0)
        #expect(ProductPreviewPicture.choose([outside], kind: .rug, width: 3, height: 2) == nil)
    }

    private static func photographed(
        width: Int, height: Int, whole: ArtworkFinding.Whole?
    ) -> ArtCandidate {
        ArtCandidate(
            prepared: PreparedSurfaceImage(
                bytes: Data(), fileExtension: .jpg, pixelWidth: width, pixelHeight: height),
            name: nil,
            finding: ArtworkFinding(
                crop: SurfaceTile.PixelRect(x: 0, y: 0, width: width, height: height), whole: whole, fill: 1),
            pageIndex: 0)
    }

    @Test func aRugsPictureLiesAlongItAndARoomSceneIsNeverUsed() {
        let scene = Self.photographed(width: 900, height: 600, whole: .noPlainMargin)
        #expect(ProductPreviewPicture.choose([scene], kind: .rug, width: 3, height: 2) == nil)
        let upright = Self.photographed(width: 600, height: 900, whole: nil)
        let turned = ProductPreviewPicture.choose([scene, upright], kind: .rug, width: 3, height: 2)
        #expect(turned?.quarterTurns == 1)
        #expect(turned?.candidate.finding.crop.width == 600)
        #expect(ProductPreviewPicture.choose([upright], kind: .rug, width: 2, height: 3)?.quarterTurns == 0)
        // A picture on its side is not the picture sold.
        #expect(ProductPreviewPicture.choose([upright], kind: .wallArt, width: 0.9, height: 0.6) == nil)
        #expect(ProductPreviewPicture.choose([upright], kind: .wallArt, width: 0.6, height: 0.9)?.quarterTurns == 0)
    }
}
