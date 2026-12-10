#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Send to Drawing Room's waiting list in the studio, over a temporary inbox and queue holding the made-up queued
    /// pages, and scripted listing services, so no test reads the live inbox, loads a page or generates (decisions 502
    /// and 506).
    @MainActor
    final class StudioWaitingListingsTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets

        /// The made-up queued pages: the chair with its 3D model, the product group and the refusal.
        static let chair = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        static let group = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        static let refusal = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// A model over scripted services and a queue whose inbox holds the three made-up pages.
        private func model(withServices: Bool = true) throws -> (StudioModel, ListingQueue) {
            let model = StudioModel(house: house, playbook: nil)
            if withServices {
                let scripted = try ScriptedListingServices(
                    script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                    fixtures: try FixtureCatalog(), assets: assets, catalogURL: directory.appending(path: "catalog"))
                model.listingServices = scripted.services
            }
            let inbox = directory.appending(path: "inbox")
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let fixtures = fixtureCatalog.root.appending(path: "listings/queue")
            for name in try FileManager.default.contentsOfDirectory(atPath: fixtures.path) where name.hasSuffix(".json")
            {
                try FileManager.default.copyItem(
                    at: fixtures.appending(path: name), to: inbox.appending(path: name))
            }
            let queue = ListingQueue(
                inbox: inbox, queue: ListingQueue.queueURL(catalog: directory.appending(path: "data-catalog")))
            model.startWaitingListings(queue: queue)
            return (model, queue)
        }

        @Test func theSidebarCountsWhatTheInboxHeld() throws {
            let (model, queue) = try model()
            #expect(model.waitingListings.map(\.id) == [Self.group, Self.chair, Self.refusal])
            #expect(try FileManager.default.contentsOfDirectory(atPath: queue.inbox!.path).isEmpty)
            #expect(model.notice == nil)
            #expect(WaitingListingsSection.title(count: model.waitingListings.count) == "Waiting to import (3)")
        }

        @Test func openingAWaitingProductReadsItsSnapshot() async throws {
            let (model, _) = try model()
            #expect(model.canOpenWaitingListing)
            model.openWaitingListing(Self.chair)
            let opened = try #require(model.listingSheet)
            #expect(opened.phase == .reading)
            #expect(opened.queuedID == Self.chair)
            #expect(opened.url.absoluteString == "https://shop.example.com/p/made-up-lounge-chair/?color=oak")
            await model.waitForListing()
            let sheet = try #require(model.listingSheet)
            guard case .review(let review, _) = sheet.phase else {
                Issue.record("expected the review, got \(sheet.phase)")
                return
            }
            #expect(review.listing.name == "Made-Up Lounge Chair")
            #expect(model.waitingListings.contains { $0.id == Self.chair })
        }

        @Test func aWaitingBlockPageFailsAndStays() async throws {
            let (model, _) = try model()
            model.openWaitingListing(Self.refusal)
            await model.waitForListing()
            guard case .failed(let text)? = model.listingSheet?.phase else {
                Issue.record("expected the failed step, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(text.contains("refused to show the page"))
            #expect(text.contains(ListingFailure.fallback))
            model.closeListingSheet()
            #expect(model.waitingListings.count == 3)
        }

        @Test func savingThePieceRemovesTheWaitingProduct() async throws {
            let (model, queue) = try model()
            model.openWaitingListing(Self.chair)
            await model.waitForListing()
            model.continueToPlacing()
            await model.waitForCapture()
            await model.finishCapture()
            #expect(model.pieceSheet?.queuedListingID == Self.chair)
            model.updateForm { form in
                form.set(.name, to: "Made-Up Lounge Chair")
                form.setKind(.armchair)
                for field in form.proposed { form.confirm(field) }
            }
            try model.savePiece()
            await model.waitForPendingAttach()
            #expect(!model.waitingListings.contains { $0.id == Self.chair })
            #expect(!queue.items().items.contains { $0.id == Self.chair })
            #expect(model.waitingListings.count == 2)
        }

        @Test func cancelingKeepsTheWaitingProduct() async throws {
            let (model, _) = try model()
            model.openWaitingListing(Self.chair)
            await model.waitForListing()
            model.cancelListing()
            #expect(model.listingSheet == nil)
            #expect(model.waitingListings.count == 3)
        }

        @Test func removeTakesItOutWithoutImporting() throws {
            let (model, queue) = try model()
            let pieces = model.pieces.count
            model.removeWaitingListing(Self.group)
            #expect(model.waitingListings.map(\.id) == [Self.chair, Self.refusal])
            #expect(queue.items().items.count == 2)
            #expect(model.pieces.count == pieces)
        }

        @Test func withoutServicesAWaitingProductCannotOpen() throws {
            let (model, _) = try model(withServices: false)
            #expect(model.waitingListings.count == 3)
            #expect(!model.canOpenWaitingListing)
            model.openWaitingListing(Self.chair)
            #expect(model.listingSheet == nil)
        }
    }
#endif
