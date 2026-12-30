#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Synchronization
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

        /// Where each queue file was read: on the main thread or not.
        final class Reads: Sendable {
            let onMain = Mutex<[Bool]>([])
        }

        /// A model over scripted services and a queue whose inbox holds the three made-up pages, its list read; with
        /// `reads`, every queue file read is recorded.
        private func model(withServices: Bool = true, reads: Reads? = nil) async throws -> (StudioModel, ListingQueue) {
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
            if let reads {
                model.startWaitingListings(
                    store: WaitingListingStore(queue: queue) { file in
                        reads.onMain.withLock { $0.append(pthread_main_np() != 0) }
                        return ListingQueue.read(file)
                    })
            } else {
                model.startWaitingListings(queue: queue)
            }
            await model.waitForWaitingListings()
            return (model, queue)
        }

        @Test func theSidebarCountsWhatTheInboxHeld() async throws {
            let (model, queue) = try await model()
            #expect(model.waitingListings.map(\.id) == [Self.group, Self.chair, Self.refusal])
            #expect(try FileManager.default.contentsOfDirectory(atPath: queue.inbox!.path).isEmpty)
            #expect(model.notice == nil)
            #expect(WaitingListingsSection.title(count: model.waitingListings.count) == "Waiting to import (3)")
        }

        @Test func openingAWaitingProductReadsItsSnapshot() async throws {
            let (model, _) = try await model()
            #expect(model.canOpenWaitingListing)
            // A click starts it as a row, with no sheet up (decision 610).
            let id = try #require(model.openWaitingListing(Self.chair))
            #expect(model.listingSheet == nil)
            let opened = try #require(model.listingRow(id))
            #expect(opened.phase == .reading)
            #expect(opened.queuedID == Self.chair)
            #expect(opened.url?.absoluteString == "https://shop.example.com/p/made-up-lounge-chair/?color=oak")
            #expect(model.importItems.first { $0.waiting?.id == Self.chair }?.rowID == id)
            #expect(model.importItems.count == 3)
            // Starting it again changes nothing.
            #expect(model.openWaitingListing(Self.chair) == id)
            await model.waitForListing()
            model.openListingRow(id)
            let sheet = try #require(model.listingSheet)
            guard case .review(let review, _) = sheet.phase else {
                Issue.record("expected the review, got \(sheet.phase)")
                return
            }
            #expect(review.listing.name == "Made-Up Lounge Chair")
            #expect(model.waitingListings.contains { $0.id == Self.chair })
        }

        @Test func aWaitingBlockPageFailsAndStays() async throws {
            let (model, _) = try await model()
            let id = try #require(model.openWaitingListing(Self.refusal))
            await model.waitForListing()
            model.openListingRow(id)
            guard case .failed(_, let text)? = model.listingSheet?.phase else {
                Issue.record("expected the failed step, got \(String(describing: model.listingSheet?.phase))")
                return
            }
            #expect(text.contains("refused to show the page"))
            #expect(text.contains(ListingJob.refusedCapturedHint))
            #expect(text.contains(ListingFailure.fallback))
            model.closeListingSheet()
            #expect(model.waitingListings.count == 3)
        }

        @Test func savingThePieceRemovesTheWaitingProduct() async throws {
            let (model, queue) = try await model()
            let id = try #require(model.openWaitingListing(Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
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
            await model.waitForWaitingListings()
            #expect(!model.waitingListings.contains { $0.id == Self.chair })
            #expect(!queue.items().items.contains { $0.id == Self.chair })
            #expect(model.waitingListings.count == 2)
        }

        @Test func cancelingKeepsTheWaitingProduct() async throws {
            let (model, _) = try await model()
            let id = try #require(model.openWaitingListing(Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.cancelListing()
            #expect(model.listingSheet == nil && model.listingRows.isEmpty)
            #expect(model.waitingListings.count == 3)
            // It is waiting again.
            #expect(model.importItems.first { $0.waiting?.id == Self.chair }?.status == .waiting)
        }

        @Test func removeTakesItOutWithoutImporting() async throws {
            let (model, queue) = try await model()
            let pieces = model.pieces.count
            model.removeWaitingListing(Self.group)
            #expect(model.waitingListings.map(\.id) == [Self.chair, Self.refusal])
            await model.waitForWaitingListings()
            #expect(queue.items().items.count == 2)
            #expect(model.pieces.count == pieces)
        }

        @Test func withoutServicesAWaitingProductCannotOpen() async throws {
            let (model, _) = try await model(withServices: false)
            #expect(model.waitingListings.count == 3)
            #expect(!model.canOpenWaitingListing)
            model.openWaitingListing(Self.chair)
            #expect(model.listingSheet == nil)
        }

        /// The reading runs off the main thread, and a refresh with nothing new, such as the watcher's event for the
        /// app's own deletes from the inbox, reads no file and publishes nothing (decision 509).
        @Test func refreshingReadsNoPageOnTheMainThread() async throws {
            // The probe tells the main thread apart: this test runs on it.
            #expect(pthread_main_np() != 0)
            let reads = Reads()
            let (model, _) = try await model(reads: reads)
            let first = reads.onMain.withLock { $0 }
            #expect(first.count == 3)
            #expect(!first.contains(true))
            let listed = model.waitingListings
            model.refreshWaitingListings()
            model.refreshWaitingListings()
            await model.waitForWaitingListings()
            #expect(reads.onMain.withLock { $0.count } == 3)
            #expect(model.waitingListings == listed)
        }

        /// Opening reads the page from its file off the main thread too.
        @Test func openingReadsThePageOffTheMainThread() async throws {
            let reads = Reads()
            let (model, _) = try await model(reads: reads)
            model.openWaitingListing(Self.chair)
            await model.waitForListing()
            let all = reads.onMain.withLock { $0 }
            #expect(all.count == 4)
            #expect(!all.contains(true))
        }

        /// A file that does not read is noticed once, listed as one unreadable file, and removed from the sidebar's row
        /// (decision 510).
        @Test func anUnreadableFileIsNoticedOnceAndRemovable() async throws {
            let inbox = directory.appending(path: "inbox")
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            try Data("{".utf8).write(to: inbox.appending(path: "bad.json"))
            let (model, queue) = try await model()
            #expect(model.notice?.message.contains("bad.json") == true)
            #expect(model.unreadableWaitingCount == 1)
            model.notice = nil
            model.refreshWaitingListings()
            await model.waitForWaitingListings()
            #expect(model.notice == nil)
            model.removeUnreadableWaitingFiles()
            await model.waitForWaitingListings()
            #expect(model.unreadableWaitingCount == 0)
            #expect(queue.unreadableFiles().isEmpty)
            #expect(model.waitingListings.count == 3)
        }

        /// A watcher that cannot start says so, and the list is still read (decision 513).
        @Test func aWatcherThatCannotStartSaysSo() async throws {
            let blocker = directory.appending(path: "blocker")
            try Data().write(to: blocker)
            let model = StudioModel(house: house, playbook: nil)
            model.startWaitingListings(
                queue: ListingQueue(
                    inbox: blocker.appending(path: "inbox"),
                    queue: ListingQueue.queueURL(catalog: directory.appending(path: "data-catalog"))))
            await model.waitForWaitingListings()
            #expect(model.notice?.message.contains("cannot watch for products sent from Safari") == true)
            #expect(model.inboxWatcher == nil)
        }

        /// A refresh queued before a removal and published after it does not bring the removed row back.
        @Test func aRemovedRowDoesNotComeBack() async throws {
            let (model, _) = try await model()
            model.refreshWaitingListings()
            let refresh = model.waitingWork
            model.removeWaitingListing(Self.group)
            await refresh?.value
            #expect(!model.waitingListings.contains { $0.id == Self.group })
            await model.waitForWaitingListings()
            #expect(model.waitingListings.map(\.id) == [Self.chair, Self.refusal])
        }

        /// A row's tooltip holds the whole name, since the row cuts it at the end (decision 515).
        @Test func theTooltipHoldsTheWholeName() async throws {
            let (model, _) = try await model()
            let chair = try #require(model.waitingListings.first { $0.id == Self.chair })
            #expect(
                WaitingListingsSection.help(name: chair.name, open: "Double-click to import")
                    == "Made-Up Lounge Chair\nDouble-click to import")
        }
    }
#endif
