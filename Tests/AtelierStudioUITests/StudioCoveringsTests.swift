#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Window coverings and glazed doors in the studio (decision 888): room coverings and glass toggles through the
    /// answer path, off the undo stack, and a layout's proposal as an undoable edit.
    @MainActor
    struct StudioCoveringsTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private let honeycomb = WindowCovering(
            type: .honeycomb,
            mount: .inside,
            opacity: .lightFiltering,
            material: "linen",
            color: LabColor(l: 92, a: 0, b: 4),
            source: .lab)
        private let drapery = WindowCovering(
            type: .drapery,
            mount: .outside,
            opacity: .lightFiltering,
            material: "linen",
            length: .floor,
            source: .hex)

        private var roomCoverings: [OpeningCovering] {
            [OpeningCovering(openingID: "window-1", covering: honeycomb)]
        }

        @Test func aRoomCoveringIsWrittenAsAnAnswer() async throws {
            let model = try await openGood()
            model.referenceVariant = "no-lamps"
            await model.setRoomCoverings(roomCoverings, replacing: model.roomCoverings)

            let store = try house.store(forRoom: "living-rect")
            let data = try Data(contentsOf: store.url.appending(path: "room.json"))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["schemaVersion"] as? Int == 6)
            #expect(try store.room().coverings == roomCoverings)

            let line = try #require(try store.history().last)
            #expect(
                line.roomAnswer == .coverings(roomCoverings)
                    && line.schemaVersion == HistoryEntry.coveringsSchemaVersion
                    && line.variant == "good")
            #expect(model.roomCoverings == roomCoverings)
            #expect(model.openedSession("no-lamps")?.room.room.coverings == roomCoverings)
            #expect(model.notice == nil)
        }

        @Test func aRoomCoveringIsNotOnTheUndoStack() async throws {
            let model = try await openGood()
            #expect(model.session?.canUndo == false)
            await model.setRoomCoverings(roomCoverings, replacing: model.roomCoverings)
            #expect(model.session?.canUndo == false)
            await model.setRoomCoverings(nil, replacing: model.roomCoverings)
            #expect(try house.store(forRoom: "living-rect").room().coverings == nil)
            #expect(model.roomCoverings == nil)
        }

        @Test func coveringsChangedOnAnotherMacAreNotOverwritten() async throws {
            let model = try await openGood()
            model.openCoveringSheet(.room, openingID: "window-1")
            let start = try #require(model.coveringSheet).start
            let store = try house.store(forRoom: "living-rect")
            let theirs = [OpeningCovering(openingID: "window-2", covering: honeycomb)]
            let before = try store.room()
            try store.replaceRoom(
                with: try before.answering(.coverings(theirs)),
                expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .coverings(theirs), actor: .user))
            model.closeCoveringSheet()

            await model.setRoomCoverings(roomCoverings, replacing: start)
            #expect(try store.room().coverings == theirs)
            #expect(model.roomCoverings == theirs)
            #expect(model.notice?.message == StudioModel.coveringsChangedElsewhere)
        }

        @Test func aProposedCoveringChangedMeanwhileIsNotOverwritten() async throws {
            let model = try await openGood()
            model.openCoveringSheet(.layout, openingID: "window-1")
            let start = try #require(model.coveringSheet).start
            model.closeCoveringSheet()

            let theirs = [OpeningCovering(openingID: "window-2", covering: honeycomb)]
            await model.setProposedCoverings(theirs, replacing: model.proposedCoverings)
            let proposal = [OpeningCovering(openingID: "window-1", covering: drapery)]
            await model.setProposedCoverings(proposal, replacing: start)
            #expect(model.proposedCoverings == theirs)
            #expect(model.notice?.message == StudioModel.coveringsChangedElsewhere)
        }

        @Test func proposedCoveringsUndoAndRedoWithoutChangingLastDelta() async throws {
            let model = try await openGood()
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.lastDelta)

            let proposal = [OpeningCovering(openingID: "window-1", covering: drapery)]
            await model.setProposedCoverings(proposal, replacing: model.proposedCoverings)
            #expect(model.proposedCoverings == proposal)
            #expect(model.session?.undoName == "Proposed Coverings")
            #expect(model.lastDelta == moved)
            #expect(try house.store(forRoom: "living-rect").layout(variant: "good").proposedCoverings == proposal)

            await model.undo()
            #expect(model.proposedCoverings == nil)
            #expect(model.lastDelta == moved)

            await model.redo()
            #expect(model.proposedCoverings == proposal)
            #expect(model.lastDelta == moved)

            await model.setProposedCoverings([], replacing: model.proposedCoverings)
            #expect(model.proposedCoverings == nil)
        }

        @Test func setGlazedWritesAnswerAndRefusesClearingWhenCovered() async throws {
            let model = try await openGood()
            await model.setGlazed(openingID: "door-1", true)
            #expect(model.notice == nil)
            #expect(model.session?.room.room.opening("door-1")?.glazed == true)
            #expect(model.session?.canUndo == false)

            let store = try house.store(forRoom: "living-rect")
            #expect(try store.room().opening("door-1")?.glazed == true)
            #expect(try store.history().last?.roomAnswer == .glazed(openingID: "door-1", glazed: true))

            let doorCovering = [
                OpeningCovering(
                    openingID: "door-1",
                    covering: WindowCovering(type: .roller, mount: .onDoor, source: .lab))
            ]
            await model.setRoomCoverings(doorCovering, replacing: model.roomCoverings)
            await model.setGlazed(openingID: "door-1", false)
            #expect(model.notice != nil)
            #expect(try store.room().opening("door-1")?.glazed == true)

            model.notice = nil
            await model.setRoomCoverings(nil, replacing: model.roomCoverings)
            await model.setProposedCoverings(doorCovering, replacing: model.proposedCoverings)
            await model.setGlazed(openingID: "door-1", false)
            #expect(model.notice != nil)
            #expect(try store.room().opening("door-1")?.glazed == true)
        }

        @Test func theCoveringSheetHoldsSelectionAndClosesOnSwitch() async throws {
            let model = try await openGood()
            model.openCoveringSheet(.layout, openingID: "window-1")
            #expect(model.coveringSheet != nil)
            #expect(!model.canChangeCoverings)

            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == "good" && model.coveringSheet != nil)

            model.selectVariant("no-lamps")
            #expect(model.coveringSheet == nil)

            model.selectVariant("good")
            model.openCoveringSheet(.room, openingID: "window-1")
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            #expect(model.coveringSheet == nil)

            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.openCoveringSheet(.room, openingID: "window-1")
            model.clearRoomSelection()
            #expect(model.coveringSheet == nil)
        }

        @Test func theCoveringSheetTakesPartInSheetAndWriteGuards() async throws {
            let model = try await openGood()
            #expect(!model.isPresentingSheet && model.canImport)

            model.openCoveringSheet(.room, openingID: "window-1")
            #expect(model.isPresentingSheet)
            #expect(!model.canImport)
            #expect(!model.canChooseLayout)
            #expect(!model.canOpenNewPiece)
            #expect(!model.canRenameHouse)
            #expect(model.sheetBlock(besides: nil) != nil)

            let tempRoot = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: tempRoot) }
            let folder = tempRoot.appending(path: "export")
            try SyntheticMagicPlanExport.row(of: [try fixtureCatalog.room("living-rect").validated()]).write(to: folder)
            await model.importFile(at: folder)
            #expect(model.mode == .edit && model.imports.isEmpty && model.importReview == nil)

            model.closeCoveringSheet()
            #expect(!model.isPresentingSheet && model.canImport)
        }

        @Test func aCoveringScriptAppliesAtLaunch() async throws {
            let script = try StudioLaunchOptions.CoveringScript.read(
                from: repoRoot.appending(path: "Fixtures/studio/coverings.json"))
            #expect(script.room?.map(\.openingID) == ["window-1", "window-2"])
            #expect(script.layout?.map(\.openingID) == ["window-1"])

            let model = try await openGood()
            await model.applyCoveringScript(script)
            #expect(model.roomCoverings == script.room)
            #expect(model.proposedCoverings == script.layout)
            #expect(model.notice == nil)
        }

        @Test func updatedCoveringsKeepsOpeningOrderAndClearsWhenEmpty() throws {
            let room = try fixtureCatalog.room("living-rect")
            let addedSecond = CoveringSheet.updatedCoverings(
                in: nil, for: "window-2", to: honeycomb, room: room)
            #expect(addedSecond?.map(\.openingID) == ["window-2"])

            let addedFirst = CoveringSheet.updatedCoverings(
                in: addedSecond, for: "window-1", to: drapery, room: room)
            #expect(addedFirst?.map(\.openingID) == ["window-1", "window-2"])

            let clearedFirst = CoveringSheet.updatedCoverings(
                in: addedFirst, for: "window-1", to: nil, room: room)
            #expect(clearedFirst?.map(\.openingID) == ["window-2"])

            let clearedAll = CoveringSheet.updatedCoverings(
                in: clearedFirst, for: "window-2", to: nil, room: room)
            #expect(clearedAll == nil)
        }

        @Test func doorEditorGlazedAnswerOnlyEmitsWhenChangedOnADoor() {
            let plainDoor = Opening(
                id: "door-1", kind: .door, wallID: "wall-4", offset: 0.3, width: 0.91, sillHeight: 0, height: 2.03)
            #expect(DoorEditor.glazedAnswer(opening: plainDoor, kind: .door, glazed: false) == nil)
            #expect(
                DoorEditor.glazedAnswer(opening: plainDoor, kind: .door, glazed: true)
                    == .glazed(openingID: "door-1", glazed: true))
            #expect(DoorEditor.glazedAnswer(opening: plainDoor, kind: .passage, glazed: true) == nil)

            var glazedDoor = plainDoor
            glazedDoor.glazed = true
            #expect(DoorEditor.glazedAnswer(opening: glazedDoor, kind: .door, glazed: true) == nil)
            #expect(
                DoorEditor.glazedAnswer(opening: glazedDoor, kind: .closetDoor, glazed: false)
                    == .glazed(openingID: "door-1", glazed: false))
        }

        @Test func coveringSheetAndInspectorLayOutWithCatalogAndStyle() async throws {
            let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = StudioModel(house: house, playbook: playbook)
            model.coveringCatalogSource = CoveringCatalogFolder(url: repoRoot.appending(path: "Fixtures/coverings"))
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.apply(.setProfile(profileID: "japandi"))
            await model.setRoomCoverings(roomCoverings, replacing: model.roomCoverings)
            model.openCoveringSheet(.room, openingID: "window-1")
            await model.waitForCoveringCatalogs()

            let state = try #require(model.coveringSheet)
            let room = try #require(model.session?.room.room)
            let opening = try #require(room.opening("window-1"))
            let sheet = CoveringSheet(model: model, state: state, room: room, opening: opening)
            let inspector = Inspector(model: model)

            for view in [AnyView(sheet), AnyView(inspector)] {
                let host = NSHostingView(rootView: view.frame(width: 440, height: 700))
                host.frame = NSRect(x: 0, y: 0, width: 440, height: 700)
                host.layoutSubtreeIfNeeded()
                _ = host.fittingSize
            }
            #expect(!model.coveringCatalogScan.catalogs.isEmpty)
        }

        /// A covering with a drapery over it, the tallest form, still fits a 900-point window: the fields scroll
        /// (decision 1556).
        @Test func theTallestCoveringSheetFitsTheWindow() async throws {
            let model = try await openGood()
            await model.setRoomCoverings(
                [OpeningCovering(openingID: "window-1", covering: honeycomb, over: drapery)],
                replacing: model.roomCoverings)
            model.openCoveringSheet(.room, openingID: "window-1")
            let state = try #require(model.coveringSheet)
            let room = try #require(model.session?.room.room)
            let opening = try #require(room.openings.first { $0.id == "window-1" })
            let host = NSHostingView(rootView: CoveringSheet(model: model, state: state, room: room, opening: opening))
            #expect(host.fittingSize.height > 300)
            #expect(host.fittingSize.height <= 800)
            // In the smallest window too (decision 2085).
            let sheet = CoveringSheet(model: model, state: state, room: room, opening: opening)
            #expect(NSHostingView(rootView: sheet.environment(\.sheetRoom, 548)).fittingSize.height <= 548)
        }

        /// A confirmation's panel is drawn as its content on a plain box, its words readable (decision 1556). On a
        /// machine with no screen AppKit gives a panel's layers nothing to render, so there only the content is found.
        @Test func aConfirmationsPanelIsDrawnWithItsWords() throws {
            let alert = NSAlert()
            alert.messageText = "Delete the piece “Harbor Sofa”?"
            alert.addButton(withTitle: "Delete Piece")
            alert.layout()
            #expect(WindowSnapshot.alertContent(of: alert.window) != nil)
            #expect(WindowSnapshot.alertContent(of: NSWindow()) == nil)
            alert.window.display()
            let image = try WindowSnapshot.picture(of: alert.window, scale: 2)
            guard !NSScreen.screens.isEmpty, Self.hasDrawnLayer(alert.window.contentView?.layer) else { return }
            let bitmap = NSBitmapImageRep(cgImage: image)
            var shades: Set<Int> = []
            for y in stride(from: 40, to: bitmap.pixelsHigh - 40, by: 3) {
                for x in stride(from: 40, to: bitmap.pixelsWide - 40, by: 3) {
                    guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                    shades.insert(Int(color.brightnessComponent * 10))
                }
            }
            #expect(shades.count > 3, "shades: \(shades.sorted())")
        }

        /// Whether `layer` or one under it holds a picture of its own.
        private static func hasDrawnLayer(_ layer: CALayer?) -> Bool {
            guard let layer else { return false }
            return layer.contents != nil || (layer.sublayers ?? []).contains(where: hasDrawnLayer)
        }

        /// The made-up catalog's product `id`.
        private func product(_ id: String, in model: StudioModel) throws -> CoveringCatalogProduct {
            let catalog = try #require(model.coveringCatalogScan.catalogs.first)
            let entry = try #require(catalog.entries.first { $0.id == id })
            return CoveringCatalogProduct(catalogID: catalog.id, maker: catalog.maker, entry: entry)
        }

        /// The sheet up over `window-1`, with the made-up catalog read.
        private func openSheetWithCatalog() async throws -> StudioModel {
            let model = try await openGood()
            await model.setRoomCoverings(roomCoverings, replacing: model.roomCoverings)
            model.coveringCatalogSource = CoveringCatalogFolder(url: repoRoot.appending(path: "Fixtures/coverings"))
            model.openCoveringSheet(.room, openingID: "window-1")
            await model.waitForCoveringCatalogs()
            return model
        }

        @Test func aProductChosenInTheCatalogIsSavedWithItsSwatch() async throws {
            let model = try await openSheetWithCatalog()
            model.browseCoverings(isDrapery: false, search: "oak")
            #expect(model.coveringSheet?.browsing?.browse == CoveringBrowse(type: .honeycomb, search: "oak"))
            let oak = try product("wb-oak-rd", in: model)
            let taking = try #require(model.takeCovering(oak, isDrapery: false))
            // Nothing is saved, and no second product taken, while the swatch is stored.
            #expect(model.saveOpenCoveringSheet() == nil && model.takeCovering(oak, isDrapery: false) == nil)
            await taking.value
            #expect(model.coveringSheet?.browsing == nil && model.coveringSheet?.isTaking == false)
            #expect(model.coveringSheet?.refusal == nil)
            await model.saveOpenCoveringSheet()?.value
            #expect(model.coveringSheet == nil)

            let saved = try #require(try house.store(forRoom: "living-rect").room().coverings?.first?.covering)
            #expect(saved.type == .woodBlind && saved.mount == .inside && saved.product == oak.product)
            #expect(saved.construction == oak.entry.construction)
            let texture = try #require(saved.texture)
            #expect(texture.width == oak.entry.imageWidth && texture.height == oak.entry.imageHeight)
            #expect(throws: Never.self) { try model.surfaceImageLibrary.fileURL(for: texture.image).get() }
        }

        @Test func aSheetClosedOrOpenedAgainTakesNothing() async throws {
            let model = try await openSheetWithCatalog()
            let oak = try product("wb-oak-rd", in: model)
            let taking = try #require(model.takeCovering(oak, isDrapery: false))
            model.closeCoveringSheet()
            model.openCoveringSheet(.room, openingID: "window-1")
            await taking.value
            #expect(model.coveringSheet?.form?.base.product == nil && model.coveringSheet?.isTaking == false)
        }

        @Test func aDraperyOverTheCoveringIsTakenAlone() async throws {
            let model = try await openSheetWithCatalog()
            model.coveringSheet?.form?.hasOver = true
            let base = model.coveringSheet?.form?.base
            let linen = try product("dr-linen-lf", in: model)
            model.browseCoverings(isDrapery: true)
            #expect(model.coveringSheet?.browsing?.browse.type == .drapery)
            await model.takeCovering(linen, isDrapery: true)?.value
            #expect(model.coveringSheet?.form?.base == base)
            #expect(model.coveringSheet?.form?.over?.product == linen.product)
        }

        @Test func aSwatchThatIsGoneLeavesTheProductInItsColor() async throws {
            let model = try await openSheetWithCatalog()
            var oak = try product("wb-oak-rd", in: model)
            oak.entry.image = "made-up/gone.png"
            await model.takeCovering(oak, isDrapery: false)?.value
            let sheet = try #require(model.coveringSheet)
            #expect(sheet.refusal?.contains("gone.png") == true)
            #expect(sheet.form?.base.product == oak.product && sheet.form?.base.texture == nil)
        }

        @Test func theCatalogLaysOutAndDecodesItsSwatches() async throws {
            let model = try await openSheetWithCatalog()
            let oak = try product("wb-oak-rd", in: model)
            #expect(model.coveringSwatches.image(for: oak, in: model.coveringCatalogSource) == nil)
            await model.coveringSwatches.waitForDecodes()
            #expect(model.coveringSwatches.image(for: oak, in: model.coveringCatalogSource) != nil)
            model.browseCoverings(isDrapery: false)
            let state = try #require(model.coveringSheet)
            let room = try #require(model.session?.room.room)
            let opening = try #require(room.opening("window-1"))
            let view = NSHostingView(rootView: CoveringSheet(model: model, state: state, room: room, opening: opening))
            #expect(view.fittingSize.width == 640 && view.fittingSize.height < 700)
        }
    }
#endif
