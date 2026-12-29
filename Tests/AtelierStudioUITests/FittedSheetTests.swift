#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// Sheets that keep their buttons on screen in a short window (decisions 1889 and 1910).
    @MainActor
    struct FittedSheetTests {
        /// What a 900 by 600 window leaves under its toolbar.
        private let room: CGFloat = 548

        private func height(_ view: some View, room: CGFloat = .infinity) -> CGFloat {
            NSHostingView(rootView: view.environment(\.sheetRoom, room)).fittingSize.height
        }

        private func sheet(lines: CGFloat) -> some View {
            FittedSheet {
                Color.gray.frame(width: 300).frame(minHeight: 300)
            } content: {
                Color.red.frame(height: lines)
            } buttons: {
                Button("Done") {}
            } leading: {
                Button("Remove…") {}
            }
            .frame(width: 730)
        }

        @Test func aLongSheetStopsAtTheWindow() {
            #expect(height(sheet(lines: 2000)) > 2000)
            #expect(height(sheet(lines: 2000), room: room) <= room)
            // A short one is as tall as it was, whatever the window.
            #expect(height(sheet(lines: 320), room: room) == height(sheet(lines: 320)))
        }

        @Test func aFixedSheetStopsAtTheWindow() {
            #expect(height(Color.red.sheetHeight(640)) == 640)
            #expect(height(Color.red.sheetHeight(640), room: room) <= room)
            #expect(height(Color.red.sheetHeight(620, others: 38), room: room) + 38 <= room)
        }

        /// The finish sheet with its small plan keeps Save and Cancel on screen in the smallest window (decision 2085).
        @Test(arguments: [FinishSheetState.Surface.floor, .walls]) func theFinishSheetFits(
            _ surface: FinishSheetState.Surface
        ) async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.openFinishSheet(.room, surface)
            model.finishSheet?.selectedWallID = surface == .walls ? "wall-4" : nil
            var state = try #require(model.finishSheet)
            let paint = SurfaceFinish(kind: .paint, color: LabColor(l: 80, a: 0, b: 2), source: .lab)
            state.draft = SurfaceFinishDraft(
                RoomSurfaces(floor: paint, walls: paint, wallFinishes: [WallFinish(wallID: "wall-4", finish: paint)]))
            model.finishSheet = state
            let sheet = FinishSheet(model: model, state: state, room: try #require(model.session?.room.room))
            #expect(height(sheet) > 548)
            #expect(height(sheet, room: self.room) <= self.room)
        }

        /// A repair of many items lists each move and each cost, and the rest of the sheet around them.
        @Test func aLongRepairFits() throws {
            let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            let moves = (1...40).map {
                RepairEntry(
                    itemID: "chair-\($0)", action: .shifted, ruleID: "noOverlap", displacement: 0.3,
                    rotation: 0,
                    note: "moved 1′ 0″ to clear the wall")
            }
            let result = RepairResult(
                layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
                log: moves,
                itemsMoved: 40, itemsSnapped: 0, totalDisplacement: 12, softScoreBefore: 0.8,
                softScoreAfter: 0.9,
                rejection: nil,
                softLosses: (1...40).map {
                    SoftLoss(ruleID: "alignment", itemIDs: ["chair-\($0)"], before: 1, after: 0.5)
                })
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            #expect(height(RepairSheet(model: model, proposal: result)) > 400)
            #expect(height(RepairSheet(model: model, proposal: result), room: self.room) <= self.room)
            #expect(height(RepairSheet(model: model, proposal: result), room: 400) <= 400)
        }
    }
#endif
