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
            model.selectImportFurniture()
            layOut(StudioWindow(model: model))
            #expect(FurnitureDetails.addTitle(0) == "Nothing to Add")
            #expect(FurnitureDetails.addTitle(1) == "Add 1 as an Owned Piece")
            #expect(
                FurnitureDetails.note(try #require(model.importFurniture?.plan.unmapped.first))
                    == "Named only in MagicPlan")
            #expect(
                FurnitureRow.summary(try #require(model.importFurniture).plan)
                    == "9 pieces · 2 types with no kind · 4 left out")
            #expect(
                FoundRooms.floors(try #require(model.importReview).record).map(\.name) == [
                    "Made-up Floor", "Floor 2", "Made-up Upstairs",
                ])
        }

        /// The Furniture row counts what becomes a piece: cabinets and other fixtures are none.
        @Test func theFurnitureRowCountsPiecesAlone() throws {
            func item(_ id: String, _ type: String) -> MagicPlanFurniture.Item {
                MagicPlanFurniture.Item(
                    furnitureID: id, type: type, floor: "Made-up Floor", room: "Made-up Kitchen", width: 0.6,
                    depth: 0.6, height: 0.9, idSource: .elementUID, typeSource: .element)
            }
            func plan(_ items: [MagicPlanFurniture.Item], catalog: [Piece] = []) -> FurnitureImportPlan {
                FurnitureImportPlan(
                    furniture: MagicPlanFurniture(items: items, problems: [], reasons: []), catalog: catalog)
            }
            let cabinets = [item("mu-1", "basecabinet15.us"), item("mu-2", "islandkitchen")]
            let none = plan(cabinets)
            #expect(FurnitureRow.summary(none) == "No pieces" && FurnitureRow.status(none).isEmpty)
            let one = plan(cabinets + [item("mu-3", "sofa")])
            #expect(FurnitureRow.summary(one) == "1 piece" && FurnitureRow.status(one) == "1 to add")
            var sofa = try #require(one.additions.first)
            sofa.id = "made-up-sofa"
            let added = plan(cabinets + [item("mu-3", "sofa")], catalog: [sofa])
            #expect(FurnitureRow.summary(added) == "1 piece · 1 in the catalog")
            #expect(FurnitureRow.status(added) == "Added")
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
            var entry = LengthEntry(2.44)
            entry.text = "8' 6\""
            #expect(abs(try #require(entry.value) - 2.5908) < 1e-9)
            entry.text = "tall"
            #expect(entry.value == nil)
            let model = try await importing(traps: false)
            let found = try #require(model.importReview?.found)
            let form = AddRoomForm(importID: "made-up", index: 0, found: found)
            #expect(form.ceiling.text == "8′ 0″" && form.ceiling.value == 2.44)
            #expect(form.ceilingSource == "from the room")
            #expect(form.choices.first == .livingRoom)
            layOut(AddRoomSheet(model: model, form: form))
            layOut(AddRoomSheet(model: model, form: form, problem: "Made-up problem."))
        }

        @Test func theRoomSectionOffersTheCeilingAndFillIn() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            layOut(Inspector(model: model))
        }

        // MARK: Values shown rounded are never written back rounded (the review's C1, decision 367)

        @Test func anUntouchedFieldKeepsItsExactValue() {
            for meters in [2.44, 0.9906, 1.2, 2.5527] {
                let entry = LengthEntry(meters)
                #expect(!entry.isEdited && entry.value == meters, "\(meters)")
            }
            var edited = LengthEntry(2.44)
            edited.text = "8′ 6″"
            #expect(edited.isEdited && abs(edited.value! - 2.5908) < 1e-9)
            edited.text = "tall"
            #expect(edited.value == nil)
            // The sill and height of a default window, saved untouched: exactly 1.0 and 1.2.
            #expect(
                LengthsEditor.values([LengthEntry(1.0), LengthEntry(1.2)], allowsZero: [true, false]) == [1.0, 1.2])
            #expect(LengthsEditor.values([LengthEntry(0.9906)]) == [0.9906])
        }

        @Test func theUntouchedSheetKeepsTheCeilingUnconfirmed() async throws {
            let model = try await importing()
            let hall = try #require(model.importReview?.record.rooms.firstIndex { $0.name == "Made-up Hall" })
            model.selectFoundRoom(hall)
            let form = AddRoomForm(importID: "made-up", index: hall, found: try #require(model.importReview?.found))
            let height = try #require(form.ceiling.value)
            await model.addFoundRoom(hall, name: "Hall", ceilingHeight: height, roomType: .other)
            #expect(try house.store(forRoom: "hall").room().ceilingHeight == 2.5)
            #expect(model.annotation?.unconfirmed.contains(.ceiling) == true)
        }

        @Test func aRoomWithAnOpeningToTheCeilingIsAddedUntouched() async throws {
            // The hall's wide opening runs to its 2.5 m ceiling: the untouched sheet is not refused.
            let model = try await importing()
            let hall = try #require(model.importReview?.record.rooms.firstIndex { $0.name == "Made-up Hall" })
            model.selectFoundRoom(hall)
            let found = try #require(model.importReview?.found)
            #expect(found.room.openings.contains { abs($0.sillHeight + $0.height - found.room.ceilingHeight) < 1e-9 })
            let height = try #require(AddRoomForm(importID: "made-up", index: hall, found: found).ceiling.value)
            await model.addFoundRoom(hall, name: "Hall", ceilingHeight: height, roomType: .other)
            #expect(model.notice == nil)
            #expect(model.annotation?.checklist.atCeiling.isEmpty == false)
        }

        // MARK: Editors follow their row and room (the review's I4)

        @Test func anEditorsIdentityFollowsItsRowAndRoom() throws {
            var room = try fixtureCatalog.room("living-rect").validated()
            room.openings[1].height = 2.0
            room.openings[2].height = 2.0
            let (normalized, issues) = room.normalized()
            let checklist = AnnotationChecklist(room: normalized, issues: issues)
            let first = try #require(checklist.row("problem-1"))
            let before = AnswerEditor.identity(scope: "r/4", row: first, room: normalized)
            // Fixing the first window moves the second up to problem-1: a new identity, so fresh fields.
            let fixed = try normalized.applying(.measurement(openingID: first.subject!, sillHeight: nil, height: 1.0))
            let (next, remaining) = fixed.normalized()
            let moved = try #require(AnnotationChecklist(room: next, issues: remaining).row("problem-1"))
            #expect(moved.subject != first.subject)
            #expect(AnswerEditor.identity(scope: "r/4", row: moved, room: next) != before)
            // Another found room under the same row id is another identity.
            #expect(AnswerEditor.identity(scope: "r/5", row: first, room: normalized) != before)
            // The same row of the same room keeps its identity.
            #expect(AnswerEditor.identity(scope: "r/4", row: first, room: normalized) == before)
        }

        // MARK: The floor type MagicPlan gives (decision 1387)

        /// A found room says its floor, the added room's page says it with nothing to answer, and the inspector's row
        /// draws the kind's usual color and says so. Once the owner changes the floor, the page's line goes.
        @Test func theFloorTypeIsShownAndAsksNothing() async throws {
            let model = try await importing()
            let rooms = try #require(model.importReview).record.rooms
            #expect(
                rooms.map { FinishText.importedFloor($0.room.surfaces?.floor) } == [
                    "Floor: wood, from MagicPlan's 'Hardwood'", "Floor: carpet, from MagicPlan's 'Carpet'",
                    "Floor: tile, from MagicPlan's 'Tile'", "Floor: concrete, from MagicPlan's 'Concrete'",
                    "Floor: other, from MagicPlan's 'Made-up Cork'", nil, "Floor: wood, from MagicPlan's 'Decking'",
                ])
            for found in rooms { layOut(FoundRoomRow(found: found, isSelected: false)) }

            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .livingRoom)
            let state = try #require(model.annotation)
            let floor = try #require(state.room.surfaces?.floor)
            #expect(ChecklistView.floorLine(state.room) == "Floor: wood, from MagicPlan's 'Hardwood'")
            var bare = state.room
            bare.surfaces = nil
            #expect(AnnotationChecklist(room: bare).rows == AnnotationChecklist(room: state.room).rows)
            layOut(ChecklistView(model: model, state: state))

            let row = FinishRow(title: "Floor", finish: floor, text: FinishText.chip(floor), enabled: true) {}
            #expect(row.note == FinishText.usualColorNote(floor) && row.note != nil)
            #expect(row.chip.color == SurfaceKind.wood.defaultColor)
            layOut(row)

            var painted = state.room
            painted.surfaces = RoomSurfaces(
                floor: SurfaceFinish(kind: .wood, color: LabColor(l: 45, a: 9, b: 20), source: .lab))
            #expect(ChecklistView.floorLine(painted) == nil)
            let own = FinishRow(title: "Floor", finish: painted.surfaces?.floor, text: "", enabled: true) {}
            #expect(own.note == nil)
        }

        /// Built-ins drawn in one color say when it is only their kind's; dots and an empty chip draw none. The walls' chip
        /// is their own finish's, else the first differing wall's.
        @Test func aFinishRowsNoteIsItsChips() {
            let oak = SurfaceFinish(kind: .wood, name: "White oak", source: .lab)
            let painted = SurfaceFinish(kind: .paint, color: LabColor(l: 90, a: 0, b: 5), source: .lab)
            #expect(FinishRow.note(.one(oak)) == FinishText.usualColorNote(oak) && FinishRow.note(.one(oak)) != nil)
            #expect(FinishRow.note(.one(painted)) == nil)
            #expect(FinishRow.note(.mixed) == nil && FinishRow.note(.notSet) == nil)

            let differing = [
                WallFinish(wallID: "wall-2", finish: oak), WallFinish(wallID: "wall-3", finish: painted),
            ]
            #expect(FinishRow.wallsFinish(RoomSurfaces(walls: painted, wallFinishes: differing)) == painted)
            #expect(FinishRow.wallsFinish(RoomSurfaces(wallFinishes: differing)) == oak)
            #expect(FinishRow.wallsFinish(RoomSurfaces(floor: oak)) == nil && FinishRow.wallsFinish(nil) == nil)
        }

        /// The finish sheet opened over MagicPlan's floor and saved as it is gives it back.
        @Test func theFinishSheetKeepsAnImportedFloor() throws {
            let floor = MagicPlanFloorTypes.finish(for: "Hardwood")
            let room = try fixtureCatalog.room("living-rect").validated()
            let made = try FinishSheet.surfaces(floor: FinishForm(floor), walls: nil, own: [:], room: room).get()
            #expect(made == RoomSurfaces(floor: floor))
        }

        /// An open answer and a proposal are drawn in one color, so the legend never shows it twice (decision 1556).
        @Test func theLegendNamesEachColorOnce() {
            let both = MarksLegend.names([.open, .proposed, .unconfirmed])
            #expect(both.map(\.1) == ["To answer, or proposed by MagicPlan", "To measure"])
            #expect(MarksLegend.names([.open]).map(\.1) == ["To answer"])
            #expect(MarksLegend.names([.proposed]).map(\.1) == ["Proposed by MagicPlan"])
        }
    }
#endif
