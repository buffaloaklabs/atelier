#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Imports as rows (decisions 610 to 613): several at once in the background, the generation line, one generation
    /// per product, placing and its return, and pending generations resumed at launch. Every service is scripted, so
    /// no test loads a page or generates.
    @MainActor
    final class StudioListingRowsTests {
        private let house: House
        private let directory: URL
        private let assets: ScriptedListingServices.Assets

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            assets = try ListingScriptAssets.write(into: directory.appending(path: "assets"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private static let chair = URL(string: "https://shop.example.com/p/made-up-lounge-chair/")!
        private static let table = URL(string: "https://shop.example.com/p/made-up-side-table/")!
        private static let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)

        private func scripted(_ script: ListingScript, catalog: String = "catalog") throws -> ScriptedListingServices {
            try ScriptedListingServices(
                script: script, fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: catalog))
        }

        private func chairGenerating(_ generator: ListingScript.Generator = .running, catalog: String = "catalog")
            throws -> ScriptedListingServices
        {
            try scripted(
                ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: true,
                    generator: generator, photoStats: [Self.clean]), catalog: catalog)
        }

        private func tableGenerating() throws -> ScriptedListingServices {
            try scripted(
                ListingScript(
                    page: "listings/pages/microdata-gtin.page.json", withoutPageModels: true, generator: .running,
                    photoStats: [Self.clean]), catalog: "table-catalog")
        }

        private func status(_ model: StudioModel, _ id: UUID) -> ImportRowStatus? {
            model.listingRow(id).map(model.importStatus)
        }

        private func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("the condition never held")
        }

        /// Confirms row `id`'s preselected photo, as the sheet's Generate button would.
        private func confirm(_ model: StudioModel, _ id: UUID) {
            model.openListingRow(id)
            model.confirmGeneration()
        }

        @Test func rowsRunAtOnceWithNoSheetUp() async throws {
            let hanging = try scripted(ListingScript(page: nil, pageFailure: .hangs))
            let page = try scripted(ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = page.services
            let reading = try #require(
                model.startListing(
                    url: URL(string: "https://shop.example.com/p/made-up-lamp/")!, services: hanging.services))
            let ready = try #require(model.startListing(url: Self.chair))
            #expect(!model.isAnySheetOpen && model.canAddFromProductPage)
            await model.waitForListing(ready)
            #expect(status(model, ready) == .needsYou(.readyToPlace))
            #expect(status(model, reading) == .working("Reading the page…"))
            // Newest first, named for the product once its page is read.
            #expect(model.importItems.map(\.rowID) == [ready, reading])
            #expect(model.importItems.first?.name == "Made-Up Lounge Chair")
            model.stopListingRow(reading)
            await model.waitForListing()
            #expect(model.listingRows.map(\.id) == [ready])
        }

        @Test func generationsBeyondTheLineWaitAndStartInOrder() async throws {
            let chair = try chairGenerating()
            let table = try tableGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            model.generationLine = GenerationLine(limit: 1)
            let first = try #require(model.startListing(url: Self.chair))
            let second = try #require(model.startListing(url: Self.table, services: table.services))
            await model.waitForListing()
            #expect(status(model, first) == .needsYou(.choosePhoto))
            #expect(status(model, second) == .needsYou(.choosePhoto))
            confirm(model, first)
            #expect(model.listingSheet == nil)
            try await waitFor { if case .generating = self.status(model, first) { true } else { false } }
            confirm(model, second)
            try await waitFor { model.generationLine.waiting == [second] }
            #expect(status(model, second) == .waitingToGenerate)
            #expect(table.generator?.submitCount == 0)
            // The first stops; the second takes its place.
            model.stopListingRow(first)
            try await waitFor { if case .generating = self.status(model, second) { true } else { false } }
            try await waitFor { table.generator?.submitCount == 1 }
            #expect(model.listingRow(first) == nil)
            #expect(model.notice?.message.contains("within 7 days") == true)
            model.stopListingRow(second)
            await model.waitForListing()
        }

        @Test func aSecondRowOfOneProductWaitsAndNeverPaysTwice() async throws {
            let chair = try chairGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            let first = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            confirm(model, first)
            try await waitFor { chair.generator?.submitCount == 1 }
            let second = try #require(model.startListing(url: Self.chair))
            try await waitFor { self.status(model, second) == .working("Waiting for another import of this product…") }
            // The first stops waiting; its generation stays pending, and the second downloads it rather than pay.
            model.stopListingRow(first)
            try await waitFor { if case .generating = self.status(model, second) { true } else { false } }
            #expect(chair.generator?.submitCount == 1)
            model.stopListingRow(second)
            await model.waitForListing()
        }

        @Test func cancelingPlacingMakesTheRowReadyAgain() async throws {
            let page = try scripted(ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = page.services
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            let folder = try #require(model.listingRow(id)?.workFolder)
            model.openListingRow(id)
            model.continueToPlacing()
            #expect(status(model, id) == .placing)
            await model.waitForCapture()
            model.cancelCapture()
            #expect(model.pieceSheet?.listingRowID == id)
            #expect(status(model, id) == .placing)
            model.dismissPieceSheet()
            #expect(status(model, id) == .needsYou(.readyToPlace))
            let again = try #require(model.listingRow(id)?.workFolder)
            #expect(again != folder && FileManager.default.fileExists(atPath: again.path))
            // And it places again.
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForCapture()
            guard case .placing? = model.captureSheet?.phase else {
                Issue.record("expected the placing step again")
                return
            }
            model.cancelCapture()
            model.dismissPieceSheet()
        }

        /// A generation paid for and not downloaded comes back at launch as a row that downloads it, paying nothing
        /// (decision 613).
        @Test func aPendingGenerationResumesAtLaunch() async throws {
            let running = try chairGenerating(.running, catalog: "shared")
            let before = StudioModel(house: house, playbook: nil)
            before.listingServices = running.services
            let id = try #require(before.startListing(url: Self.chair))
            await before.waitForListing()
            confirm(before, id)
            try await waitFor { running.generator?.submitCount == 1 }
            // The app quits mid-generation: the task ends, the record stays.
            before.listingTasks[id]?.cancel()
            await before.waitForListing()
            let catalog = LocalProductCatalog(url: directory.appending(path: "shared"))
            #expect(catalog.pendingGenerations(now: Date()).count == 1)

            let done = try chairGenerating(.done, catalog: "shared")
            let after = StudioModel(house: house, playbook: nil)
            after.listingServices = done.services
            after.resumePendingGenerations()
            let row = try #require(after.listingRows.first)
            #expect(row.name == "Made-Up Lounge Chair")
            await after.waitForListing()
            #expect(status(after, row.id) == .needsYou(.readyToPlace))
            #expect(done.generator?.submitCount == 0 && done.generator?.waitCount == 1)
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
            // Resuming again finds nothing more to do.
            after.resumePendingGenerations()
            #expect(after.listingRows.count == 1)
        }

        @Test func rowsSayTheirStateInWords() async throws {
            let blocked = try scripted(ListingScript(page: nil, pageFailure: .blocked))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = blocked.services
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            guard case .failed(let hint, let reason)? = status(model, id) else {
                Issue.record("expected a failure")
                return
            }
            #expect(hint == "No product found on the page")
            #expect(reason.contains("shop.example.com"))
            let item = try #require(model.importItems.first)
            #expect(
                ImportRowText.accessibilityLabel(name: item.name, status: item.status, detail: nil)
                    == "shop.example.com, Failed, No product found on the page")
        }
    }
#endif
