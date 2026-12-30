import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// One change asked for in the headset (decision 2110), over made-up products of `living-rect/good`'s sofa, made-up pages
/// and stand-ins: no model reads the words or the photos, no page is loaded and nothing is paid for.
final class PieceChangerTests {
    private let folder: URL
    private let catalog: LocalProductCatalog
    private let room: PreparedRoom
    private let layout: Layout
    private let sofa: PlacedItem

    init() throws {
        folder = try temporaryDirectory()
        catalog = LocalProductCatalog(url: folder.appending(path: "catalog"))
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        sofa = try #require(layout.item("sofa-1"))
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Stand-ins

    /// "Writes" a model at any size.
    struct StandInPlacer: ProductModelPlacing {
        func place(
            _ source: URL, turn: Double?, trying steps: [Double], size: ItemSize, name: String, in folder: URL
        ) async -> Result<PlacedProductModel, ProductLookRefusal> {
            .success(PlacedProductModel(file: folder.appending(path: "\(name).usdz"), turn: turn ?? 0))
        }
    }

    final class StandInMatcher: LookMatching {
        private let answer: [LookMatch]?
        private let asked = Mutex<[LookMatchRequest]>([])
        var requests: [LookMatchRequest] { asked.withLock { $0 } }

        init(_ answer: [LookMatch]?) { self.answer = answer }

        func match(_ request: LookMatchRequest) async -> [LookMatch]? {
            asked.withLock { $0.append(request) }
            return answer
        }
    }

    /// Records what it was asked to pay for.
    final class StandInMaker: ChangeModelMaking {
        private let result: MadeModel
        private let asked = Mutex<[(id: String, photo: Int)]>([])
        var requests: [(id: String, photo: Int)] { asked.withLock { $0 } }

        init(_ result: MadeModel) { self.result = result }

        func make(_ offer: PieceChangeOffer, photo: Int) async -> MadeModel {
            asked.withLock { $0.append((offer.item.candidate.product.id, photo)) }
            return result
        }
    }

    /// A page for each address, `withModel` naming those that show a model of their own.
    final class Pages: ProductPageLoading {
        private let template: String
        private let withModel: Set<String>
        private let asked = Mutex<[String]>([])
        var read: [String] { asked.withLock { $0 } }

        init(withModel: Set<String>) throws {
            self.withModel = withModel
            template = try String(
                contentsOf: fixtureCatalog.root.appending(path: "listings/pages/jsonld-product-3dmodel.page.json"),
                encoding: .utf8)
        }

        func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
            -> ProductPage
        {
            let slug = url.lastPathComponent
            asked.withLock { $0.append(slug) }
            var text =
                template.replacingOccurrences(of: "/p/made-up-lounge-chair", with: "/p/\(slug)")
                .replacingOccurrences(of: "HP-1234.A", with: "HP-\(slug)")
                .replacingOccurrences(of: "40012345", with: "sku-\(slug)")
            if !withModel.contains(slug) { text = text.replacingOccurrences(of: "3DModel", with: "MadeUpNothing") }
            guard let page = try? JSONDecoder().decode(ProductPage.self, from: Data(text.utf8)) else {
                throw .unreachable("the made-up page did not decode")
            }
            return page
        }
    }

    private struct Rig {
        var changer: PieceChanger
        var pages: Pages
        var maker: StandInMaker
        var generator: StandInGenerator
    }

    private func file(_ name: String, _ magic: [UInt8]) throws -> URL {
        let url = folder.appending(path: name)
        try (Data(magic) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private func rig(
        _ parsed: ParsedRequest, matcher: StandInMatcher? = nil, pageModels: Set<String> = [],
        made: MadeModel = .overAllowance, cleanPhotos: Bool = true, mayReadLater: Bool = true,
        artPhoto: Data? = nil
    ) throws -> Rig {
        let transport = StandInTransport()
        let pages = try Pages(withModel: pageModels)
        let photo = try file("photo.png", [0x89, 0x50, 0x4E, 0x47])
        if let artPhoto { try artPhoto.write(to: photo) }
        let page = try JSONDecoder().decode(
            ProductPage.self,
            from: Data(
                contentsOf: fixtureCatalog.root.appending(path: "listings/pages/jsonld-product-3dmodel.page.json")))
        let stats = PhotoStats(
            pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: cleanPhotos ? 0.99 : 0.2,
            coverage: cleanPhotos ? 0.45 : 0.95)
        var samples = ["png": stats]
        for url in ListingParser.parse(page).photos {
            transport.stub(url.absoluteString, .file(photo))
            samples[url.lastPathComponent] = stats
        }
        let generator = StandInGenerator(.rejecting)
        let services = ListingServices(
            pageLoader: pages, transport: transport, catalog: catalog,
            preparer: StandInPreparer(working: try file("working.usdz", [0x50, 0x4B, 0x03, 0x04])),
            generator: generator, spending: StandInSpending(), photos: StandInPhotoSampler(samples), extractor: nil)
        let finder = ProductLookFinder(
            services: services, placer: StandInPlacer(),
            pictures: artPhoto != nil
                ? ArtPhotos.reader()
                : ArtImageReader(
                    preparer: StandInSurfaceImagePreparer(result: .failure(.notAnImage(name: "made-up"))),
                    coder: StandInSwatchImageCoder())
        ) { ProductLookFinder.page(of: $0, terms: nil) }
        let maker = StandInMaker(made)
        return Rig(
            changer: PieceChanger(
                parser: StandInParser(parsed), matcher: matcher, finder: finder, maker: maker,
                mayReadLaterPage: { _ in mayReadLater }, folder: folder),
            pages: pages, maker: maker, generator: generator)
    }

    private func input(
        _ ids: [String], items: [String] = ["sofa-1"], shown: Set<String> = [], layout edited: Layout? = nil
    ) -> PieceChangeInput {
        let layout = edited ?? layout
        let products = ids.map { ProductPlanBuilderTests.product($0, like: sofa, price: 1500) }
        return PieceChangeInput(
            words: "something rounder, in green", itemIDs: items,
            context: EditResolverContext(
                room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
                roomSlug: "living-rect", variant: "good", profile: nil, profiles: [], pieces: [],
                suggestions: SuggestionSnapshot(
                    products: products, judgments: [:], pageSizes: .none, dismissed: [], budget: nil),
                now: Date(timeIntervalSince1970: 1_800_000_000)),
            shown: shown, currentName: "Made-Up Old Sofa")
    }

    private static func swap(
        _ words: [String] = ["round", "green"], sizeWords: [SwapConstraint.SizeWord] = [], price: String? = nil
    ) -> ParsedRequest {
        .edits(
            [
                .swap(
                    itemID: "sofa-1",
                    constraint: SwapConstraint(
                        sizeWords: sizeWords, priceCeiling: price, profileID: nil, otherWords: words, words: "round"))
            ], dropped: [])
    }

    private func run(_ rig: Rig, _ input: PieceChangeInput) async -> (PieceChangeOutcome, [PieceChangeStep]) {
        let steps = Mutex<[PieceChangeStep]>([])
        let outcome = await rig.changer.change(input) { step in steps.withLock { $0.append(step) } }
        return (outcome, steps.withLock { $0 })
    }

    private func shown(_ outcome: PieceChangeOutcome) throws -> ChangedPiece {
        guard case .shown(let piece) = outcome else {
            Issue.record("nothing was shown: \(outcome)")
            throw ProductLookRefusal(reason: "nothing was shown")
        }
        return piece
    }

    // MARK: Finding

    /// Wall art is changed for a picture from its page, for nothing, hung where the old one was (decision 2119).
    @Test func wallArtIsShownAsAPicture() async throws {
        let size = ItemSize(width: 0.6, depth: 0.03, height: 0.9)
        let art = try ItemFactory.mountedItem(
            kind: .wallArt, at: Vec2(x: 1.8, z: 4.8), in: layout, room: room, size: size
        ).get()
        var hung = layout
        hung.items.append(art)
        let parsed = ParsedRequest.edits(
            [
                .swap(
                    itemID: art.id,
                    constraint: SwapConstraint(
                        sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: ["blue"], words: "blue"))
            ], dropped: [])
        let poster = ArtPhotos.encoded(MadeUpArtwork.poster(size: (width: 400, height: 600)))
        let rig = try rig(
            parsed, matcher: StandInMatcher([LookMatch(productID: "print", quality: .good)]), artPhoto: poster)
        var asked = input([], items: [art.id], layout: hung)
        asked.context.suggestions?.products = [ProductPlanBuilderTests.product("print", like: art, price: 90)]
        let piece = try shown(await run(rig, asked).0)
        guard case .picture(_, let turns, let file)? = piece.item.look else {
            Issue.record("it is not shown as a picture")
            return
        }
        #expect(turns == 0 && FileManager.default.fileExists(atPath: file.path))
        #expect(rig.maker.requests.isEmpty && rig.generator.callCount == 0)
        let changed = try #require(piece.room.layout.item(art.id))
        #expect(changed.mount == .wall && changed.position == art.position && changed.elevation == art.elevation)
    }

    @Test func aFreeModelAmongTheGoodMatchesIsShownAndNothingIsPaidFor() async throws {
        let matcher = StandInMatcher([
            LookMatch(productID: "a", quality: .good),
            LookMatch(productID: "b", quality: .good, misses: "only in gray"),
            LookMatch(productID: "c", quality: .close),
        ])
        let rig = try rig(Self.swap(), matcher: matcher, pageModels: ["b", "c"])
        let (outcome, steps) = await run(rig, input(["a", "b", "c"]))
        let piece = try shown(outcome)
        #expect(piece.item.candidate.product.id == "b")
        #expect(piece.match.misses == "only in gray")
        #expect(piece.entry != nil)
        #expect(piece.room.layout.item("sofa-1")?.pieceID == piece.item.piece.id)
        #expect(rig.maker.requests.isEmpty && rig.generator.callCount == 0)
        #expect(steps.prefix(2) == [.reading, .looking(.sofa)])
        #expect(matcher.requests.first?.words == "something rounder, in green")
        #expect(matcher.requests.first?.current.hasPrefix("Made-Up Old Sofa, sofa, ") == true)
    }

    @Test func aCloseMatchNeverBeatsAGoodOneToSaveMoney() async throws {
        let matcher = StandInMatcher([
            LookMatch(productID: "b", quality: .close), LookMatch(productID: "a", quality: .good),
        ])
        let rig = try rig(Self.swap(), matcher: matcher, pageModels: ["b"])
        let (outcome, steps) = await run(rig, input(["a", "b"]))
        guard case .asksMoney(let offer) = outcome else {
            Issue.record("the allowance was not asked about: \(outcome)")
            return
        }
        #expect(offer.item.candidate.product.id == "a")
        #expect(rig.maker.requests.map(\.id) == ["a"])
        #expect(rig.pages.read == ["a"])
        #expect(steps.last == .makingModel)
        #expect(rig.generator.callCount == 0)
    }

    /// Its owner has paid for this look, or is about to: no other is bought in its place (decision 2117).
    @Test func aModelBeingMadeIsWaitedForAndNoOtherIsPaidFor() async throws {
        let matcher = StandInMatcher([
            LookMatch(productID: "a", quality: .good), LookMatch(productID: "b", quality: .good),
        ])
        let rig = try rig(Self.swap(), matcher: matcher)
        let asked = input(["a", "b"])
        let product = try #require(asked.context.suggestions?.products.first { $0.id == "a" })
        let claim = rig.changer.finder.services.generations.claim(
            product.identifiers + (ProductIdentifier.canonicalURL(product.pageURL).map { [$0] } ?? []))
        #expect(claim != nil)
        guard case .waits(let productID, let words) = await run(rig, asked).0 else {
            Issue.record("another was looked for")
            return
        }
        #expect(productID == "a" && words == ChangeText.madeElsewhere(product.name) && rig.maker.requests.isEmpty)
    }

    @Test func aPhotoIsAskedForOnlyWhenNoneShowsTheProductAlone() async throws {
        let matcher = StandInMatcher([LookMatch(productID: "a", quality: .good)])
        let rig = try rig(Self.swap(), matcher: matcher, cleanPhotos: false)
        let (outcome, _) = await run(rig, input(["a"]))
        guard case .asksPhoto(let offer) = outcome else {
            Issue.record("no photo was asked for: \(outcome)")
            return
        }
        #expect(!offer.offer.photos.isEmpty)
        #expect(rig.maker.requests.isEmpty)
        // The owner's pick is what is paid for.
        _ = await rig.changer.make(offer, photo: 0)
        #expect(rig.maker.requests.map(\.photo) == [0])
    }

    @Test func anAnswerNamesOnlyWhatItWasShownAndAnotherPassesOverWhatWasShown() async throws {
        let matcher = StandInMatcher([
            LookMatch(productID: "invented", quality: .good), LookMatch(productID: "b", quality: .good),
            LookMatch(productID: "b", quality: .close),
        ])
        let rig = try rig(Self.swap(), matcher: matcher, pageModels: ["a", "b"])
        let piece = try shown(await run(rig, input(["a", "b"], shown: ["a"])).0)
        #expect(piece.item.candidate.product.id == "b" && piece.match.quality == .good)
        #expect(matcher.requests.first?.candidates.map(\.product.id) == ["b"])
        let (none, _) = await run(rig, input(["a", "b"], shown: ["a", "b"]))
        guard case .nothing(let words) = none else {
            Issue.record("something was shown twice")
            return
        }
        #expect(words == "I found no other sofas like that in your catalogs.")
    }

    @Test func withNoAnswerTheWordsAreMatchedOnTextAndEveryMatchIsClose() async throws {
        let rig = try rig(Self.swap(), matcher: StandInMatcher(nil), pageModels: ["plain", "green"])
        let piece = try shown(await run(rig, input(["plain", "green"])).0)
        #expect(piece.item.candidate.product.id == "green")
        #expect(piece.match.quality == .close)
    }

    @Test func wordsOfPriceAloneAskNoModel() async throws {
        let matcher = StandInMatcher([])
        let rig = try rig(Self.swap([], price: "$2,000"), matcher: matcher, pageModels: ["a"])
        #expect(try shown(await run(rig, input(["a"])).0).match.quality == .good)
        #expect(matcher.requests.isEmpty)
        let unread = try self.rig(Self.swap([], price: "a fair bit"), pageModels: ["a"])
        guard case .question(let question) = await run(unread, input(["a"])).0 else {
            Issue.record("a price that is no number was taken for one")
            return
        }
        #expect(question == ConversationText.unreadablePrice)
    }

    @Test func atMostFourPagesAreReadAndLaterOnesNeedTheirStoresLeave() async throws {
        let ids = ["a", "b", "c", "d", "e", "f"]
        let matches = ids.map { LookMatch(productID: $0, quality: .good) }
        let rig = try rig(Self.swap(), matcher: StandInMatcher(matches))
        _ = await run(rig, input(ids))
        #expect(rig.pages.read == ["a", "b", "c", "d"])
        let refused = try self.rig(Self.swap(), matcher: StandInMatcher(matches), mayReadLater: false)
        _ = await run(refused, input(ids))
        #expect(refused.pages.read == ["a"])
    }

    // MARK: What is not a swap

    @Test func aTurnIsTheConversationsAndAnythingElseIsForTheMac() async throws {
        let turn = try rig(.edits([.rotate(itemID: "sofa-1", target: .half)], dropped: []))
        guard case .edited(let proposal) = await run(turn, input([])).0 else {
            Issue.record("a turn was not made")
            return
        }
        #expect(proposal.layout.item("sofa-1")?.yawDegrees != sofa.yawDegrees)
        for edits in [[RequestedEdit.remove(itemID: "plant-1")], [.restyle(profileID: "japandi", instruction: "x")]] {
            let other = try rig(.edits(edits, dropped: []))
            guard case .nothing(let words) = await run(other, input(["a"])).0 else {
                Issue.record("another piece was changed")
                return
            }
            #expect(words == ChangeText.onlyThisPiece)
        }
    }

    @Test func aLockedOrMissingPieceEndsWithASentenceBeforeAnyModelIsAsked() async throws {
        var locked = layout
        let index = try #require(locked.items.firstIndex { $0.id == "sofa-1" })
        locked.items[index].locked = true
        let rig = try rig(Self.swap(), pageModels: ["a"])
        let (outcome, steps) = await run(rig, input(["a"], layout: locked))
        guard case .nothing(let words) = outcome else {
            Issue.record("a locked sofa was changed")
            return
        }
        #expect(words.contains("locked"))
        #expect(steps.isEmpty)
        guard case .nothing(ChangeText.gone) = await run(rig, input(["a"], items: ["sofa-9"])).0 else {
            Issue.record("a missing piece was changed")
            return
        }
    }

    @Test func aMatchingSetChangesTogetherWithOneModel() async throws {
        let chairs = ["armchair-1", "reading-chair-1"]
        let chair = try #require(layout.item(chairs[0]))
        var input = input([], items: chairs)
        input.context.suggestions?.products = [ProductPlanBuilderTests.product("a", like: chair)]
        let parsed = ParsedRequest.edits(
            [
                .swap(
                    itemID: chairs[0],
                    constraint: SwapConstraint(
                        sizeWords: [], priceCeiling: nil, profileID: nil, otherWords: ["round"], words: "round"))
            ], dropped: [])
        let rig = try rig(parsed, pageModels: ["a"])
        let piece = try shown(await run(rig, input).0)
        for id in chairs { #expect(piece.room.layout.item(id)?.pieceID == piece.item.piece.id) }
        #expect(rig.pages.read == ["a"])
    }

    // MARK: Paying

    @Test func aFailedModelLeavesASentenceAndASavedOneIsShown() async throws {
        let matcher = StandInMatcher([LookMatch(productID: "a", quality: .good)])
        let failing = try rig(Self.swap(), matcher: matcher, made: .failed("the made-up service is down."))
        guard case .nothing(let words) = await run(failing, input(["a"])).0 else {
            Issue.record("a model that failed was shown")
            return
        }
        #expect(words == "Made-Up a could not be shown: the made-up service is down.")
        // A model on this Mac needs no page and no money.
        let free = try rig(Self.swap(), matcher: matcher, pageModels: ["a"])
        _ = try shown(await run(free, input(["a"])).0)
        let entry = try #require(try catalog.entries().first)
        let making = try rig(
            Self.swap(), matcher: StandInMatcher([LookMatch(productID: "z", quality: .good)]), made: .made(entry))
        let piece = try shown(await run(making, input(["z"])).0)
        #expect(piece.entry?.id == entry.id)
        guard case .model(_, .generated, _, _)? = piece.item.look else {
            Issue.record("the model made was not shown")
            return
        }
    }
}
