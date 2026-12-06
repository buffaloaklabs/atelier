#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The import mode's views, laid out over a model in each state, so `swift test` builds and draws them; and the Add
    /// sheet's ceiling field.
    @MainActor
    struct ImportViewTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func layOut<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.frame(width: 900, height: 600))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }

        private func importing(traps: Bool = true) async throws -> StudioModel {
            let folder = try temporaryDirectory().appending(path: "export")
            let rooms = [
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ]
            try (traps ? SyntheticMagicPlanExport.withTraps(rooms) : .row(of: rooms)).write(to: folder)
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.importFile(at: folder)
            return model
        }

        @Test func theRoomsFoundAndAProblemRoomLayOut() async throws {
            let model = try await importing()
            layOut(StudioWindow(model: model))
            let laundry = try #require(model.importReview?.record.rooms.firstIndex { $0.name == "Made-up Laundry" })
            model.selectFoundRoom(laundry)
            layOut(StudioWindow(model: model))
            layOut(ImportView(model: model))
            layOut(AnnotationCanvas(model: model))
            #expect(
                FoundRooms.floors(try #require(model.importReview).record).map(\.name) == [
                    "Made-up Floor", "Floor 2", "Made-up Upstairs",
                ])
        }

        @Test func aChecklistAndEachEditorLayOut() async throws {
            let model = try await importing()
            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .unspecified)
            let state = try #require(model.annotation)
            for row in state.checklist.rows {
                model.selectRow(row.id)
                layOut(StudioWindow(model: model))
                layOut(
                    AnswerEditor(
                        room: state.room, row: row, proposals: state.proposals, isFixing: false, save: { _ in },
                        saveType: { _ in }, preview: { _ in }))
            }
            var noWay = state.room
            noWay.openings.removeAll()
            let checklist = AnnotationChecklist(room: noWay)
            for row in checklist.open {
                layOut(
                    AnswerEditor(
                        room: noWay, row: row, proposals: .none, isFixing: false, save: { _ in }, saveType: nil,
                        preview: nil))
            }
            layOut(ImportsSection(model: model))
            layOut(Sidebar(model: model))
        }

        @Test func theAddSheetsCeilingFieldReadsFeetAndInches() async throws {
            #expect(abs(try #require(AddRoomForm.ceiling(from: "8' 6\"")) - 2.5908) < 1e-9)
            #expect(AddRoomForm.ceiling(from: "8′ 6″").map { abs($0 - 2.5908) < 1e-9 } == true)
            #expect(AddRoomForm.ceiling(from: "tall") == nil)
            let model = try await importing(traps: false)
            let found = try #require(model.importReview?.found)
            let form = AddRoomForm(index: 0, found: found)
            #expect(form.ceiling == "8′ 0″")
            #expect(form.ceilingSource == "from the room")
            #expect(form.choices.first == .livingRoom)
            layOut(AddRoomSheet(model: model, form: form))
        }

        @Test func theRoomSectionOffersTheCeilingAndFillIn() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            layOut(Inspector(model: model))
        }
    }
#endif
