#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Import Capture… over made-up captures and the stand-in processor, so no test runs photogrammetry (decisions 427
    /// and 428).
    @MainActor
    final class StudioCaptureTests {
        private let house: House
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// A made-up `.objcap`: 12 placeholder photos and a made-up chair turned 90 and off center as the phone's model.
        private func objectCapture(_ name: String = "Made-up Chair", withModel: Bool = true) throws -> URL {
            let package = directory.appending(path: "\(name).objcap", directoryHint: .isDirectory)
            let images = package.appending(path: "images", directoryHint: .isDirectory)
            let models = package.appending(path: "models", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
            for index in 0..<12 {
                try Data("placeholder".utf8).write(to: images.appending(path: "IMG_\(index).HEIC"))
            }
            if withModel {
                try SyntheticPieceModel.write(
                    SyntheticPieceModel.chair, turnedBy: 90, movedBy: SIMD3(0.35, 0.04, -0.2),
                    to: models.appending(path: "\(name).usdz"))
            }
            return package
        }

        private func model(_ mode: StandInCaptureProcessor.Mode) -> (StudioModel, StandInCaptureProcessor) {
            let model = StudioModel(house: house, playbook: nil)
            let processor = StandInCaptureProcessor(mode)
            model.captureProcessor = processor
            return (model, processor)
        }

        private func placing(_ model: StudioModel) -> StudioModel.CaptureSheetState.Placing? {
            if case .placing(let placing)? = model.captureSheet?.phase { return placing }
            return nil
        }

        /// A model over the usual count is counted at each step a sheet notes it: while it is placed, while it waits for
        /// the piece's Save, and as a file dropped on a piece (decision 1782).
        @Test func aModelWithManyTrianglesIsCountedHoweverItComes() async throws {
            let glb = directory.appending(path: "dense.glb")
            // 12 × 75² = 67,500.
            try SyntheticGLB.write(
                [SyntheticPieceModel.chair[0]], subdivisions: 75,
                texture: SyntheticGLB.png(red: 120, green: 80, blue: 60), to: glb)
            let dense = directory.appending(path: "dense.usdz")
            try ModelConverter.package(
                root: try ModelConverter.extract(glb, into: directory.appending(path: "extracted")), to: dense)
            let (model, _) = model(.done)
            model.importCapture(from: dense)
            await model.waitForCapture()
            #expect(placing(model)?.triangles == 67_500)
            await model.finishCapture()
            #expect(model.pieceSheet?.pendingModel?.triangles == 67_500)
            model.dismissPieceSheet()

            let piece = try #require(model.pieces.first)
            model.openPiece(piece.id)
            await model.attachModel(from: dense, to: piece.id)
            #expect(model.pieceSheet?.modelCheck?.triangles == 67_500)
            model.dismissPieceSheet()

            // A sheet opened before the checks are in, as at a launch, gets its model's when they are.
            await model.waitForModelChecks()
            model.modelChecks = [:]
            model.openPiece(piece.id)
            #expect(model.pieceSheet?.modelCheck == nil)
            model.refreshModelChecks()
            await model.waitForModelChecks()
            #expect(model.pieceSheet?.modelCheck?.triangles == 67_500)
        }

        @Test func aCaptureBecomesANewPieceWithBothModelsAndAnOutline() async throws {
            let (model, processor) = model(.done)
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            #expect(processor.callCount == 1)
            let shown = try #require(placing(model))
            // Squared up near no turn; turned 90 in its file, so its 0.6 m width lies along z until turned back.
            #expect(abs(shown.size.width - 0.65) < 0.005 && abs(shown.size.depth - 0.6) < 0.005)
            model.turnCapture(by: 270)
            await model.waitForCapture()
            let turned = try #require(placing(model))
            #expect(abs(turned.size.width - 0.6) < 0.005 && abs(turned.size.depth - 0.65) < 0.005)
            #expect(turned.preview != nil)
            await model.finishCapture()
            #expect(model.captureSheet == nil)
            let sheet = try #require(model.pieceSheet)
            let pending = try #require(sheet.pendingModel)
            #expect(pending.full != nil && pending.outline != nil && !pending.isPhoneModel)
            #expect(sheet.form.text(.width) == PieceForm.format(pending.size.width, in: sheet.form.unit))
            model.updateForm { form in
                form.set(.name, to: "Made-up Captured Chair")
                form.setKind(.armchair)
            }
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.id == "made-up-captured-chair" })
            #expect(piece.modelFile == "made-up-captured-chair.usdz")
            #expect(piece.fullModelFile == "made-up-captured-chair.full.usdz")
            let outline = try #require(piece.planOutline)
            #expect(Piece.outlineProblems(outline, size: piece.size).isEmpty)
            #expect(model.pieceDrawing.outlines["made-up-captured-chair"]?.vertices == outline)
            #expect(!FileManager.default.fileExists(atPath: pending.workFolder.path))
            // The house's copy stands alone once the work folder is gone.
            let stored = try PieceCatalog(house: house).modelURL(for: piece).get()
            let measured = try PieceModelCheck.measurement(modelAt: stored).bounds
            #expect(abs(measured.width - 0.6) < 0.005 && abs(measured.depth - 0.65) < 0.005)
            let full = try PieceCatalog(house: house).fullModelURL(for: piece).get()
            #expect(abs(try PieceModelCheck.measurement(modelAt: full).bounds.height - 0.8) < 0.005)
        }

        @Test func reimportingForAPieceReplacesItsOutlineAndAddsTheFullModel() async throws {
            let (model, _) = model(.done)
            let before = try #require(model.pieces.first { $0.id == "harbor-sofa" }?.planOutline)
            model.openPiece("harbor-sofa")
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            await model.finishCapture()
            #expect(model.pieceSheet?.pendingModel?.outline != nil)
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            #expect(piece.fullModelFile == "harbor-sofa.full.usdz")
            let outline = try #require(piece.planOutline)
            #expect(outline != before)
            #expect(Piece.outlineProblems(outline, size: piece.size).isEmpty)
        }

        /// A new model saved on a piece replaces what its old model's mirror and finishes said (decisions 545 and 547).
        @Test func reimportingClearsTheOldModelsMirrorAndFinishes() async throws {
            let (model, _) = model(.done)
            var piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            piece.mirrored = true
            piece.finishes = [
                AppliedFinish(
                    part: .legs, optionValue: "Walnut", color: LabColor(l: 30, a: 8, b: 15),
                    source: .builtIn(name: "walnut"))
            ]
            try PieceCatalog(house: house).update(piece)
            model.reloadPieces(readingPlacements: false)
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.mirrored == true)
            model.openPiece("harbor-sofa")
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            await model.finishCapture()
            try model.savePiece()
            await model.waitForPendingAttach()
            let saved = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            #expect(saved.mirrored == nil && saved.finishes == nil)
        }

        /// The plan calls an item by its piece's name, and by the new one once the piece is renamed (decision 1886).
        @Test func thePlanCallsAnItemByItsPiecesName() async throws {
            let (model, _) = model(.done)
            func labels(_ model: StudioModel) -> [String] {
                guard let scene = model.planScene(for: "good") else { return [] }
                return scene.elements.filter { $0.subject == "sofa-1" }.compactMap { element in
                    if case .text(let lines, _, _, _, _) = element.shape { lines.joined(separator: " ") } else { nil }
                }
            }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(labels(model) == ["sofa-1"])
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            await model.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece)))
            #expect(labels(model) == [piece.name])
            model.openPiece("harbor-sofa")
            model.updateForm { $0.set(.name, to: "Window Sofa") }
            try model.savePiece()
            #expect(labels(model) == ["Window Sofa"])
        }

        /// Saving a piece's fields without a new model keeps its mirror and finishes.
        @Test func savingFieldsKeepsTheMirrorAndFinishes() throws {
            let (model, _) = model(.done)
            var piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            piece.mirrored = true
            try PieceCatalog(house: house).update(piece)
            model.reloadPieces(readingPlacements: false)
            model.openPiece("harbor-sofa")
            model.updateForm { $0.set(.name, to: "Made-Up Harbor Sofa") }
            try model.savePiece()
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.mirrored == true)
        }

        @Test func aReimportWhoseTraceFailedLeavesNoEarlierOutline() async throws {
            let (model, _) = model(.done)
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.planOutline != nil)
            let file = directory.appending(path: "made-up.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            model.openPiece("harbor-sofa")
            model.importCapture(from: file)
            await model.waitForCapture()
            await model.finishCapture()
            // As when no outline could be traced from the new model.
            model.pieceSheet?.pendingModel?.outline = nil
            try model.savePiece()
            await model.waitForPendingAttach()
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            #expect(piece.modelFile == "harbor-sofa.usdz")
            #expect(piece.planOutline == nil)
            #expect(model.pieceDrawing.outlines["harbor-sofa"] == nil)
        }

        /// A captured model that does not attach stays in its work folder for Try Again, and the folder goes once it has
        /// attached (decision 1852).
        @Test func aModelThatDidNotAttachIsKeptForTryAgain() async throws {
            let (model, _) = model(.done)
            model.openPiece("harbor-sofa")
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            await model.finishCapture()
            let pending = try #require(model.pieceSheet?.pendingModel)
            let models = try blockModels()
            try model.savePiece()
            await model.waitForPendingAttach()
            #expect(model.attachProblems["harbor-sofa"]?.contains("was not attached") == true)
            #expect(model.notice?.message.hasSuffix(PieceSheetText.attachKept) == true)
            #expect(FileManager.default.fileExists(atPath: pending.workFolder.path))
            // It fails again and is still there, then attaches once it can.
            model.retryAttach(of: "harbor-sofa")
            await model.waitForPendingAttach()
            #expect(FileManager.default.fileExists(atPath: pending.workFolder.path))
            try FileManager.default.removeItem(at: models)
            model.retryAttach(of: "harbor-sofa")
            await model.waitForPendingAttach()
            #expect(model.attachProblems.isEmpty && model.attachRetries.isEmpty)
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.modelFile == "harbor-sofa.usdz")
            #expect(!FileManager.default.fileExists(atPath: pending.workFolder.path))
        }

        /// The kept model goes when another is attached to the piece, when the piece is deleted, and on quitting.
        @Test(arguments: ["attach", "delete", "quit"])
        func aKeptModelLeavesNoFolderBehind(how: String) async throws {
            let (model, _) = model(.done)
            model.openPiece("harbor-sofa")
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            await model.finishCapture()
            let folder = try #require(model.pieceSheet?.pendingModel?.workFolder)
            let models = try blockModels()
            try model.savePiece()
            await model.waitForPendingAttach()
            #expect(FileManager.default.fileExists(atPath: folder.path))
            try FileManager.default.removeItem(at: models)
            switch how {
            case "attach":
                let file = directory.appending(path: "other.usdz")
                try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
                await model.attachModel(from: file, to: "harbor-sofa")
            case "delete":
                await model.deletePiece("harbor-sofa")
                #expect(!model.pieces.contains { $0.id == "harbor-sofa" })
            default: model.removeCaptureFolders()
            }
            #expect(model.attachRetries.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        /// `pieces/models` as a file, so no model can be copied in until it is removed.
        private func blockModels() throws -> URL {
            let models = PieceCatalog(house: house).url.appending(path: "models")
            try? FileManager.default.removeItem(at: models)
            try Data().write(to: models)
            return models
        }

        @Test func closingThePieceSheetRemovesThePendingModel() async throws {
            let (model, _) = model(.done)
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            await model.finishCapture()
            let folder = try #require(model.pieceSheet?.pendingModel?.workFolder)
            #expect(FileManager.default.fileExists(atPath: folder.path))
            model.dismissPieceSheet()
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        @Test func noTurnReturnsToTheTurnAsCaptured() async throws {
            let (model, _) = model(.done)
            let file = directory.appending(path: "made-up.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, turnedBy: 0, to: file)
            model.importCapture(from: file)
            await model.waitForCapture()
            #expect(placing(model)?.yawDegrees == 0)
            model.turnCapture(by: 37)
            model.resetCaptureTurn()
            await model.waitForCapture()
            #expect(placing(model)?.yawDegrees == 0)
        }

        @Test func oldWorkFoldersAreSweptAndNewOnesKept() throws {
            let old = directory.appending(path: StudioModel.captureFolderPrefix + "old", directoryHint: .isDirectory)
            let new = directory.appending(path: StudioModel.captureFolderPrefix + "new", directoryHint: .isDirectory)
            let other = directory.appending(path: "keep-me", directoryHint: .isDirectory)
            for folder in [old, new, other] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -7 * 3600)], ofItemAtPath: old.path)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -7 * 3600)], ofItemAtPath: other.path)
            StudioModel.sweepCaptureFolders(in: directory)
            #expect(!FileManager.default.fileExists(atPath: old.path))
            #expect(FileManager.default.fileExists(atPath: new.path))
            #expect(FileManager.default.fileExists(atPath: other.path))
        }

        @Test func aFailureOffersThePhonesModel() async throws {
            let (model, _) = model(.failing)
            model.importCapture(from: try objectCapture())
            await model.waitForCapture()
            guard case .failed(_, let fallback)? = model.captureSheet?.phase else {
                Issue.record("not failed: \(String(describing: model.captureSheet?.phase))")
                return
            }
            #expect(fallback?.lastPathComponent == "Made-up Chair.usdz")
            model.useFallbackModel()
            await model.waitForCapture()
            let shown = try #require(placing(model))
            #expect(shown.isPhoneModel && shown.full == nil)
            await model.finishCapture()
            #expect(model.pieceSheet?.pendingModel?.full == nil)
            #expect(model.pieceSheet?.pendingModel?.isPhoneModel == true)
        }

        @Test func aCaptureWithoutTheModelOffersNothing() async throws {
            let (model, _) = model(.failing)
            model.importCapture(from: try objectCapture("Bare", withModel: false))
            await model.waitForCapture()
            guard case .failed(_, let fallback)? = model.captureSheet?.phase else {
                Issue.record("not failed")
                return
            }
            #expect(fallback == nil)
        }

        @Test func cancelStopsTheProcessingAndOneJobRunsAtATime() async throws {
            let (model, _) = model(.processing)
            model.importCapture(from: try objectCapture())
            for _ in 0..<200 {
                if case .processing(let progress)? = model.captureSheet?.phase, progress.fraction > 0 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            guard case .processing(let progress)? = model.captureSheet?.phase else {
                Issue.record("not processing")
                return
            }
            #expect(progress.skippedPhotos == 3)
            #expect(!model.canImportCapture)
            #expect(model.quitQuestion != nil)
            let folder = try #require(model.captureSheet?.workFolder)
            model.cancelCapture()
            await model.waitForCapture()
            #expect(model.captureSheet == nil && model.captureTask == nil)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            #expect(model.canImportCapture)
        }

        @Test func aModelIsPlacedWithoutProcessingAndReturnsToTheSheetItCameFrom() async throws {
            let (model, processor) = model(.done)
            let file = directory.appending(path: "made-up.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            model.openPiece("harbor-sofa")
            model.importCapture(from: file)
            #expect(model.pieceSheet == nil)
            await model.waitForCapture()
            #expect(processor.callCount == 0)
            await model.finishCapture()
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.pieceID == "harbor-sofa")
            #expect(sheet.pendingModel?.full == nil)
            // An existing piece's size is left as it is.
            #expect(
                sheet.form.text(.width)
                    == PieceForm(piece: model.pieces.first { $0.id == "harbor-sofa" }!, unit: sheet.form.unit).text(
                        .width))
        }

        @Test func aCanceledImportReturnsToThePieceSheet() async throws {
            let (model, _) = model(.done)
            let file = directory.appending(path: "made-up.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            model.openPiece("harbor-sofa")
            model.importCapture(from: file)
            await model.waitForCapture()
            model.cancelCapture()
            #expect(model.pieceSheet?.pieceID == "harbor-sofa")
        }

        @Test func somethingElseIsRefusedWithASentence() async throws {
            let (model, _) = model(.done)
            let text = directory.appending(path: "notes.txt")
            try Data("x".utf8).write(to: text)
            model.importCapture(from: text)
            #expect(model.captureSheet == nil)
            #expect(model.notice != nil)
        }

        @Test func withoutAProcessorTheSheetSaysSo() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.importCapture(from: try objectCapture())
            guard case .failed(_, let fallback)? = model.captureSheet?.phase else {
                Issue.record("not failed")
                return
            }
            #expect(fallback != nil)
        }

        // MARK: A capture over a sheet at work (decision 2007)

        private func madeUpModel() throws -> URL {
            let url = directory.appending(path: "made-up-chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: url)
            return url
        }

        /// A capture stops the description being read, and the sheet it returns to can be saved and says so.
        @Test(arguments: [true, false])
        func aSheetBackFromACaptureIsNotLeftReading(placed: Bool) async throws {
            let extractor = HeldExtractor(proposal: PieceFormProposal(name: "Made-up Loveseat"))
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            model.captureProcessor = StandInCaptureProcessor(.done)
            model.openNewPiece()
            let call = Task { await model.proposeFromDescription("Made-up Loveseat, 64\"W", modelName: "held") }
            for _ in 0..<500 where !extractor.started { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.pieceSheet?.isExtracting == true)
            model.importCapture(from: try madeUpModel())
            await model.waitForCapture()
            if placed { await model.finishCapture() } else { model.cancelCapture() }
            extractor.release()
            await call.value
            let sheet = try #require(model.pieceSheet)
            #expect(!sheet.isExtracting)
            #expect(sheet.extractionNotes == [PieceSheetText.readingStopped])
            #expect((sheet.pendingModel != nil) == placed)
        }

        @Test func aCaptureWaitsWhileTheSheetAddsAModel() {
            let (model, _) = model(.done)
            model.openPiece("harbor-sofa")
            #expect(model.canImportCapture)
            model.pieceSheet?.isAttaching = true
            #expect(!model.canImportCapture)
        }

        // MARK: Two models for one piece (decision 2012)

        private func pending(_ boxes: [SyntheticPieceModel.Box], named name: String) throws
            -> (pending: StudioModel.PendingModel, bytes: Data)
        {
            let folder = directory.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "\(name).usdz")
            try SyntheticPieceModel.write(boxes, to: file)
            let size = ItemSize(width: 2, depth: 1, height: 0.8)
            return (
                StudioModel.PendingModel(working: file, size: size, isPhoneModel: false, workFolder: folder),
                try Data(contentsOf: file)
            )
        }

        /// The model asked for last is the one the piece keeps, and deleting waits for every one of them, though another
        /// piece's is newer.
        @Test(arguments: [false, true])
        func aPiecesModelsLandInTheOrderAsked(thenDeleted: Bool) async throws {
            let (model, _) = model(.done)
            let sofa = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            let other = try #require(model.pieces.first { $0.id == "grand-sofa" })
            let first = try pending(SyntheticPieceModel.chair, named: "first")
            let second = try pending([SyntheticPieceModel.chair[0]], named: "second")
            let third = try pending(SyntheticPieceModel.chair, named: "third")
            #expect(first.bytes != second.bytes)
            model.startAttach(first.pending, to: sofa)
            model.startAttach(second.pending, to: sofa)
            model.startAttach(third.pending, to: other)
            #expect(model.isAttachingModel(to: sofa.id))
            if thenDeleted {
                await model.deletePiece(sofa.id)
                #expect(!model.pieces.contains { $0.id == sofa.id })
                #expect(!model.isAttachingModel(to: sofa.id))
                #expect(model.notice == nil)
                #expect(model.attachProblems[sofa.id] == nil)
                await model.waitForPendingAttach()
            } else {
                await model.attaches[sofa.id]?.task.value
                await model.waitForPendingAttach()
                let stored = try #require(try model.pieceCatalog.piece(sofa.id))
                #expect(try Data(contentsOf: model.pieceCatalog.modelURL(for: stored).get()) == second.bytes)
            }
            #expect(model.attaches.isEmpty && model.attachesUnderWay == 0)
        }

    }
#endif
