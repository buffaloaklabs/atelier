#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A deleted layout brought back, by the notice's Undo and by Restore a Deleted Layout… (decisions 2093 to 2095),
    /// over temporary houses and a stand-in Trash.
    @MainActor
    struct StudioRestoreLayoutTests {
        private let house: House
        private let trashFolder: URL
        private let store: ProjectStore
        private let model: StudioModel

        init() async throws {
            house = try smallFixtureHouse()
            trashFolder = house.url.deletingLastPathComponent().appending(path: "Trash")
            store = try house.store(forRoom: "living-rect")
            try store.renameVariant("no-lamps", to: "Movie night")
            model = StudioModel(house: house, playbook: nil)
            model.roomTrash = StandInTrash(folder: trashFolder)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
        }

        private var names: [String] { get throws { try store.manifest().variants.map(\.name) } }

        /// Finder's Put Back, and the app coming to the front.
        private func putBack(_ name: String = "no-lamps.json") async throws {
            try FileManager.default.moveItem(
                at: trashFolder.appending(path: name), to: store.url.appending(path: "designs/\(name)"))
            model.refreshUnlistedLayouts()
            await model.waitForUnlistedLayouts()
        }

        @Test func aDeletionOffersUndoWhichBringsTheLayoutBack() async throws {
            let layout = try store.layout(variant: "no-lamps")
            await model.deleteVariant("no-lamps")
            #expect(FileManager.default.fileExists(atPath: trashFolder.appending(path: "no-lamps.json").path))
            #expect(model.notice?.message == "“Movie night” was moved to the Trash as no-lamps.json.")
            #expect(try !names.contains("no-lamps") && !model.variants.contains { $0.id == "no-lamps" })
            await model.undoLayoutDeletion(try #require(model.notice?.undoes))
            #expect(model.notice == nil)
            #expect(try names.last == "no-lamps" && store.layout(variant: "no-lamps") == layout)
            #expect(model.activeVariant == "no-lamps" && model.layoutName("no-lamps") == "Movie night")
            #expect(model.session?.layout == layout)
            #expect(!FileManager.default.fileExists(atPath: trashFolder.appending(path: "no-lamps.json").path))
        }

        /// A layout whose file is gone already is only taken off the list, with nothing to undo.
        @Test func aLayoutWithNoFileOffersNoUndo() async throws {
            try FileManager.default.removeItem(at: store.url.appending(path: "designs/no-lamps.json"))
            await model.deleteVariant("no-lamps")
            #expect(try !names.contains("no-lamps"))
            #expect(model.notice?.undoes == nil && model.notice?.message.contains("already gone") == true)
        }

        /// The owner opened another room before clicking Undo: the layout goes back to its own.
        @Test func undoWorksFromAnotherRoom() async throws {
            await model.deleteVariant("no-lamps")
            let deletion = try #require(model.notice?.undoes)
            model.selectRoom("office-small")
            await model.waitForVariants()
            await model.undoLayoutDeletion(deletion)
            #expect(try names.contains("no-lamps"))
            #expect(model.selectedRoom == "office-small" && !model.variants.contains { $0.id == "no-lamps" })
        }

        @Test func aRefusingTrashKeepsTheLayout() async throws {
            let before = try names
            model.roomTrash = StandInTrash(folder: trashFolder, refusal: "The volume has no Trash.")
            await model.deleteVariant("no-lamps")
            #expect(try names == before && store.layout(variant: "no-lamps").items.isEmpty == false)
            #expect(model.variants.contains { $0.id == "no-lamps" })
            #expect(model.notice?.message.contains("“Movie night” could not be moved to the Trash") == true)
            model.roomTrash = nil
            await model.deleteVariant("no-lamps")
            #expect(try names == before && model.notice?.message == StudioModel.noLayoutTrashMessage)
        }

        @Test func aFilePutBackIsOfferedAndRestored() async throws {
            #expect(!model.canRestoreLayout)
            await model.deleteVariant("no-lamps")
            await model.waitForUnlistedLayouts()
            #expect(!model.canRestoreLayout)
            try await putBack()
            #expect(model.canRestoreLayout)
            #expect(model.unlistedLayouts.layouts.map(\.info.displayName) == ["Movie night"])
            model.openRestoreLayout()
            #expect(model.layoutRestore?.selection == "designs/no-lamps.json" && model.isSheetUp())
            #expect(!model.canAddLayout)
            #expect(await model.restoreLayout())
            await model.waitForUnlistedLayouts()
            #expect(model.layoutRestore == nil && !model.canRestoreLayout && !model.isSheetUp())
            #expect(model.activeVariant == "no-lamps" && model.layoutName("no-lamps") == "Movie night")
            #expect(try names.last == "no-lamps")
        }

        /// The room is read for them when it opens too.
        @Test func aRoomOpenedOffersWhatItsFolderHolds() async throws {
            await model.deleteVariant("no-lamps")
            model.selectRoom("office-small")
            try FileManager.default.moveItem(
                at: trashFolder.appending(path: "no-lamps.json"), to: store.url.appending(path: "designs/no-lamps.json")
            )
            await model.waitForUnlistedLayouts()
            #expect(model.unlistedLayouts == UnlistedLayouts())
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.waitForUnlistedLayouts()
            #expect(model.canRestoreLayout)
        }

        /// Another Mac restored it, or its file went, with the sheet up: it stays with the reason, and nothing is written.
        @Test func aFileThatIsGoneKeepsTheSheet() async throws {
            await model.deleteVariant("no-lamps")
            try await putBack()
            model.openRestoreLayout()
            try FileManager.default.removeItem(at: store.url.appending(path: "designs/no-lamps.json"))
            let manifest = try store.manifest()
            #expect(await !model.restoreLayout())
            #expect(model.layoutRestore?.error != nil && model.layoutRestore?.isSaving == false)
            await model.waitForUnlistedLayouts()
            #expect(model.unlistedLayouts == UnlistedLayouts())
            #expect(try store.manifest() == manifest)
        }

        /// An Undo that fails says so, keeps its button, and works once the folder can be written.
        @Test func anUndoThatFailsCanBeTriedAgain() async throws {
            await model.deleteVariant("no-lamps")
            let deletion = try #require(model.notice?.undoes)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.url.path)
            await model.undoLayoutDeletion(deletion)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.url.path)
            #expect(model.notice?.message.hasPrefix("“Movie night” was not brought back.") == true)
            #expect(try !names.contains("no-lamps"))
            await model.undoLayoutDeletion(try #require(model.notice?.undoes))
            #expect(try names.contains("no-lamps") && model.activeVariant == "no-lamps")
        }

        /// While the house is being moved nothing is written into it (decision 1935).
        @Test func nothingIsRestoredWhileTheHouseMoves() async throws {
            await model.deleteVariant("no-lamps")
            let deletion = try #require(model.notice?.undoes)
            let manifest = try store.manifest()
            model.isMovingHouse = true
            await model.undoLayoutDeletion(deletion)
            #expect(try store.manifest() == manifest)
        }

        /// The pins and budgets of a deleted layout are forgotten, and stay so; its stars come back.
        @Test func aRunsResultBroughtBackIsNotDisliked() async throws {
            let log = StandInTasteLog()
            model.taste = log
            let ended = Date().addingTimeInterval(-3600)
            try DesignRunLibrary(house: house).save(
                DesignRunRecord(
                    id: "made-up-run", kind: .design, room: "living-rect",
                    brief: DesignBrief(
                        text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
                    model: "made-up:model", path: .intent, profileIDs: [nil], startedAt: ended, endedAt: ended,
                    attempts: [.init(attempt: 0, profileID: nil, ending: .saved, variant: "no-lamps")]))
            await model.deleteVariant("no-lamps")
            await model.waitForTasteWrites()
            #expect(TasteEvidence.counts(from: log.appended) == TasteCounts(rated: 0, kept: 0, discarded: 1))
            await model.undoLayoutDeletion(try #require(model.notice?.undoes))
            await model.waitForTasteWrites()
            #expect(TasteEvidence.counts(from: log.appended) == TasteCounts(rated: 0, kept: 1, discarded: 0))
            // Deleted again, it is again one the owner turned down.
            model.selectVariant("good")
            await model.deleteVariant("no-lamps")
            await model.waitForTasteWrites()
            #expect(TasteEvidence.counts(from: log.appended) == TasteCounts(rated: 0, kept: 0, discarded: 1))
        }

        @Test func theWordsSayWhereItGoesAndHowToGetItBack() {
            #expect(LayoutDeletionText.note.contains("moves to the Trash"))
            #expect(LayoutDeletionText.note.contains("Undo"))
            #expect(LayoutDeletionText.note.contains(LayoutDeletionText.restoreCommand))
            #expect(!LayoutDeletionText.note.contains("can't be undone"))
            #expect(
                LayoutDeletionText.unusable(0) == nil && LayoutDeletionText.unusable(2)?.hasPrefix("2 more") == true)
        }

        /// `--delete-layout` deletes, so it needs the made-up house (decision 2096).
        @Test func theLaunchOptionNeedsAFixtureHouse() throws {
            let shot = ["--delete-layout", "no-lamps@put-back"]
            let house = ["--fixture-house", "/made-up/house", "--room", "living-rect", "--layout", "good"]
            let options = try StudioLaunchOptions.parse(["app"] + house + shot)
            #expect(options.deleteLayout == .init(name: "no-lamps", stop: .putBack))
            #expect(throws: StudioLaunchOptions.ParseError.self) { try StudioLaunchOptions.parse(["app"] + shot) }
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app"] + house + ["--delete-layout", "no-lamps@gone"])
            }
        }

        @Test func theSheetFitsTheSmallestWindow() async throws {
            let layout = try store.layout(variant: "good")
            model.unlistedLayouts = UnlistedLayouts(
                layouts: (1...30).map { number in
                    UnlistedLayout(
                        info: VariantInfo(name: "made-up \(number)", file: "designs/\(number).json", createdAt: Date()),
                        layout: layout)
                })
            model.openRestoreLayout()
            let state = try #require(model.layoutRestore)
            let host = NSHostingView(
                rootView: RestoreLayoutSheet(model: model, state: state).environment(\.sheetRoom, 520))
            #expect(host.fittingSize.height <= 560)
        }
    }
#endif
