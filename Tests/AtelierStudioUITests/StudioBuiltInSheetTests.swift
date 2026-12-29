#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Add a Built-In… and Change… in the studio (decision 1733): the sheet's state and its one write path, over
    /// `dining-cabinets` in a made-up house in a temporary folder.
    @MainActor
    struct StudioBuiltInSheetTests {
        private let house: House
        private let slug = "dining-cabinets"

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open() async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(slug)
            model.selectVariant("good")
            await model.waitForVariants()
            return model
        }

        private func store() throws -> ProjectStore { try house.store(forRoom: slug) }

        /// The sheet's answer with `edit` typed into its fields.
        private func answer(_ model: StudioModel, _ edit: (inout BuiltInForm) -> Void = { _ in }) throws -> RoomAnswer {
            let state = try #require(model.builtInSheet)
            guard case .one(var form)? = state.draft else { throw CancellationError() }
            edit(&form)
            return try #require(form.answer(in: state.room))
        }

        @Test func changingACabinetWritesOneAnswer() async throws {
            let model = await open()
            let store = try store()
            let lines = try store.history().count
            let layout = try store.layout(variant: "good")
            model.openBuiltInSheet(changing: ["baseCabinet-1", "baseCabinet-2"], selecting: ["baseCabinet-2"])
            #expect(!model.canChangeFinishes && model.isPresentingSheet && !model.canChooseLayout)
            let answer = try answer(model) { $0.height.text = "3′ 1″" }
            #expect(await model.saveBuiltIns(answer))
            #expect(model.builtInSheet == nil && model.notice == nil)
            let stored = try store.room()
            #expect(abs(try #require(stored.fixedFeature("baseCabinet-2")).height - 0.9398) < 1e-9)
            #expect(model.session?.room.room == stored)
            let history = try store.history()
            #expect(history.count == lines + 1 && history.last?.roomAnswer == answer)
            #expect(history.last?.schemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
            #expect(try store.layout(variant: "good") == layout)
        }

        /// A built-in added to a closet, changed, finished and taken out again (decision 1814), over a room whose own list
        /// stays empty.
        @Test func aClosetsBuiltInIsAddedChangedFinishedAndRemoved() async throws {
            let slug = "bedroom-closet-shelves"
            let store = try house.store(forRoom: slug)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(slug)
            model.selectVariant("good")
            await model.waitForVariants()

            model.openBuiltInSheet(adding: .builtIn, inCloset: "closet-2")
            #expect(await model.saveBuiltIns(try answer(model) { $0.height.text = "3′ 0″" }))
            #expect(model.builtInSheet == nil && model.notice == nil)
            var stored = try store.room()
            #expect(stored.closet("closet-2")?.fixedFeatures?.map(\.id).last == "builtIn-1")
            #expect(stored.fixedFeatures.isEmpty && model.session?.room.room == stored)
            #expect(try store.history().last?.schemaVersion == HistoryEntry.closetFeaturesSchemaVersion)

            model.openBuiltInSheet(changing: ["builtIn-1"])
            #expect(await model.saveBuiltIns(try answer(model) { $0.depth.text = "0′ 10″" }))
            stored = try store.room()
            #expect(abs(try #require(stored.placedFeature("builtIn-1")).footprint.depth - 0.254) < 1e-9)

            let row = try #require(BuiltInFinishes.rows(in: stored).first { $0.featureIDs == ["builtIn-1"] })
            model.openBuiltInFinishSheet(row: row)
            #expect(model.highlightedFeatures.map(\.id) == ["builtIn-1"])
            let oak = SurfaceFinish(kind: .wood, name: "Made-up Oak", source: .lab)
            await model.saveBuiltInFinish(oak, scope: try #require(model.finishSheet?.scope(in: stored)))
            #expect(model.notice == nil && model.finishSheet == nil)
            #expect(try store.room().placedFeature("builtIn-1")?.bodyFinish == oak)

            model.openBuiltInSheet(changing: ["builtIn-1"])
            let room = try #require(model.builtInSheet?.room)
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: ["builtIn-1"], in: room)))
            #expect(try store.room().closet("closet-2")?.fixedFeatures?.count == 4)
        }

        /// The sheet's plan leaves out what is being changed in a closet too, which the fields draw.
        @Test func theSheetsPlanLeavesOutAClosetsBuiltIn() throws {
            let room = try fixtureCatalog.room("bedroom-closet-shelves").validated()
            let whole = BuiltInSheetPlan.scene(of: room, without: [])
            let rest = BuiltInSheetPlan.scene(of: room, without: ["shelving-2"])
            #expect(whole.elements.contains { $0.subject == "shelving-2" })
            #expect(!rest.elements.contains { $0.subject == "shelving-2" })
            #expect(rest.elements.contains { $0.subject == "shelving-3" })
        }

        @Test func anUneditedSaveWritesNothing() async throws {
            let model = await open()
            let lines = try store().history().count
            model.openBuiltInSheet(changing: ["island-1"])
            #expect(await model.saveBuiltIns(try answer(model)))
            #expect(model.builtInSheet == nil && model.notice == nil)
            #expect(try store().history().count == lines)
        }

        /// A layout that would newly fail is named before anything is written, and never changed.
        @Test func aLayoutInTheWayIsNamedBeforeTheWrite() async throws {
            let model = await open()
            let store = try store()
            let (room, layout) = (try store.room(), try store.layout(variant: "good"))
            model.openBuiltInSheet(adding: .island)
            let answer = try answer(model)
            #expect(await model.saveBuiltIns(answer) == false)
            #expect(try store.room() == room)
            #expect(model.builtInSheet?.failing == ["good"] && model.builtInSheet?.checked == answer)
            #expect(model.builtInSheet?.refusal == BuiltInText.layoutsChanged)
            // Named, it is saved, and the layout stands as it was.
            #expect(await model.saveBuiltIns(answer))
            #expect(try store.room().fixedFeature("island-2") != nil)
            #expect(try store.layout(variant: "good") == layout)
        }

        @Test func theSheetChecksTheLayoutsAsItOpens() async throws {
            let model = await open()
            model.openBuiltInSheet(adding: .island)
            let answer = try answer(model)
            await model.checkBuiltIns(answer)
            #expect(model.builtInSheet?.layouts?.map(\.name) == ["good"])
            #expect(model.builtInSheet?.failing == ["good"])
            #expect(await model.saveBuiltIns(answer))
        }

        /// A removed cabinet's ID is never another's (decision 1725).
        @Test func aNewCabinetTakesNoRemovedOnesID() async throws {
            let model = await open()
            model.openBuiltInSheet(changing: ["baseCabinet-4"])
            let room = try #require(model.builtInSheet?.room)
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: ["baseCabinet-4"], in: room)))
            #expect(try store().room().fixedFeature("baseCabinet-4") == nil)
            model.openBuiltInSheet()
            #expect(await model.saveBuiltIns(try answer(model)))
            let ids = try store().room().fixedFeatures.filter { $0.kind == .baseCabinet }.map(\.id)
            #expect(ids == ["baseCabinet-1", "baseCabinet-2", "baseCabinet-3", "baseCabinet-5"])
        }

        @Test func aCabinetALayoutFacesIsNotRemoved() async throws {
            let store = try store()
            var layout = try store.layout(variant: "good")
            layout.zones[0].focalPoint = .feature(id: "island-1")
            try store.save(layout: layout, variant: "good")
            let model = await open()
            model.openBuiltInSheet(changing: ["island-1"])
            await model.checkBuiltIns(nil)
            #expect(model.builtInSheet?.facing == ["good"])
            let room = try store.room()
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: ["island-1"], in: room)) == false)
            #expect(model.notice?.message == BuiltInText.layoutNoLongerFits("good"))
            #expect(try store.room() == room)
        }

        /// Remove All… (decision 1888) takes out all but the island a layout faces, in one answer.
        @Test func removingAllKeepsWhatALayoutFaces() async throws {
            let store = try store()
            var layout = try store.layout(variant: "good")
            layout.zones[0].focalPoint = .feature(id: "island-1")
            try store.save(layout: layout, variant: "good")
            let model = await open()
            let lines = try store.history().count
            model.openRemoveBuiltInsSheet()
            let state = try #require(model.builtInSheet)
            #expect(state.removesAll && model.isPresentingSheet && state.layouts == nil)
            await model.checkBuiltIns(nil)
            let layouts = try #require(model.builtInSheet?.layouts)
            let all = BuiltInChanges.removingAll(in: state.room, layouts: layouts)
            #expect(all.kept == ["island-1"] && !all.removed.contains("island-1"))
            #expect(Set(all.removed + all.kept) == Set(BuiltInFinishes.rows(in: state.room).flatMap(\.featureIDs)))
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: all.removed, in: state.room)))
            #expect(model.builtInSheet == nil && model.notice == nil)
            #expect(BuiltInFinishes.rows(in: try store.room()).flatMap(\.featureIDs) == ["island-1"])
            #expect(try store.history().count == lines + 1)
        }

        /// Its closets' built-ins go too, and each one's MagicPlan uid is recorded, so an update does not bring it back.
        @Test func removingAllReachesTheClosets() async throws {
            let slug = "bedroom-closet-shelves"
            let store = try house.store(forRoom: slug)
            let before = try store.room()
            var room = before
            let feature = try #require(room.closets?[0].fixedFeatures?[0].id)
            room.closets?[0].fixedFeatures?[0].sourceUID = "made-up-uid"
            try store.replaceRoom(
                with: room, expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "good",
                    roomAnswer: .confirmFixedFeature(featureID: feature), actor: .user))
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(slug)
            model.selectVariant("good")
            await model.waitForVariants()
            model.openRemoveBuiltInsSheet()
            await model.checkBuiltIns(nil)
            let state = try #require(model.builtInSheet)
            let all = BuiltInChanges.removingAll(in: state.room, layouts: try #require(state.layouts))
            #expect(all.kept.isEmpty && !all.removed.isEmpty)
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: all.removed, in: state.room)))
            #expect(BuiltInFinishes.rows(in: try store.room()).isEmpty)
            guard case .removeFixedFeatures(_, let uids)? = try store.history().last?.roomAnswer else {
                Issue.record("no removal in the history")
                return
            }
            #expect(uids == [feature: "made-up-uid"])
            model.openRemoveBuiltInsSheet()
            #expect(model.builtInSheet == nil)
        }

        // MARK: Undo (decision 1911)

        @Test func aRemovalIsUndoneAndRedone() async throws {
            let store = try store()
            let layout = try store.layout(variant: "good")
            try store.addVariant(named: "second", layout: layout)
            let model = await open()
            // Another layout of the room is open too, and takes the step.
            model.selectVariant("second")
            await model.waitForVariants()
            let before = try store.room()
            model.openBuiltInSheet(changing: ["baseCabinet-2"])
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: ["baseCabinet-2"], in: before)))
            let without = try store.room()
            #expect(model.session?.undoName == "Remove baseCabinet-2")
            model.selectVariant("good")
            #expect(model.session?.undoName == "Remove baseCabinet-2")

            await model.undo()
            #expect(model.notice == nil)
            #expect(try store.room() == before)
            #expect(model.openRoom?.room.room == before)
            #expect(model.sessions.values.allSatisfy { $0.room.room == before && !$0.canUndo })
            #expect(!model.openRoomChangedOnDisk)
            var last = try #require(try store.history().last)
            #expect(last.reversal == .undo && last.schemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
            #expect(last.roomAnswer == .setFixedFeatures([try #require(before.fixedFeature("baseCabinet-2"))]))

            #expect(model.session?.redoName == "Remove baseCabinet-2")
            await model.redo()
            #expect(try store.room() == without)
            #expect(model.sessions.values.allSatisfy { $0.room.room == without && $0.canUndo })
            last = try #require(try store.history().last)
            #expect(last.reversal == .redo)
            #expect(try store.layout(variant: "good") == layout)
            let steps = try LayoutHistory.read(variant: "good", in: store).steps
            #expect(
                steps.prefix(3).map { HistoryText.lines($0) } == [
                    ["Redid: Removed baseCabinet-2"], ["Undid: Removed baseCabinet-2"], ["Removed baseCabinet-2"],
                ])
        }

        /// Undone in the order made, among the layout's own steps.
        @Test func anAddedIslandIsUndoneAfterTheEditMadeSince() async throws {
            let store = try store()
            let model = await open()
            let before = try store.room()
            model.openBuiltInSheet(adding: .island)
            let answer = try answer(model)
            await model.checkBuiltIns(answer)
            #expect(await model.saveBuiltIns(answer))
            let itemID = try #require(model.session?.layout.items.first { !$0.locked }?.id)
            _ = await model.apply(computing: { _ in .lock(itemID: itemID) })
            #expect(model.session?.undoName == "Lock \(itemID)")
            await model.undo()
            #expect(try store.room().fixedFeature("island-2") != nil)
            #expect(model.session?.undoName == "Add island-2")
            await model.undo()
            #expect(try store.room() == before)
            // Back again, it stands in the layout's way, which is said and not hidden.
            await model.redo()
            #expect(try store.room().fixedFeature("island-2") != nil)
            #expect(model.notice?.message == BuiltInText.nowFails(["good"]))
            await model.undo()
            #expect(model.notice == nil)
        }

        /// One the room has moved past is skipped, writing nothing, and the step under it is still reached.
        @Test func aStaleStepIsSkipped() async throws {
            let store = try store()
            let model = await open()
            let start = try store.room()
            model.openBuiltInSheet(changing: ["tallCabinet-1"])
            #expect(await model.saveBuiltIns(BuiltInChanges.removal(of: ["tallCabinet-1"], in: start)))
            model.openBuiltInSheet(adding: .island)
            let answer = try answer(model)
            await model.checkBuiltIns(answer)
            #expect(await model.saveBuiltIns(answer))
            // A layout comes to face the new island, so it can no longer go.
            var layout = try store.layout(variant: "good")
            layout.zones[0].focalPoint = .feature(id: "island-2")
            try store.addVariant(named: "facing", layout: layout)
            let (room, lines) = (try store.room(), try store.history().count)
            await model.undo()
            #expect(model.notice?.message == EditSession.unfitUndoNotice)
            #expect(try store.room() == room)
            #expect(try store.history().count == lines)
            await model.undo()
            #expect(try store.room().fixedFeature("tallCabinet-1") == start.fixedFeature("tallCabinet-1"))
            #expect(try store.room().fixedFeature("island-2") != nil)
        }

        @Test func aRoomChangedElsewhereIsTakenAndNothingIsWritten() async throws {
            let model = await open()
            let store = try store()
            model.openBuiltInSheet(changing: ["baseCabinet-1", "baseCabinet-2"])
            let answer = try answer(model) { $0.height.text = "3′ 1″" }
            func elsewhere(_ answer: RoomAnswer) throws {
                let before = try store.room()
                try store.replaceRoom(
                    with: try before.answering(answer), expecting: before,
                    recording: HistoryEntry(
                        timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "good", roomAnswer: answer,
                        actor: .user))
            }
            try elsewhere(.removeFixedFeatures(featureIDs: ["tallCabinet-1"], sourceUIDs: [:]))
            let changed = try store.room()
            #expect(await model.saveBuiltIns(answer) == false)
            #expect(model.notice?.message == BuiltInText.changedElsewhere)
            #expect(try store.room() == changed && model.builtInSheet?.room == changed)
            // The other Mac changes what the sheet is changing: its fields are no longer true.
            try elsewhere(.removeFixedFeatures(featureIDs: ["baseCabinet-2"], sourceUIDs: [:]))
            #expect(await model.saveBuiltIns(answer) == false)
            #expect(model.builtInSheet == nil)
        }

        @Test func theSheetLaysOutForEachThingItChanges() async throws {
            let model = await open()
            let room = try #require(model.session?.room.room)
            let run = try #require(CabinetRuns.run(of: "baseCabinet-1", in: room)).memberIDs
            let cases: [([String], [String])] = [(["baseCabinet-1"], run), (["island-1"], ["island-1"]), ([], [])]
            for (row, selected) in cases {
                if row.isEmpty {
                    model.openBuiltInSheet()
                } else {
                    model.openBuiltInSheet(changing: row, selecting: selected)
                }
                let state = try #require(model.builtInSheet)
                let size = NSHostingView(rootView: BuiltInSheet(model: model, state: state)).fittingSize
                #expect(size.width > 600 && size.height > 200 && size.height < 800, "\(size)")
                model.closeBuiltInSheet()
            }
            #expect(BuiltInSheetPlan.scene(of: room, without: run) != ClosetSheetPlan.scene(of: room))
        }
    }
#endif
