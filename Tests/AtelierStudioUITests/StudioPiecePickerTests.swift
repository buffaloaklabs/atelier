#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A gate a stand-in checker waits on, and a count of its calls.
    final class CheckerGate: Sendable {
        private let state = Mutex((open: false, calls: 0))
        var calls: Int { state.withLock { $0.calls } }
        func open() { state.withLock { $0.open = true } }

        /// A checker that counts each call and, unless the gate is open, waits for it: at most five minutes, so a
        /// slow machine never lets a held cell through, and a failed test still ends.
        func checker(holding: Bool) -> PieceFitChecker {
            { piece, layout, variant, room, profile, preferred in
                let count = self.state.withLock { state -> Int in
                    state.calls += 1
                    return state.calls
                }
                if holding, count > 1 {
                    let deadline = Date().addingTimeInterval(300)
                    while !self.state.withLock({ $0.open }), Date() < deadline { usleep(5_000) }
                }
                return PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .layoutAlreadyFails,
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
        }
    }

    /// The inspector's Piece row and the piece picker (Task 36 of phase 5; decision 313).
    @MainActor
    struct StudioPiecePickerTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood(_ house: House? = nil) async throws -> StudioModel {
            let model = StudioModel(house: house ?? self.house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        @Test func usingAPieceIsOneUndoableStep() async throws {
            let model = try await openGood()
            let original = try #require(model.session?.layout)
            model.selectedItemID = "sofa-1"
            await model.usePiece("harbor-sofa")
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.pieceID == "harbor-sofa")
            #expect(model.session?.undoName == "Choose Piece for sofa-1")
            #expect(model.selectedPiece?.id == "harbor-sofa")
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"]?.first?.variant == "good")
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
            // The sidebar's placements follow the layout, whatever changed it.
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"] == nil)
            await model.redo()
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"]?.map(\.itemID) == ["sofa-1"])
            _ = await model.commit { session throws(EditSessionError) in try session.apply(.remove(itemID: "sofa-1")) }
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"] == nil)
        }

        /// Real repairs for two sofas in a debug build: several seconds.
        @Test func thePickerChecksEveryLayoutAndPiece() async throws {
            let house = try fixtureHouse()
            let store = try house.store(forRoom: "living-rect")
            let keep: Set<String> = ["good", "no-lamps", "walkway-20-inches"]
            for variant in try store.manifest().variants where !keep.contains(variant.name) {
                try store.removeVariant(named: variant.name)
            }
            let model = try await openGood(house)
            model.selectedItemID = "sofa-1"
            #expect(model.canChoosePiece)
            model.openPiecePicker()
            await model.waitForPiecePicker()
            let state = try #require(model.piecePicker)
            #expect(state.pieces.count == 3 && state.variants.count == 3)
            #expect(state.variants.first == "good")
            #expect(state.cells.count == 9 && !state.isChecking)
            for piece in state.pieces {
                #expect(
                    state.cells[.init(variant: "walkway-20-inches", pieceID: piece.id)]?.verdict
                        == .layoutAlreadyFails)
            }
            guard case .fits = state.cells[.init(variant: "good", pieceID: "harbor-sofa")]?.verdict else {
                Issue.record("harbor-sofa does not fit good")
                return
            }
        }

        /// The rows come from the project, so a picker opened before the strip is filled still lists every layout.
        @Test func thePickerListsEveryLayoutBeforeTheStripIsFilled() async throws {
            let model = StudioModel(house: house, playbook: nil)
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.selectRoom("living-rect")
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            #expect(model.piecePicker?.variants.count == smallLivingRectVariants.count)
            #expect(model.piecePicker?.variants.first == "good")
            await model.waitForPiecePicker()
        }

        @Test func closingThePickerStopsItsChecks() async throws {
            let model = try await openGood()
            let gate = CheckerGate()
            model.pieceFitChecker = gate.checker(holding: true)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            // Let the first cell through, then close while the second waits.
            for _ in 0..<12_000 where model.piecePicker?.cells.isEmpty != false {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(model.piecePicker?.cells.count == 1)
            model.closePiecePicker()
            gate.open()
            try await Task.sleep(for: .milliseconds(200))
            #expect(gate.calls <= 2)
            #expect(model.piecePicker == nil)
        }

        @Test func aCellForAnOldLayoutIsDropped() async throws {
            let model = try await openGood()
            let gate = CheckerGate()
            model.pieceFitChecker = gate.checker(holding: true)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            for _ in 0..<12_000 where model.piecePicker?.cells.isEmpty != false {
                try await Task.sleep(for: .milliseconds(10))
            }
            // The second cell, `good` with `harbor-sofa` (columns by name), is held; move an item of `good` before it
            // lands.
            _ = await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            await model.waitForQueuedCommits()
            gate.open()
            await model.waitForPiecePicker()
            let cells = try #require(model.piecePicker?.cells)
            #expect(cells[.init(variant: "good", pieceID: "grand-sofa")] != nil)
            #expect(cells[.init(variant: "good", pieceID: "harbor-sofa")] == nil)
            #expect(cells[.init(variant: "no-lamps", pieceID: "harbor-sofa")] != nil)
        }

        @Test func reopeningServesTheCache() async throws {
            let model = try await openGood()
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            let first = gate.calls
            #expect(first > 0)
            model.closePiecePicker()
            model.openPiecePicker()
            await model.waitForPiecePicker()
            #expect(gate.calls == first)
            #expect(model.piecePicker?.cells.count == first)
        }

        @Test func aRoomTypeChangeMissesTheCache() async throws {
            let model = try await openGood()
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            let first = gate.calls
            model.closePiecePicker()
            await model.setRoomType(.bedroom)
            await model.waitForQueuedCommits()
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            #expect(gate.calls == 2 * first)
        }

        @Test func useAndMoveOthersAppliesTheRepair() async throws {
            let model = try await openGood()
            let original = try #require(model.session?.layout)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            await model.usePieceAndMoveOthers("grand-sofa")
            await model.waitForQueuedCommits()
            let layout = try #require(model.session?.layout)
            #expect(layout.item("sofa-1")?.pieceID == "grand-sofa")
            #expect(layout.item("side-table-1")?.position != original.item("side-table-1")?.position)
            #expect(model.session?.report.isValid == true)
            #expect(model.session?.undoName == "Choose Piece for sofa-1")
            #expect(try house.store(forRoom: "living-rect").history().last?.actor == .solver)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        @Test func aLockedItemCannotTakeAPiece() async throws {
            let model = try await openGood()
            model.selectedItemID = "sofa-1"
            await model.setSelectedLocked(true)
            await model.waitForQueuedCommits()
            #expect(!model.canChoosePiece)
            model.openPiecePicker()
            #expect(model.piecePicker == nil)
        }

        @Test func updateSizeFollowsTheCatalog() async throws {
            let model = try await openGood()
            model.selectedItemID = "sofa-1"
            await model.usePiece("harbor-sofa")
            await model.waitForQueuedCommits()
            #expect(!model.selectedSizeDiffersFromPiece)
            var piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            piece.size.width = 2.2
            try model.pieceCatalog.update(piece)
            model.reloadPieces(readingPlacements: false)
            #expect(model.selectedSizeDiffersFromPiece)
            await model.updatePieceSize()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.size.width == 2.2)
            await model.clearPiece()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.pieceID == nil)
        }

        @Test func launchOptionsParseSetPieceAndPicker() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--set-piece", "sofa-1=harbor-sofa", "--piece-picker", "sofa-1",
            ])
            #expect(options.setPiece == .init(itemID: "sofa-1", pieceID: "harbor-sofa"))
            #expect(options.piecePicker == "sofa-1")
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--set-piece", "sofa-1")) {
                try StudioLaunchOptions.parse(["app", "--set-piece", "sofa-1"])
            }
        }

        // MARK: Undo while the picker is up (the review's I1; decision 316)

        @Test func undoIsOffWhileThePickerIsUp() async throws {
            let model = try await openGood()
            _ = await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            await model.waitForQueuedCommits()
            let moved = try #require(model.session?.layout)
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.requestUndo().value
            #expect(model.session?.layout == moved)
            #expect(model.piecePicker != nil)
            model.closePiecePicker()
            await model.undo()
            #expect(model.session?.layout != moved)
        }

        /// A room-type step made in another layout is not revealed under the picker, which stays up.
        @Test func theRoomTypeRevealLeavesThePickerUp() async throws {
            let model = try await openGood()
            model.selectVariant("no-lamps")
            await model.setRoomType(.bedroom)
            await model.waitForQueuedCommits()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.openPiecePicker()
            await model.requestUndo().value
            #expect(model.activeVariant == "good")
            #expect(model.piecePicker != nil)
        }

        @Test func aRepairMadeFromAnOlderLayoutIsNotApplied() async throws {
            let model = try await openGood()
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            await model.waitForPiecePicker()
            guard
                case .fitsAfterMoving = model.piecePicker?.cells[.init(variant: "good", pieceID: "grand-sofa")]?.verdict
            else {
                Issue.record("grand-sofa does not fit after moving")
                return
            }
            _ = await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            await model.waitForQueuedCommits()
            let changed = try #require(model.session?.layout)
            await model.usePieceAndMoveOthers("grand-sofa")
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == changed)
            #expect(model.notice?.message.contains("changed since the piece was checked") == true)
        }
    }
#endif
