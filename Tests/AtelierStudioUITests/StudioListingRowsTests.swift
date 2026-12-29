#if os(macOS)
    import AtelierCore
    import Foundation
    import Observation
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

        /// The quit cancels the generation that runs, and starts none of those behind it: nothing more is reserved or
        /// submitted (decisions 611 and 1341).
        @Test func quittingStartsNoWaitingGeneration() async throws {
            let chair = try chairGenerating()
            let table = try tableGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            model.generationLine = GenerationLine(limit: 1)
            let first = try #require(model.startListing(url: Self.chair))
            let second = try #require(model.startListing(url: Self.table, services: table.services))
            await model.waitForListing()
            confirm(model, first)
            try await waitFor { chair.generator?.submitCount == 1 }
            confirm(model, second)
            try await waitFor { model.generationLine.waiting == [second] }
            await model.stopEverything(endChildProcesses: {})
            // One that did start would be a task of its own, which the stop does not wait for.
            try await Task.sleep(for: .milliseconds(200))
            #expect(chair.generator?.submitCount == 1 && chair.spending.reservations == 1)
            #expect(table.generator?.submitCount == 0 && table.spending.reservations == 0)
        }

        /// Once a quit has begun, no page is read, whose description a model would read (decision 1505).
        @Test func quittingStartsNoImport() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = try chairGenerating().services
            await model.stopEverything(endChildProcesses: {})
            #expect(model.startListing(url: Self.chair) == nil)
            #expect(model.listingRows.isEmpty)
        }

        /// The same while a request to the designer is being read: the question names the charge first, the request is
        /// stopped too, and the generation in line never starts (decisions 1214 and 1341).
        @Test func quittingWhileARequestIsReadStartsNoWaitingGeneration() async throws {
            let chair = try chairGenerating()
            let table = try tableGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            model.generationLine = GenerationLine(limit: 1)
            let first = try #require(model.startListing(url: Self.chair))
            let second = try #require(model.startListing(url: Self.table, services: table.services))
            await model.waitForListing()
            let asking = Task<Void, Never> { try? await Task.sleep(for: .seconds(600)) }
            model.askTask = asking
            #expect(model.quitQuestion == "A request to the designer is being read. Stop it and quit?")
            confirm(model, first)
            try await waitFor { chair.generator?.submitCount == 1 }
            confirm(model, second)
            try await waitFor { model.generationLine.waiting == [second] }
            #expect(model.quitQuestion?.hasPrefix("A model is being generated.") == true)
            await model.stopEverything(endChildProcesses: {})
            #expect(asking.isCancelled)
            try await Task.sleep(for: .milliseconds(200))
            #expect(chair.generator?.submitCount == 1 && chair.spending.reservations == 1)
            #expect(table.generator?.submitCount == 0 && table.spending.reservations == 0)
        }

        /// A confirmation caught by the quit before it reached the line, or just after it took a place, reserves and
        /// submits nothing.
        @Test(arguments: [false, true])
        func quittingStopsAConfirmationMidway(tookAPlace: Bool) async throws {
            let chair = try chairGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            confirm(model, id)
            if tookAPlace {
                // The confirmation's task takes the place, marks the row as generating and starts another task. The quit
                // is queued as the row changes, so it runs before that task: a test polling for the change with
                // `Task.yield()` goes through the global pool, and on an idle main actor runs after it (decision 1452).
                var quit: Task<Void, Never>?
                withObservationTracking {
                    _ = model.listingRow(id)
                } onChange: {
                    MainActor.assumeIsolated {
                        quit = Task {
                            #expect(model.generationLine.running == [id])
                            #expect(chair.spending.reservations == 0)
                            await model.stopEverything(endChildProcesses: {})
                        }
                    }
                }
                try await waitFor { quit != nil }
                await quit?.value
            } else {
                #expect(chair.spending.reservations == 0)
                await model.stopEverything(endChildProcesses: {})
            }
            try await Task.sleep(for: .milliseconds(200))
            #expect(chair.generator?.submitCount == 0 && chair.spending.reservations == 0)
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
            try await waitFor { self.status(model, second) == .working("Waiting for other work on this product…") }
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

        /// Leaves a pending generation of the chair in catalog `catalog`, as a quit mid-generation does.
        private func leavePending(catalog: String) async throws {
            let running = try chairGenerating(.running, catalog: catalog)
            let before = StudioModel(house: house, playbook: nil)
            before.listingServices = running.services
            let id = try #require(before.startListing(url: Self.chair))
            await before.waitForListing()
            confirm(before, id)
            try await waitFor { running.generator?.submitCount == 1 }
            // The app quits mid-generation: the task ends, the record stays.
            before.listingTasks[id]?.cancel()
            await before.waitForListing()
            #expect(
                LocalProductCatalog(url: directory.appending(path: catalog)).pendingGenerations(now: Date()).count == 1)
        }

        /// A generation paid for and not downloaded comes back at launch as a row that downloads it, paying nothing
        /// (decision 613).
        @Test func aPendingGenerationResumesAtLaunch() async throws {
            try await leavePending(catalog: "shared")
            let catalog = LocalProductCatalog(url: directory.appending(path: "shared"))
            let done = try chairGenerating(.done, catalog: "shared")
            let after = StudioModel(house: house, playbook: nil)
            after.listingServices = done.services
            after.resumePendingGenerations()
            // Resumed again while the record is still pending: the row holding the product is not added twice.
            #expect(catalog.pendingGenerations(now: Date()).count == 1)
            after.resumePendingGenerations()
            #expect(after.listingRows.count == 1)
            let row = try #require(after.listingRows.first)
            #expect(row.name == "Made-Up Lounge Chair")
            await after.waitForListing()
            #expect(status(after, row.id) == .needsYou(.readyToPlace))
            #expect(done.generator?.submitCount == 0 && done.generator?.waitCount == 1)
            #expect(catalog.pendingGenerations(now: Date()).isEmpty)
        }

        /// A pending generation that ended without a model is settled once, at nothing, by the job; the launch's row
        /// says it is gone and ends, never asking to discard it (decision 640).
        @Test func anEndedGenerationAtLaunchEndsItsRow() async throws {
            try await leavePending(catalog: "ended")
            let failing = try chairGenerating(.failing, catalog: "ended")
            let after = StudioModel(house: house, playbook: nil)
            after.listingServices = failing.services
            after.resumePendingGenerations()
            #expect(after.listingRows.count == 1)
            await after.waitForListing()
            #expect(after.listingRows.isEmpty)
            #expect(after.notice?.message.contains("is gone") == true)
            #expect(failing.spending.settled.map(\.amount) == [0])
            #expect(
                LocalProductCatalog(url: directory.appending(path: "ended")).pendingGenerations(now: Date()).isEmpty)
        }

        /// ✕ on a row downloading an earlier generation ends it; the pending record stays (decision 641).
        @Test func stoppingADownloadOfAnEarlierGenerationEndsTheRow() async throws {
            try await leavePending(catalog: "stop")
            let running = try chairGenerating(.running, catalog: "stop")
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = running.services
            let id = try #require(model.startListing(url: Self.chair))
            try await waitFor { if case .generating = self.status(model, id) { true } else { false } }
            #expect(running.generator?.submitCount == 0)
            model.stopListingRow(id)
            await model.waitForListing()
            #expect(model.listingRow(id) == nil)
            #expect(
                LocalProductCatalog(url: directory.appending(path: "stop")).pendingGenerations(now: Date()).count == 1)
            #expect(running.spending.settled.isEmpty)
        }

        /// Two offers of one product confirmed back to back: one generation, the other row waits for it (decision 642).
        @Test func twoOffersOfOneProductConfirmedTogetherPayOnce() async throws {
            let chair = try chairGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            let first = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            #expect(status(model, first) == .needsYou(.choosePhoto))
            let second = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            #expect(status(model, second) == .needsYou(.choosePhoto))
            confirm(model, first)
            confirm(model, second)
            try await waitFor { chair.generator?.submitCount == 1 }
            #expect(status(model, second) == .working("Waiting for other work on this product…"))
            try await Task.sleep(for: .milliseconds(100))
            #expect(chair.generator?.submitCount == 1)
            model.stopListingRow(first)
            model.stopListingRow(second)
            await model.waitForListing()
        }

        /// An offer still open when another row's generation of the product has finished finds that model when it is
        /// confirmed, and pays nothing (decision 1900).
        @Test func anOfferConfirmedAfterTheModelWasMadePaysNothing() async throws {
            let chair = try chairGenerating(.done)
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            let first = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            let second = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            #expect(status(model, second) == .needsYou(.choosePhoto))
            confirm(model, first)
            await model.waitForListing()
            #expect(status(model, first) == .needsYou(.readyToPlace))
            confirm(model, second)
            await model.waitForListing()
            #expect(chair.generator?.submitCount == 1)
            #expect(chair.spending.reservations == 1)
            #expect(status(model, second) == .needsYou(.readyToPlace))
            #expect(model.listingRow(second)?.entry?.id == model.listingRow(first)?.entry?.id)
        }

        /// A row whose generation is refused because one of the product is pending gives up its place in line before
        /// it downloads that one, so the next row starts (decision 643).
        @Test func aRowRefusedForAPendingGenerationLeavesTheLine() async throws {
            try await leavePending(catalog: "line")
            let pending = directory.appending(path: "line/pending")
            let aside = directory.appending(path: "line-aside")
            try FileManager.default.moveItem(at: pending, to: aside)
            let chair = try chairGenerating(.running, catalog: "line")
            let table = try tableGenerating()
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = chair.services
            model.generationLine = GenerationLine(limit: 1)
            let first = try #require(model.startListing(url: Self.chair))
            let second = try #require(model.startListing(url: Self.table, services: table.services))
            await model.waitForListing()
            #expect(status(model, first) == .needsYou(.choosePhoto))
            // The earlier generation shows up after the offer was made.
            try FileManager.default.moveItem(at: aside, to: pending)
            confirm(model, second)
            try await waitFor { if case .generating = self.status(model, second) { true } else { false } }
            model.stopListingRow(second)
            await model.waitForListing()
            confirm(model, first)
            // The first downloads the earlier generation, paying nothing, and its place in line is free.
            try await waitFor { chair.generator?.waitCount == 1 }
            #expect(chair.generator?.submitCount == 0)
            #expect(model.generationLine.running.isEmpty)
            model.stopListingRow(first)
            await model.waitForListing()
        }

        /// Canceling the placing step moves the row's job, with the page it read, to the row's new folder (decision 644).
        @Test func placingEndedMovesTheJobToTheNewFolder() async throws {
            let page = try scripted(ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = page.services
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            let job = try #require(model.listingJobs[id])
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForCapture()
            model.cancelCapture()
            model.dismissPieceSheet()
            #expect(model.listingJobs[id] === job)
            let folder = try #require(model.listingRow(id)?.workFolder)
            #expect(await job.currentWorkFolder == folder)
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
            #expect(hint == "The site refused the page")
            #expect(reason.contains("shop.example.com"))
            let item = try #require(model.importItems.first)
            #expect(
                ImportRowText.accessibilityLabel(name: item.name, status: item.status, detail: nil)
                    == "shop.example.com, Failed, The site refused the page")
        }
    }
#endif
