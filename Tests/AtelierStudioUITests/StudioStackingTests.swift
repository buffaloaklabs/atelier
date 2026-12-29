#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Standing items on others in the window (decisions 1830 to 1838), in `living-rect/good`: the plant and the coffee
    /// table at (1.8, 3.2).
    @MainActor
    struct StudioStackingTests {
        private let house: House
        private let table = Vec2(x: 1.8, z: 3.2)

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        private func plant(_ model: StudioModel) throws -> PlacedItem {
            try #require(model.session?.layout.item("plant-1"))
        }

        @Test func theMenuStandsAnItemAndPutsItBack() async throws {
            let model = try await openGood()
            let menu = try #require(model.standingMenu(for: "plant-1"))
            #expect(menu.isOnFloor && menu.offersFloor && menu.held == nil && menu.supportID == nil)
            #expect(InspectorText.standsOn(menu) == "Floor")
            #expect(menu.choices.contains { $0.supportID == "coffee-table-1" && $0.refusal == nil })
            #expect(menu.choices.contains { $0.supportID == "sofa-1" && $0.refusal == nil })
            #expect(!menu.choices.contains { $0.supportID == "floor-lamp-1" })
            await model.stand("plant-1", on: "coffee-table-1")
            #expect(try plant(model).position == table && model.selectedItemID == "plant-1")
            let stood = try #require(model.standingMenu(for: "plant-1"))
            #expect(!stood.isOnFloor && InspectorText.standsOn(stood) == "coffee-table-1")
            #expect(InspectorText.topHeight(try plant(model)) == "\(Length.feetAndInches(1.43)) high")
            #expect(model.session?.undoName == "Stand plant-1 on coffee-table-1")
            await model.stand("plant-1", on: nil)
            #expect(try plant(model).mount == .floor && plant(model).position == table)
            await model.undo()
            #expect(try plant(model).elevation == 0.43)
        }

        @Test func aLampHasNoFloorARugNoMenuAndALockedItemSaysWhy() async throws {
            let model = try await openGood()
            #expect(model.standingMenu(for: "table-lamp-1")?.offersFloor == false)
            #expect(model.standingMenu(for: "rug-1") == nil && model.standingMenu(for: "ceiling-light-1") == nil)
            await model.apply(.lock(itemID: "table-lamp-1"))
            #expect(model.standingMenu(for: "table-lamp-1")?.held?.contains("locked") == true)
            let carrying = try #require(model.standingMenu(for: "side-table-1"))
            #expect(carrying.held?.contains("table-lamp-1") == true && carrying.choices.isEmpty)
        }

        @Test func anOptionDragShowsTheSupportAndStandsTheItemThere() async throws {
            let model = try await openGood()
            let start = try plant(model).position
            model.beginDrag(itemID: "plant-1", at: start)
            let over = table + Vec2(x: 0.2, z: 0.1)
            model.drag(to: over)
            #expect(model.standingHover == nil && model.displayedLayout?.item("plant-1")?.mount == .floor)
            // Option pressed with the pointer still.
            model.setDragStanding(true)
            #expect(model.standingHover?.supportID == "coffee-table-1")
            #expect(model.displayedLayout?.item("plant-1")?.elevation == 0.43)
            model.setDragStanding(false)
            #expect(model.standingHover == nil && model.displayedLayout?.item("plant-1")?.mount == .floor)
            model.setDragStanding(true)
            await model.endDrag()
            #expect(model.standingHover == nil)
            #expect(try plant(model).mount == .surface && (plant(model).position - over).length < 1e-9)
            #expect(model.session?.undoName == "Stand plant-1 on coffee-table-1")
        }

        @Test func anOptionDragOverALampSaysWhyAndMovesAsUsual() async throws {
            let model = try await openGood()
            let start = try plant(model).position
            model.beginDrag(itemID: "plant-1", at: start)
            model.drag(to: Vec2(x: 0.275, z: 0.275), standing: true)
            #expect(model.standingHover == .init(supportID: nil, message: "Nothing stands on floor-lamp-1."))
            await model.endDrag()
            #expect(try plant(model).mount == .floor)
        }

        @Test func anOptionDragOntoALockedPieceIsRefused() async throws {
            let model = try await openGood()
            await model.apply(.lock(itemID: "coffee-table-1"))
            let before = model.session?.layout
            model.beginDrag(itemID: "plant-1", at: try plant(model).position)
            model.drag(to: table, standing: true)
            #expect(model.standingHover?.supportID == nil)
            #expect(model.standingHover?.message.contains("coffee-table-1 is locked") == true)
            await model.endDrag()
            #expect(model.session?.layout == before)
            #expect(model.notice?.message.contains("coffee-table-1 is locked") == true)
        }

        @Test func aStackedItemDraggedOrNudgedOffComesDown() async throws {
            let model = try await openGood()
            await model.stand("plant-1", on: "coffee-table-1")
            model.beginDrag(itemID: "plant-1", at: table)
            model.drag(to: table + Vec2(x: 0.3, z: 0))
            #expect(model.displayedLayout?.item("plant-1")?.mount == .surface)
            model.drag(to: table + Vec2(x: 0.8, z: 0))
            #expect(model.displayedLayout?.item("plant-1")?.mount == .floor)
            model.drag(to: table + Vec2(x: 0.5, z: 0))
            await model.endDrag()
            #expect(try plant(model).mount == .surface)
            await model.nudgeSelected(by: Vec2(x: 0.05, z: 0))
            #expect(try plant(model).mount == .surface)
            await model.nudgeSelected(by: Vec2(x: 0.1, z: 0))
            #expect(try plant(model).mount == .floor && plant(model).elevation == 0)
        }

        @Test func aPieceDroppedWithOptionOrAddedFromItsMenuStands() async throws {
            let model = try await openGood()
            let lamp = "paper-shade-lamp"
            model.beginPieceDrag(lamp)
            model.pieceHovered(at: table, standing: true)
            guard case .standing(let supportID, _, _) = model.pieceDropHover?.preview else {
                Issue.record("\(String(describing: model.pieceDropHover))")
                return
            }
            #expect(supportID == "coffee-table-1")
            await model.dropPiece(lamp, at: table, standing: true)
            await model.waitForQueuedCommits()
            let dropped = try #require(model.session?.layout.item("table-lamp-2"))
            #expect(dropped.elevation == 0.43 && dropped.pieceID == lamp)
            #expect(model.session?.undoName == "Add table-lamp-2")
            // With Option a lamp over another lamp's table is a second one, never that lamp's piece.
            #expect(model.standingChoices(forPiece: lamp).contains("side-table-1"))
            await model.standPiece(lamp, on: "side-table-1")
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("table-lamp-3")?.elevation == 0.6)
            #expect(model.session?.layout.item("table-lamp-1")?.pieceID == nil)
        }

        @Test func aPieceAddedToASofaSitsOnItsSeatAndFollowsATypedHeight() async throws {
            let model = try await openGood()
            let chair = Vec2(x: 0.55, z: 0.95)
            await model.stand("plant-1", on: "sofa-1")
            #expect(try plant(model).elevation == Stacking.seatHeight)
            await model.setSeatHeight("1′ 4″", forItem: "sofa-1")
            let typed = try #require(Length.parse("1′ 4″"))
            #expect(try plant(model).elevation == typed)
            #expect(model.session?.layout.item("sofa-1")?.seatHeight == typed)
            await model.setSeatHeight("soft", forItem: "sofa-1")
            #expect(model.notice?.message.contains("is not a length") == true)
            await model.setSeatHeight("9′", forItem: "sofa-1")
            #expect(model.notice?.message.contains("no higher than sofa-1") == true)
            #expect(try plant(model).elevation == typed)
            await model.undo()
            #expect(try plant(model).elevation == Stacking.seatHeight)
            // From the sidebar, on a seat nothing stood on yet: one step.
            await model.dropPiece("paper-shade-lamp", at: chair, standing: true)
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("table-lamp-2")?.elevation == Stacking.seatHeight)
            #expect(model.session?.layout.item("reading-chair-1")?.seatHeight == Stacking.seatHeight)
            #expect(model.session?.undoName == "Add table-lamp-2" && model.selectedItemID == "table-lamp-2")
            await model.undo()
            #expect(model.session?.layout.item("table-lamp-2") == nil)
            #expect(model.session?.layout.item("reading-chair-1")?.seatHeight == nil)
        }

        /// A seat whose piece has a model takes the seat's height from it, in the step that stands something there, from
        /// the menu, an Option-drag and the sidebar alike (decision 1878).
        @Test func aSeatWithAModelTakesItsHeightFromIt() async throws {
            let model = try await openGood()
            let file = house.url.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            _ = try model.pieceCatalog.attachModel(from: file, to: "reading-lounge-chair")
            model.reloadPieces()
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            await model.apply(
                .setPiece(
                    itemID: "reading-chair-1",
                    piece: PieceAssignment(pieceID: piece.id, kind: piece.kind, size: piece.size)))
            func chair() throws -> PlacedItem { try #require(model.session?.layout.item("reading-chair-1")) }
            let seat = 0.42 / 0.8 * piece.size.height
            func isSeated(_ item: PlacedItem?) throws -> Bool {
                let height = try chair().seatHeight ?? 0
                return abs(height - seat) < 1e-4 && abs((item?.elevation ?? 0) - height) < 1e-9
            }

            await model.stand("plant-1", on: "reading-chair-1")
            #expect(try isSeated(plant(model)))
            #expect(model.session?.undoName == "Stand plant-1 on reading-chair-1")
            await model.undo()
            #expect(try chair().seatHeight == nil && plant(model).mount == .floor)

            let start = try plant(model).position
            model.beginDrag(itemID: "plant-1", at: start)
            model.drag(to: try chair().position, standing: true)
            await model.endDrag()
            #expect(try isSeated(plant(model)))
            await model.undo()

            await model.standPiece("paper-shade-lamp", on: "reading-chair-1")
            await model.waitForQueuedCommits()
            #expect(try isSeated(model.session?.layout.item("table-lamp-2")))
            #expect(model.session?.undoName == "Add table-lamp-2")
            await model.undo()
            #expect(try chair().seatHeight == nil && model.session?.layout.item("table-lamp-2") == nil)
        }

        /// An Option-drag onto the back of a sofa ends clear of it (decision 1880).
        @Test func whatIsDroppedOnASofasBackComesForward() async throws {
            let model = try await openGood()
            let sofa = try #require(model.session?.layout.item("sofa-1"))
            let plant = try plant(model)
            let forward = Vec2(x: 0, z: 1).rotated(byDegrees: sofa.yawDegrees)
            let rear = sofa.position - forward * (sofa.size.depth / 2 - 0.05)
            model.beginDrag(itemID: "plant-1", at: plant.position)
            model.drag(to: rear, standing: true)
            await model.endDrag()
            let stood = try self.plant(model)
            #expect(stood.mount == .surface)
            let nearest = stood.footprint.corners.map { ($0 - sofa.position).dot(forward) }.min() ?? 0
            #expect(abs(nearest - (Stacking.defaultBackDepth(of: sofa) - sofa.size.depth / 2)) < 1e-6)
            // Dragged into the back again without Option, it comes to the same place (decision 1883).
            model.beginDrag(itemID: "plant-1", at: stood.position)
            model.drag(to: rear)
            await model.endDrag()
            let again = try self.plant(model)
            #expect(again.mount == .surface && again.position.distance(to: stood.position) < 1e-6)
        }

        /// The arrow keys stop at a sofa's back, a foot at once too, and leave it over the front (decision 1921). In
        /// `good` the sofa faces −z and its back is drawn from z = 4.68 to 4.88.
        @Test func theArrowKeysStopAtTheBack() async throws {
            let model = try await openGood()
            await model.stand("plant-1", on: "sofa-1")
            let foot = 0.3048
            await model.nudgeSelected(by: Vec2(x: 0, z: foot))
            let stopped = try plant(model)
            #expect(stopped.mount == .surface && abs(stopped.position.z - 4.505) < 1e-9)
            #expect(model.session?.undoName == "Move plant-1")
            // Held there, a press writes nothing.
            let store = try house.store(forRoom: "living-rect")
            let lines = try store.history().count
            await model.nudgeSelected(by: Vec2(x: 0, z: 0.0254))
            #expect(try plant(model) == stopped && store.history().count == lines)
            // With another item, that one alone moves.
            let chair = try #require(model.session?.layout.item("armchair-1")).position
            model.selection = ItemSelection(["plant-1", "armchair-1"])
            await model.nudgeSelected(by: Vec2(x: 0, z: 0.0254))
            #expect(try plant(model) == stopped)
            #expect(model.session?.layout.item("armchair-1")?.position == chair + Vec2(x: 0, z: 0.0254))
            model.selectedItemID = "plant-1"
            await model.nudgeSelected(by: Vec2(x: 0, z: -foot))
            await model.nudgeSelected(by: Vec2(x: 0, z: -foot))
            #expect(try plant(model).mount == .floor)
            // A typed place is exact.
            await model.stand("plant-1", on: "sofa-1")
            let pressed = Vec2(x: 1.8, z: 4.6)
            await model.apply(.move(itemID: "plant-1", position: pressed))
            #expect(try plant(model).position == pressed)
        }

        /// The arms come from the piece's model, for the arrow keys and a drop alike (decisions 1920 and 1921).
        @Test func anArmReadFromTheModelStopsAThing() async throws {
            let model = try await openGood()
            let file = house.url.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            _ = try model.pieceCatalog.attachModel(from: file, to: "reading-lounge-chair")
            model.reloadPieces()
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            await model.apply(
                .setPiece(
                    itemID: "reading-chair-1",
                    piece: PieceAssignment(pieceID: piece.id, kind: piece.kind, size: piece.size)))
            let chair = try #require(model.session?.layout.item("reading-chair-1"))
            let seat = try #require(model.seatReadings.seat(of: chair, in: model.pieceCatalog))
            // 0.10 m in from each side of a model 0.6 m wide.
            let arm = piece.size.width / 6
            #expect(abs(seat.leftArm - arm) < 0.02 && abs(seat.rightArm - arm) < 0.02)
            await model.apply(.resize(itemID: "plant-1", size: ItemSize(width: 0.2, depth: 0.2, height: 0.3)))
            await model.stand("plant-1", on: "reading-chair-1")
            let right = Vec2(x: 1, z: 0).rotated(byDegrees: chair.yawDegrees)
            await model.nudgeSelected(by: right * 0.6)
            func side() throws -> Double {
                try #require(try plant(model).footprint.corners.map { ($0 - chair.position).dot(right) }.max())
            }
            let inner = chair.size.width / 2 - seat.rightArm
            #expect(try abs(side() - inner) < 1e-6 && plant(model).mount == .surface)
            model.beginDrag(itemID: "plant-1", at: try plant(model).position)
            model.drag(to: chair.position + right * (chair.size.width / 2 - 0.02))
            await model.endDrag()
            #expect(try abs(side() - inner) < 1e-6 && plant(model).mount == .surface)
            // Another model in its place is read again.
            try FileManager.default.removeItem(at: file)
            try SyntheticPieceModel.write(SyntheticPieceModel.sectional, to: file)
            _ = try model.pieceCatalog.attachModel(from: file, to: "reading-lounge-chair")
            #expect(model.seatReadings.seat(of: chair, in: model.pieceCatalog) == nil)
        }

        @Test func cushionsAddedToASofaFillARowAndThenTheNext() async throws {
            let model = try await openGood()
            for _ in 0..<4 { await model.addCushion(on: "sofa-1") }
            let layout = try #require(model.session?.layout)
            let sofa = try #require(layout.item("sofa-1"))
            let supports = Resting.supports(of: layout.items, tolerance: RuleConstants.standard.restingTolerance)
            let cushions = layout.items.filter { supports[$0.id] == "sofa-1" }
            #expect(cushions.count == 4 && model.session?.report.isValid == true)
            let places = cushions.map { $0.position - sofa.position }
            #expect(places.filter { abs($0.z) < 1e-9 }.map { ($0.x * 10).rounded() / 10 }.sorted() == [-0.5, 0, 0.5])
        }

        @Test func onlyOptionStands() {
            #expect(CanvasKeys.stands(.option) && CanvasKeys.stands([.option, .shift]))
            #expect(!CanvasKeys.stands(.command) && !CanvasKeys.stands([]))
        }

        @Test func theLaunchOptionsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/house", "--room", "living-rect", "--layout", "good", "--stand",
                "plant-1=coffee-table-1", "--stand", "side-table-1=floor",
            ])
            #expect(options.stands.map(\.itemID) == ["plant-1", "side-table-1"])
            #expect(options.stands.map(\.supportID) == ["coffee-table-1", nil])
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--stand", "plant-1")) {
                try StudioLaunchOptions.parse(["app", "--stand", "plant-1"])
            }
            #expect(try StudioLaunchOptions.parse(["app", "--drag", "plant-1@1.8,3.2", "--option-key"]).holdsOption)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--option-key"])
            }
            let cushion = ["app", "--room", "living-rect", "--layout", "good", "--add-cushion", "sofa-1"]
            #expect(throws: StudioLaunchOptions.ParseError.self) { try StudioLaunchOptions.parse(cushion) }
            #expect(try StudioLaunchOptions.parse(cushion + ["--fixture-house", "/tmp/house"]).addCushion == "sofa-1")
        }

        // MARK: The hint that Option stands a cushion (decision 2067)

        @Test func aCushionDraggedOverASofaSaysHoldOption() async throws {
            let model = try await openGood()
            let start = Vec2(x: 3.4, z: 1.4)
            var cushion = ItemFactory.item(kind: .other, at: start, in: try #require(model.session?.layout))
            cushion.size = ItemSize(width: 0.45, depth: 0.2, height: 0.4)
            await model.apply(.place(item: cushion))
            model.beginDrag(itemID: cushion.id, at: start)
            model.drag(to: Vec2(x: 1.8, z: 4.4))
            #expect(model.standingHover == .init(supportID: nil, message: StandingHint.words("sofa-1")))
            #expect(model.displayedLayout?.item(cushion.id)?.mount == .floor)
            model.setDragStanding(true)
            #expect(model.standingHover?.supportID == "sofa-1")
            model.setDragStanding(false)
            model.drag(to: start)
            #expect(model.standingHover == nil)
            model.cancelDrag()
        }

        @Test func aLampDraggedOverALowerTableSaysHoldOption() async throws {
            let model = try await openGood()
            let start = try #require(model.session?.layout.item("table-lamp-1")).position
            model.beginDrag(itemID: "table-lamp-1", at: start)
            model.drag(to: start + Vec2(x: 0.02, z: 0))
            #expect(model.standingHover == nil)
            // It keeps its height, over a table lower than its own.
            model.drag(to: table)
            #expect(model.standingHover == .init(supportID: nil, message: StandingHint.words("coffee-table-1")))
            model.cancelDrag()
        }
    }
#endif
