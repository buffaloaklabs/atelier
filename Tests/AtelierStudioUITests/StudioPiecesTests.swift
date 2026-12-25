#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierUSD
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A stand-in for the piece extraction: a fixed proposal, its calls counted. No model is called.
    final class StandInExtractor: PieceExtracting {
        let proposal: PieceFormProposal
        private let count = Mutex(0)
        var calls: Int { count.withLock { $0 } }
        var modelNames: [String] { ["stand-in"] }

        init(proposal: PieceFormProposal) {
            self.proposal = proposal
        }

        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            count.withLock { $0 += 1 }
            return proposal
        }
    }

    /// A stand-in extraction that holds its answer until released or canceled, and says whether it saw the cancel.
    final class HeldExtractor: PieceExtracting {
        let proposal: PieceFormProposal
        private let state = Mutex((released: false, canceled: false, started: false))
        var sawCancel: Bool { state.withLock { $0.canceled } }
        var started: Bool { state.withLock { $0.started } }
        var modelNames: [String] { ["held"] }

        init(proposal: PieceFormProposal) {
            self.proposal = proposal
        }

        func release() { state.withLock { $0.released = true } }

        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            state.withLock { $0.started = true }
            for _ in 0..<500 where !state.withLock({ $0.released }) {
                if Task.isCancelled {
                    state.withLock { $0.canceled = true }
                    throw .failed("canceled")
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
            return proposal
        }
    }

    /// The PIECES section and the piece sheet (Task 35 of phase 5; decisions 307 and 308).
    @MainActor
    struct StudioPiecesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private let loveseat = PieceFormProposal(
            name: "Harbor Loveseat", maker: "Made-up Maker", kind: .loveseat,
            width: .init(meters: 1.6256, quote: "64\"W"), depth: .init(meters: 0.9144, quote: "36\"D"),
            height: .init(meters: 0.8382, quote: "33\"H"),
            dropped: ["The product address it gave is not in the description."])

        @Test func thePiecesSectionListsTheFixturePieces() async throws {
            let model = StudioModel(house: house, playbook: nil)
            #expect(model.pieces.count == 5)
            #expect(model.pieceGroups.map(\.kind) == [.armchair, .sofa, .tableLamp])
            #expect(model.pieceGroups.map(\.title) == ["Armchair (1)", "Sofa (3)", "Table lamp (1)"])
            #expect(model.pieceGroups[1].pieces.map(\.id) == ["grand-sofa", "harbor-sofa", "long-haul-sofa"])
            #expect(model.floorGroups.isEmpty)
            #expect(model.isKindGroupExpanded(.sofa))
            #expect(model.isFloorGroupExpanded("Made-up Upstairs"))
            model.piecesFilter = .chosen
            #expect(model.pieceGroups.map(\.kind) == [.armchair, .tableLamp])
            #expect(model.pieceGroups.flatMap(\.pieces).map(\.id) == ["reading-lounge-chair", "paper-shade-lamp"])
            await model.waitForPlacements()
            #expect(model.piecePlacements.isEmpty)
        }

        @Test func theSearchFiltersThePiecesAndOpensEveryGroup() throws {
            let model = StudioModel(house: house, playbook: nil)
            model.setKindGroup(.sofa, expanded: false)
            model.pieceSearch = "HARBOR sof"
            #expect(model.pieceGroups.flatMap(\.pieces).map(\.id) == ["harbor-sofa"])
            #expect(model.pieceGroups.map(\.title) == ["Sofa (1)"])
            #expect(model.isKindGroupExpanded(.sofa))
            model.setKindGroup(.sofa, expanded: true)
            model.piecesFilter = .chosen
            #expect(model.pieceGroups.isEmpty)
            model.piecesFilter = .all
            model.pieceSearch = "  "
            #expect(model.pieceGroups.flatMap(\.pieces).count == 5)
            #expect(!model.isKindGroupExpanded(.sofa))
        }

        @Test func savingAPieceTheSearchWouldHideClearsIt() throws {
            let model = StudioModel(house: house, playbook: nil)
            func save(_ name: String) throws {
                model.openNewPiece()
                model.updateForm { form in
                    form.set(.name, to: name)
                    form.setKind(.ottoman)
                    form.setUnit(.inches)
                    form.set(.width, to: "24")
                    form.set(.depth, to: "24")
                    form.set(.height, to: "17")
                }
                try model.savePiece()
            }
            model.pieceSearch = "quiet"
            try save("Quiet Ottoman")
            #expect(model.pieceSearch == "quiet")
            try save("Loud Ottoman")
            #expect(model.pieceSearch.isEmpty)
        }

        /// Each letter typed reaches the filter, the clear button empties it, and a window that opens does not start
        /// typing in the field.
        @Test func theSearchFieldTellsEachChangeAndWaitsForAClick() throws {
            let typed = Typed()
            let host = NSHostingView(
                rootView: PieceSearchField(text: Binding(get: { typed.text }, set: { typed.text = $0 }))
                    .frame(width: 200, height: 24))
            host.frame = CGRect(x: 0, y: 0, width: 200, height: 24)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            func find(_ view: NSView) -> NSSearchField? {
                view as? NSSearchField ?? view.subviews.lazy.compactMap(find).first
            }
            let field = try #require(find(host))
            #expect(!field.canBecomeKeyView)
            #expect(window.makeFirstResponder(field))
            let editor = try #require(window.firstResponder as? NSTextView)
            editor.insertText("s", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(typed.text == "s")
            editor.insertText("o", replacementRange: NSRange(location: NSNotFound, length: 0))
            #expect(typed.text == "so")
            field.stringValue = ""
            field.sendAction(field.action, to: field.target)
            #expect(typed.text.isEmpty)
        }

        private final class Typed { var text = "" }

        @Test func aNewPieceIsSavedToTheCatalog() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openNewPiece()
            model.updateForm { form in
                form.set(.name, to: "Quiet Ottoman")
                form.setKind(.ottoman)
                form.setUnit(.inches)
                form.set(.width, to: "24")
                form.set(.depth, to: "24")
                form.set(.height, to: "17")
            }
            try model.savePiece()
            #expect(model.pieceSheet == nil)
            #expect(model.pieces.count == 6)
            #expect(try PieceCatalog(house: house).piece("quiet-ottoman")?.kind == .ottoman)
        }

        @Test func aProposalMarksTheFormAndSavingWaits() async throws {
            let extractor = StandInExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            #expect(model.canExtract && model.extractionModelNames == ["stand-in"])
            model.openNewPiece()
            await model.proposeFromDescription("Harbor Loveseat, 64\"W x 36\"D x 33\"H", modelName: "stand-in")
            #expect(extractor.calls == 1)
            let state = try #require(model.pieceSheet)
            #expect(!state.form.proposed.isEmpty)
            #expect(state.extractionNotes == loveseat.dropped)
            #expect(throws: (any Error).self) { try model.savePiece() }
            #expect(model.pieces.count == 5)
            for field in PieceForm.Field.allCases { model.updateForm { $0.confirm(field) } }
            try model.savePiece()
            #expect(model.pieces.contains { $0.id == "harbor-loveseat" && $0.size.width == 1.6256 })
        }

        @Test func withoutAnExtractorThereIsNoPasteArea() async throws {
            let model = StudioModel(house: house, playbook: nil)
            #expect(!model.canExtract)
            #expect(model.extractionModelNames.isEmpty)
        }

        @Test func attachingAModelChecksIt() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: file)
            await model.attachModel(from: file, to: "harbor-sofa")
            #expect(model.pieceSheet?.modelProblem != nil)
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.modelFile == "harbor-sofa.usdz")
            if case .failure = model.modelChecks["harbor-sofa"] {
            } else {
                Issue.record("no failed check for the made-up model")
            }
        }

        @Test func editingAPieceKeepsItsID() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            #expect(model.pieceSheet?.form.name == "Harbor Sofa")
            model.updateForm { $0.set(.name, to: "Harbor Sofa, Linen") }
            try model.savePiece()
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.name == "Harbor Sofa, Linen")
        }

        /// A change of kind is checked against every layout of the house, read off the main actor with the edits queued
        /// before it landed (decision 1539).
        @Test func aKindChangeReadsTheHouseOffTheMainActor() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let reads = Mutex<[Bool]>([])
            model.placementReader = { house in
                reads.withLock { $0.append(Thread.isMainThread) }
                return PiecePlacements.read(house: house).byPiece
            }
            model.openPiece("harbor-sofa")
            model.updateForm { $0.set(.name, to: "Harbor Sofa, Linen") }
            await model.savePieceSheet()
            #expect(model.pieceSheet == nil)
            #expect(reads.withLock { $0 }.isEmpty)

            let sofa = try #require(try PieceCatalog(house: house).piece("harbor-sofa"))
            let place = Task.immediate {
                await model.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(sofa)))
            }
            model.openPiece("harbor-sofa")
            model.updateForm { $0.kind = .loveseat }
            let save = Task.immediate { await model.savePieceSheet() }
            // A model dropped meanwhile is refused with a word, and does not stop the save.
            #expect(model.pieceSheet?.isSaving == true)
            await model.attachModel(from: URL(filePath: "/made-up/model.usdz"), to: "harbor-sofa")
            #expect(model.pieceSheet?.isAttaching == false)
            #expect(model.notice?.message.contains("being saved") == true)
            await save.value
            _ = await place.value
            #expect(reads.withLock { $0 } == [false])
            #expect(model.pieceSheet?.isSaving == false)
            #expect(model.pieceSheet?.saveProblem?.contains("living-rect") == true)
            #expect(try PieceCatalog(house: house).piece("harbor-sofa")?.kind == .sofa)

            await model.undo()
            await model.savePieceSheet()
            #expect(model.pieceSheet == nil)
            #expect(try PieceCatalog(house: house).piece("harbor-sofa")?.kind == .loveseat)
        }

        /// A quit waits for a model being copied into the house, dropped on the sheet or saved with a piece
        /// (decision 1565).
        @Test(arguments: [true, false])
        func quittingWaitsForAModelBeingAttached(savedWithThePiece: Bool) async throws {
            let model = StudioModel(house: house, playbook: nil)
            let folder = try temporaryDirectory()
            let file = folder.appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: file)
            model.openPiece("harbor-sofa")
            var attach: Task<Void, Never>?
            if savedWithThePiece {
                model.pieceSheet?.pendingModel = StudioModel.PendingModel(
                    working: file, size: ItemSize(width: 2, depth: 1, height: 0.8), isPhoneModel: false,
                    workFolder: folder)
                try model.savePiece()
            } else {
                attach = Task.immediate { await model.attachModel(from: file, to: "harbor-sofa") }
            }
            var replied: Bool?
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false }, reply: { replied = $0 })
            #expect(answer == .terminateLater)
            for _ in 0..<1000 where answer == .terminateLater && replied == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(replied == true)
            let piece = try #require(try model.pieceCatalog.piece("harbor-sofa"))
            #expect((try? model.pieceCatalog.modelURL(for: piece).get()) != nil)
            await attach?.value
            await model.waitForPendingAttach()
        }

        /// A field another Mac changed while the sheet was open, which the form did not, stays as that Mac left it, and
        /// a size the form did not change is not rounded to the form's tenths (decision 1564).
        @Test func savingAPieceKeepsWhatAnotherMacChanged() async throws {
            let other = PieceCatalog(house: house)
            var stored = try #require(try other.piece("harbor-sofa"))
            stored.size.width = 2.1234
            try other.update(stored)
            // Read again: the update stretched the plan outline with the width (decision 421).
            stored = try #require(try other.piece("harbor-sofa"))
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            stored.price = Money(amount: 1234, currency: "USD")
            stored.status = .owned
            try other.update(stored)
            model.updateForm { $0.set(.notes, to: "By the window") }
            try model.savePiece()
            stored.notes = "By the window"
            #expect(try other.piece("harbor-sofa") == stored)
        }

        /// A rug's image set on another Mac while the sheet was open is kept too.
        @Test func savingAPieceKeepsAnImageSetOnAnotherMac() async throws {
            let other = PieceCatalog(house: house)
            let rug = try other.add(
                PieceDraft(name: "Made-up Rug", kind: .rug, size: ItemSize(width: 2, depth: 3, height: 0.01)))
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece(rug.id)
            let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png)
            try other.setSurfaceImage(image, of: rug.id)
            model.updateForm { $0.set(.notes, to: "Under the table") }
            try model.savePiece()
            #expect(try other.piece(rug.id)?.surfaceImage == image)
            #expect(try other.piece(rug.id)?.notes == "Under the table")
        }

        /// A field changed on both Macs is refused once, by name; the next Save writes this Mac's, and what only the
        /// other Mac changed stays.
        @Test func aFieldChangedOnBothMacsIsRefusedOnce() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            let other = PieceCatalog(house: house)
            var stored = try #require(try other.piece("harbor-sofa"))
            stored.price = Money(amount: 1234, currency: "USD")
            stored.maker = "Another Made-up Maker"
            try other.update(stored)
            model.updateForm { $0.set(.price, to: "$999") }
            #expect(throws: (any Error).self) { try model.savePiece() }
            #expect(model.pieceSheet?.saveProblem?.contains("price") == true)
            #expect(model.pieceSheet?.saveProblem?.contains("maker") == false)
            #expect(try other.piece("harbor-sofa") == stored)
            #expect(model.pieceSheet?.form.price == "$999")
            #expect(model.pieceSheet?.form.maker == "Another Made-up Maker")
            try model.savePiece()
            stored.price = Money(amount: 999, currency: "USD")
            #expect(try other.piece("harbor-sofa") == stored)
        }

        /// A kept measurement is compared with the piece's size as it is now, so a flag follows a size edit (the
        /// review's I2). The made-up file cannot be measured, so the test puts a measurement in the cache for it.
        @Test func aModelsFlagFollowsAnEditOfThePiecesSize() async throws {
            let model = StudioModel(house: house, playbook: nil)
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: file)
            await model.attachModel(from: file, to: "harbor-sofa")
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            let stored = try #require(try? model.pieceCatalog.modelURL(for: piece).get())
            let attributes = try FileManager.default.attributesOfItem(atPath: stored.path)
            model.modelCheckCache["harbor-sofa"] = (
                (attributes[.size] as? Int) ?? -1, (attributes[.modificationDate] as? Date) ?? .distantPast,
                .success(PieceModelMeasurement(bounds: piece.size, convertedFromZUp: false))
            )
            model.refreshModelChecks()
            await model.waitForModelChecks()
            #expect((try? model.modelChecks["harbor-sofa"]?.get())?.isFlagged == false)

            model.openPiece("harbor-sofa")
            model.updateForm { $0.set(.width, to: "96 in") }
            try model.savePiece()
            await model.waitForModelChecks()
            let check = try #require(try? model.modelChecks["harbor-sofa"]?.get())
            #expect(check.differences.count == 1 && check.differences[0].hasPrefix("width"))
        }

        /// Cancel stops the call, and an answer for a sheet since closed never fills another (the review's I3).
        @Test func cancelStopsTheCallAndAnOldAnswerIsDropped() async throws {
            let extractor = HeldExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            model.openNewPiece()
            let call = Task { await model.proposeFromDescription("Harbor Loveseat, 64\"W", modelName: "held") }
            for _ in 0..<200 where !extractor.started { try await Task.sleep(for: .milliseconds(10)) }
            model.dismissPieceSheet()
            model.openPiece("grand-sofa")
            for _ in 0..<200 where !extractor.sawCancel { try await Task.sleep(for: .milliseconds(10)) }
            extractor.release()
            await call.value
            #expect(extractor.sawCancel)
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.form.name == "Grand Sofa" && sheet.form.proposed.isEmpty)
            #expect(!sheet.isExtracting)
        }

        /// An answer that lands for a sheet replaced in the meantime, not canceled, is dropped by the sheet's
        /// identity.
        @Test func anAnswerForAReplacedSheetIsDropped() async throws {
            let extractor = HeldExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            model.openNewPiece()
            let call = Task { await model.proposeFromDescription("Harbor Loveseat, 64\"W", modelName: "held") }
            for _ in 0..<200 where !extractor.started { try await Task.sleep(for: .milliseconds(10)) }
            model.openPiece("grand-sofa")
            extractor.release()
            await call.value
            #expect(!extractor.sawCancel)
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.form.name == "Grand Sofa" && sheet.form.proposed.isEmpty)
        }
    }
#endif
