#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Which of an import's sheets shrink into its row as they go down (decision 700): a row added, a decision
    /// confirmed, Close and placing set aside do, and the row is highlighted; Stop Importing and a saved piece do not.
    @MainActor
    final class StudioImportShrinkTests {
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

        /// Records each shrink, and whether a sheet was still up when it was asked for.
        private final class RecordingShrinker: ImportSheetShrinking {
            weak var model: StudioModel?
            var shrinks: [(row: UUID, sheetUp: Bool)] = []

            func shrinkSheet(into rowID: UUID, then landed: @escaping @MainActor () -> Void) {
                shrinks.append((rowID, model?.isAnySheetOpen ?? false))
                landed()
            }
        }

        private static let chair = URL(string: "https://shop.example.com/p/made-up-lounge-chair/")!
        private static let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.5)

        private func model(_ script: ListingScript) throws -> (StudioModel, RecordingShrinker) {
            let services = try ScriptedListingServices(
                script: script, fixtures: try FixtureCatalog(), assets: assets,
                catalogURL: directory.appending(path: "catalog"))
            let model = StudioModel(house: house, playbook: nil)
            model.listingServices = services.services
            let shrinker = RecordingShrinker()
            shrinker.model = model
            model.importSheetShrinker = shrinker
            return (model, shrinker)
        }

        private func readyChair() throws -> ListingScript {
            ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json")
        }

        @Test func addingAnAddressShrinksTheAddressSheetIntoTheNewRow() async throws {
            let (model, shrinker) = try model(try readyChair())
            model.openListing()
            let id = try #require(model.readListing(address: Self.chair.absoluteString))
            #expect(shrinker.shrinks.map(\.row) == [id])
            #expect(shrinker.shrinks.first?.sheetUp == true)
            #expect(model.listingAddress == nil)
            #expect(model.highlightedImportRowID == id)
            model.stopListingRow(id)
            await model.waitForListing()
        }

        @Test func closeShrinksAndStopDoesNot() async throws {
            let (model, shrinker) = try model(try readyChair())
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.closeListingSheet()
            #expect(shrinker.shrinks.map(\.row) == [id])
            #expect(shrinker.shrinks.first?.sheetUp == true)
            #expect(model.highlightedImportRowID == id)
            model.openListingRow(id)
            model.cancelListing()
            #expect(shrinker.shrinks.count == 1)
            #expect(model.listingRow(id) == nil)
        }

        @Test func confirmingAGenerationShrinksIntoTheRow() async throws {
            let (model, shrinker) = try model(
                ListingScript(
                    page: "listings/pages/jsonld-product-3dmodel.page.json", withoutPageModels: true,
                    generator: .running, photoStats: [Self.clean]))
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.confirmGeneration()
            #expect(shrinker.shrinks.map(\.row) == [id])
            #expect(shrinker.shrinks.first?.sheetUp == true)
            model.stopListingRow(id)
            await model.waitForListing()
        }

        @Test func placingSetAsideShrinksAndASavedPieceDoesNot() async throws {
            let (model, shrinker) = try model(try readyChair())
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.continueToPlacing()
            // Handing over to the placing step is not a shrink: another sheet comes up.
            #expect(shrinker.shrinks.isEmpty)
            await model.waitForCapture()
            model.cancelCapture()
            #expect(shrinker.shrinks.isEmpty)
            model.dismissPieceSheet()
            #expect(shrinker.shrinks.map(\.row) == [id])
            #expect(shrinker.shrinks.first?.sheetUp == true)
            // Placed again and saved: the row ends, and nothing shrinks.
            model.openListingRow(id)
            model.continueToPlacing()
            await model.waitForCapture()
            model.cancelCapture()
            model.updateForm { form in
                for field in PieceForm.Field.allCases { form.confirm(field) }
            }
            try model.savePiece()
            #expect(model.listingRow(id) == nil)
            #expect(shrinker.shrinks.count == 1)
        }

        @Test func withNoAnimatorTheRowIsHighlightedAtOnceAndLetGo() async throws {
            let (model, _) = try model(try readyChair())
            model.importSheetShrinker = nil
            let id = try #require(model.startListing(url: Self.chair))
            await model.waitForListing()
            model.openListingRow(id)
            model.closeListingSheet()
            #expect(model.highlightedImportRowID == id)
            await model.importHighlightTask?.value
            #expect(model.highlightedImportRowID == nil)
            model.stopListingRow(id)
        }
    }
#endif
