#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A MagicPlan import's furniture as owned pieces in the import mode, and the piece sheet's unconfirmed height
    /// (decisions 576 and 577). Made-up files only.
    @MainActor
    struct StudioImportFurnitureTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func plan(traps: Bool = true) throws -> URL {
            let folder = try temporaryDirectory().appending(path: "export")
            let rooms = [
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ]
            try (traps ? SyntheticMagicPlanExport.withTraps(rooms) : .row(of: rooms)).write(to: folder)
            return folder
        }

        private func importing(traps: Bool = true) async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.importFile(at: try plan(traps: traps))
            return model
        }

        @Test func aMagicPlanImportShowsItsFurniture() async throws {
            let model = try await importing()
            let furniture = try #require(model.importFurniture)
            #expect(furniture.recordID == model.importReview?.record.id)
            #expect(furniture.plan.additions.count == 9)
            #expect(!furniture.isShown)
            model.selectImportFurniture()
            #expect(model.importFurniture?.isShown == true)
            model.selectFoundRoom(1)
            #expect(model.importFurniture?.isShown == false)
            #expect(model.importReview?.selectedRoom == 1)
        }

        @Test func aPlanWithoutFurnitureShowsNoRow() async throws {
            let model = try await importing(traps: false)
            #expect(model.importFurniture == nil)
            model.selectImportFurniture()
            #expect(model.importFurniture == nil)
        }

        @Test func addingTheFurnitureAddsOwnedPiecesAndShowsThemAsInTheCatalog() async throws {
            let model = try await importing()
            let before = model.pieces.count
            model.selectImportFurniture()
            await model.addImportFurniture()
            #expect(model.notice?.message.hasPrefix("Added 9 owned pieces from MagicPlan") == true)
            let imported = model.pieces.filter { $0.magicPlan != nil }
            #expect(imported.count == 9)
            #expect(model.pieces.count == before + 9)
            #expect(imported.allSatisfy { $0.status == .owned && $0.heightUnconfirmed == true })
            let furniture = try #require(model.importFurniture)
            #expect(furniture.isShown)
            #expect(furniture.plan.additions.isEmpty && furniture.plan.alreadyInCatalog == 9)
        }

        /// Another import adds the same furniture after the window read it: the window's add, its plan still listing
        /// nine to add, reaches `addFurniture`'s check inside the catalog's lock and adds nothing (decisions 575 and 579).
        @Test func anAddAfterAnotherImportAddedTheFurnitureAddsNothingTwice() async throws {
            let model = try await importing()
            let before = model.pieces.count
            let stale = try #require(model.importFurniture).plan
            #expect(try model.pieceCatalog.addFurniture(stale).added.count == 9)
            #expect(model.importFurniture?.plan.additions.count == 9)
            model.selectImportFurniture()
            await model.addImportFurniture()
            #expect(model.notice?.message == "Every piece of this furniture is already in the catalog.")
            #expect(model.pieces.count == before + 9)
            #expect(model.importFurniture?.plan.alreadyInCatalog == 9)
        }

        @Test func anUnreadableCatalogIsShownAsAProblemAndNothingIsAdded() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let catalogFile = model.pieceCatalog.catalogURL
            try FileManager.default.createDirectory(
                at: catalogFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not a catalog".utf8).write(to: catalogFile)
            await model.importFile(at: try plan())
            let furniture = try #require(model.importFurniture)
            #expect(furniture.catalogProblem?.hasPrefix("The pieces catalog could not be read") == true)
            #expect(furniture.plan.additions.count == 9)
            model.selectImportFurniture()
            await model.addImportFurniture()
            #expect(try Data(contentsOf: catalogFile) == Data("not a catalog".utf8))
        }

        @Test func thePieceSheetKeepsTheMarkUntilTheHeightIsTypedOrConfirmed() async throws {
            let model = try await importing()
            await model.addImportFurniture()
            let sofa = try #require(model.pieces.first { $0.magicPlan?.type == "sofa" })
            model.openPiece(sofa.id)
            #expect(model.pieceSheet?.form.heightUnconfirmed == true)
            model.updateForm { $0.set(.name, to: "Made-up Hall Sofa") }
            try model.savePiece()
            let renamed = try #require(model.pieces.first { $0.id == sofa.id })
            #expect(renamed.name == "Made-up Hall Sofa" && renamed.heightUnconfirmed == true)
            #expect(renamed.magicPlan == sofa.magicPlan)
            model.openPiece(sofa.id)
            model.updateForm { $0.confirmHeight() }
            try model.savePiece()
            #expect(model.pieces.first { $0.id == sofa.id }?.heightUnconfirmed == nil)
        }
    }
#endif
