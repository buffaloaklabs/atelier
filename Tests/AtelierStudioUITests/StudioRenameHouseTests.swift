#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Rename House: the sheet's state, the write and the window's title (decision 417).
    @MainActor
    struct StudioRenameHouseTests {
        @Test func renamingWritesTheHouseAndRetitlesTheWindow() async throws {
            let house = try smallFixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            let before = model.houseName
            model.openRenameHouse()
            #expect(model.houseRename == before)
            #expect(!model.canRenameHouse)
            #expect(await model.renameHouse(to: "  Elm Street  "))
            #expect(model.houseRename == nil)
            #expect(model.houseName == "Elm Street")
            #expect(try house.manifest().name == "Elm Street")
            #expect(model.windowTitle == "Elm Street")
        }

        @Test func anEmptyNameKeepsTheSheetUp() async throws {
            let house = try smallFixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            let before = model.houseName
            model.openRenameHouse()
            #expect(!RenameHouseSheet.canRename("   "))
            #expect(await !model.renameHouse(to: "   "))
            #expect(model.houseRename == before)
            #expect(model.houseName == before)
            #expect(model.houseRenameError == HouseError.emptyName.description)
            #expect(try house.manifest().name == before)
            model.dismissRenameHouse()
            #expect(model.houseRename == nil)
            #expect(model.houseRenameError == nil)
        }

        /// A rename never overlaps another write in the window that reaches the house (decision 418).
        @Test func renameWaitsForAnotherHouseWrite() async throws {
            let house = try smallFixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            let before = model.houseName
            model.isAnswering = true
            #expect(!model.canRenameHouse)
            #expect(await !model.renameHouse(to: "Elm Street"))
            #expect(try house.manifest().name == before)
            model.isAnswering = false
            model.isReadingImport = true
            #expect(!model.canRenameHouse)
            model.isReadingImport = false
            model.isRenamingHouse = true
            #expect(!model.canRenameHouse)
            #expect(await !model.renameHouse(to: "Elm Street"))
            model.isRenamingHouse = false
            #expect(model.canRenameHouse)
        }

        /// A second Return while the rename writes returns quietly: the sheet shows no refusal before the first write
        /// closes it (the blueprint review's N1; decision 473). Another write under way still says why.
        @Test func aSecondReturnDuringTheRenameSaysNothing() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.openRenameHouse()
            model.isRenamingHouse = true
            #expect(await !model.renameHouse(to: "Elm Street"))
            #expect(model.houseRenameError == nil)
            model.isRenamingHouse = false
            model.isAnswering = true
            #expect(await !model.renameHouse(to: "Elm Street"))
            #expect(model.houseRenameError != nil)
        }

        /// Rename House says why it is off in the import mode, and nothing otherwise (the blueprint review's N2).
        @Test func renameHouseSaysWhyItIsOffInTheImportMode() throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            #expect(model.renameHouseUnavailableReason == nil)
            model.mode = .importing
            #expect(!model.canRenameHouse)
            #expect(model.renameHouseUnavailableReason == StudioModel.renameHouseInImportReason)
        }

        @Test func renameWaitsForOtherSheets() throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            #expect(model.canRenameHouse)
            model.showsModelCalls = true
            #expect(!model.canRenameHouse)
            model.showsModelCalls = false
            model.pendingVariantDeletion = "good"
            #expect(!model.canRenameHouse)
            model.pendingVariantDeletion = nil
            #expect(model.canRenameHouse)
            model.showsModelCalls = true
            model.openRenameHouse()
            #expect(model.houseRename == nil)
        }
    }
#endif
