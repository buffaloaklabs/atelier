#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierTestSupport
    import AtelierUSD
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// The anchored session over a made-up headset (decision 526): pairing, a send for each committed edit, and the
    /// session's end.
    @MainActor
    final class StudioAnchoredTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// The window over `variant`, the anchored destination chosen, and the stand-in in `mode`.
        private func open(
            _ variant: String = "good", viewer mode: StandInAnchoredViewer.Mode = .paired
        ) async -> (StudioModel, StandInAnchoredViewer) {
            let model = StudioModel(house: house, playbook: nil)
            let viewer = StandInAnchoredViewer(mode)
            model.makeAnchoredViewer = { viewer }
            model.makeSpatialSender = { StandInSpatialPreview(.none) }
            model.sendOptions.set(true, forKey: StudioModel.sendAnchoredKey)
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return (model, viewer)
        }

        /// The window with the anchored session on and the sheet down, ready for edits.
        private func onAir(_ variant: String = "good") async throws -> (StudioModel, StandInAnchoredViewer) {
            let (model, viewer) = await open(variant)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            await model.waitForAnchoredSends()
            model.dismissSend()
            return (model, viewer)
        }

        private func nudge(_ model: StudioModel) async {
            model.selectedItemID = "armchair-1"
            await model.nudgeSelected(by: Vec2(x: 0, z: -Length.metersPerInch))
        }

        @Test func anAnchoredSendPairsFirstWhenUnpaired() async {
            let (model, viewer) = await open(viewer: .unpaired)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .pairing(error: nil))
            await model.submitPairingCode("123 456")
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 1)
            #expect(model.anchoredSession?.headsetName == StandInAnchoredViewer.deviceWords)
        }

        /// Unpair Vision Pro with nothing paired says so, and an unpairing that worked does not (decision 1970).
        @Test func unpairingWithNothingPairedSaysSo() async {
            let (model, _) = await open(viewer: .unpaired)
            model.unpairVisionPro()
            #expect(model.notice?.message == "No Vision Pro is paired.")
            let (paired, viewer) = await open(viewer: .paired)
            paired.unpairVisionPro()
            #expect(paired.notice == nil && viewer.pairedName == nil)
        }

        @Test func aWrongCodeSaysSoAndKeepsAsking() async {
            let (model, _) = await open(viewer: .unpaired)
            await model.sendToVisionPro()
            await model.submitPairingCode("654321")
            #expect(model.sendState?.phase == .pairing(error: SendSheetText.wrongCode))
            #expect(model.anchoredSession == nil)
        }

        @Test func aMalformedCodeIsRefusedWithoutTryingIt() async {
            let (model, viewer) = await open(viewer: .unpaired)
            await model.sendToVisionPro()
            await model.submitPairingCode("12a456")
            #expect(model.sendState?.phase == .pairing(error: SendSheetText.malformedCode))
            #expect(viewer.pairAttempts == 0)
        }

        @Test func aCommittedEditIsSentWhileTheSessionIsOn() async throws {
            let (model, viewer) = try await onAir()
            await nudge(model)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.layout == model.session?.layout)
        }

        @Test func anUndoIsSentToo() async throws {
            let (model, viewer) = try await onAir()
            let start = try #require(model.session?.layout)
            await nudge(model)
            await model.undo()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.last?.layout == start)
        }

        @Test func aDragSendsOnlyOnRelease() async throws {
            let (model, viewer) = try await onAir()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            for step in 1...3 { model.drag(to: start + Vec2(x: 0.01 * Double(step), z: 0)) }
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 1)
            await model.endDrag()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.layout == model.session?.layout)
        }

        @Test func aBurstOfEditsSendsTheLatestLast() async throws {
            let (model, viewer) = try await onAir()
            viewer.holdsSends = true
            model.selectedItemID = "armchair-1"
            for _ in 0..<5 { await model.nudgeSelected(by: Vec2(x: 0, z: -Length.metersPerInch)) }
            viewer.releaseSends()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 3)
            #expect(viewer.sent.last?.layout == model.session?.layout)
        }

        @Test func stopSendsNothingMore() async throws {
            let (model, viewer) = try await onAir()
            await model.stopAnchoredSession()
            #expect(model.anchoredSession == nil)
            #expect(viewer.stops == 1)
            await nudge(model)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 1)
        }

        @Test func choosingAnotherLayoutSendsIt() async throws {
            let (model, viewer) = try await onAir()
            model.selectVariant("no-lamps")
            await model.waitForAnchoredSends()
            #expect(viewer.sent.last?.name.hasSuffix("no-lamps") == true)
            #expect(model.anchoredSession?.variant == "no-lamps")
        }

        @Test func choosingAnotherRoomEndsTheSession() async throws {
            let (model, viewer) = try await onAir()
            model.selectRoom("bedroom-rect")
            #expect(model.anchoredSession == nil)
            #expect(model.notice?.message == SendSheetText.anotherRoomEnded(StandInAnchoredViewer.deviceWords))
            await nudge(model)
            #expect(viewer.sent.count == 1)
        }

        @Test func anAnsweredRoomIsSentAgain() async throws {
            let (model, viewer) = try await onAir()
            var room = try #require(model.session?.room.room)
            room.ceilingHeight += 0.1
            await model.roomChanged(to: try PreparedRoom(room), slug: "living-rect")
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.room.ceilingHeight == room.ceilingHeight)
        }

        /// Raises the room's ceiling as another Mac would, and returns its new height.
        private func anotherMacRaisesTheCeiling() throws -> Double {
            let other = try house.store(forRoom: "living-rect")
            let room = try other.room()
            let answer = RoomAnswer.ceilingHeight(room.ceilingHeight + 0.1)
            try other.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            return try other.room().ceilingHeight
        }

        private func post(_ change: HouseChange, to model: StudioModel) async {
            model.houseChanged(change)
            await model.waitForHouseChanges()
            await model.waitForAnchoredSends()
        }

        /// A room read again from its files is sent, on the layout it was on (decision 1985).
        @Test func aRoomReadAgainIsSentAgain() async throws {
            let (model, viewer) = try await onAir()
            await post(.room(slug: "living-rect"), to: model)
            #expect(viewer.sent.count == 1)
            let ceiling = try anotherMacRaisesTheCeiling()
            await post(.room(slug: "living-rect"), to: model)
            #expect(model.anchoredSession?.variant == "good")
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.room.ceilingHeight == ceiling)
        }

        /// A room changed while the import mode was up, as an update from a newer plan changes it, is sent when the mode
        /// ends (decision 1985).
        @Test func aRoomChangedInTheImportModeIsSentAtItsEnd() async throws {
            let (model, viewer) = try await onAir()
            model.annotateRoom("living-rect")
            let ceiling = try anotherMacRaisesTheCeiling()
            await post(.room(slug: "living-rect"), to: model)
            #expect(viewer.sent.count == 1)
            model.endImport()
            await model.waitForAnchoredSends()
            #expect(model.anchoredSession != nil)
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.room.ceilingHeight == ceiling)
        }

        /// The scene carries the layout's name, so a new one is sent, given here or on another Mac (decision 1985).
        @Test func aRenamedLayoutIsSentAgain() async throws {
            let (model, viewer) = try await onAir()
            model.openRenameLayout()
            #expect(await model.renameLayout(to: "Reading corner"))
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.name.hasSuffix("Reading corner") == true)
            try house.store(forRoom: "living-rect").renameVariant("good", to: "Cozy")
            await post(.room(slug: "living-rect"), to: model)
            #expect(viewer.sent.count == 3)
            #expect(viewer.sent.last?.name.hasSuffix("Cozy") == true)
        }

        /// A model given to a piece in the room is sent, and so is one that replaces it under the same name (decision
        /// 1986).
        @Test func aPiecesModelAddedOrReplacedIsSentAgain() async throws {
            let (model, viewer) = try await onAir()
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            await model.apply(.setPiece(itemID: "reading-chair-1", piece: PieceAssignment(piece)))
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.last?.pieceModels.isEmpty == true)

            let file = house.url.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            await model.attachModel(from: file, to: piece.id)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 3)
            let first = viewer.sent.last?.pieceModels
            #expect(first?.keys.contains(piece.id) == true)

            let better = house.url.appending(path: "better-chair.usdz")
            try SyntheticPieceModel.write([SyntheticPieceModel.chair[0]], to: better)
            await model.attachModel(from: better, to: piece.id)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 4)
            #expect(viewer.sent.last?.pieceModels == first)

            model.reloadPieces(readingPlacements: false)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 4)
        }

        /// A failed send ends the session on both ends, not on the Mac's alone (decision 1989).
        @Test func aFailedSendClosesTheLink() async throws {
            let (model, viewer) = try await onAir()
            viewer.holdsSends = true
            await nudge(model)
            try await Wait.until("the edit to be sent") { viewer.sent.count >= 2 }
            let sender = try #require(model.anchoredSender)
            viewer.releaseSends(failing: 1)
            await sender.waitUntilIdle()
            #expect(model.anchoredSession == nil)
            #expect(viewer.stops == 1)
            #expect(!viewer.isConnected)
            #expect(
                model.notice?.message
                    == SendSheetText.sessionEnded(
                        StandInAnchoredViewer.deviceWords, StandInAnchoredViewer.lateFailureWords))
        }

        @Test func theHeadsetLeavingEndsTheSessionWithANotice() async throws {
            let (model, viewer) = try await onAir()
            viewer.endFromHeadset()
            #expect(model.anchoredSession == nil)
            #expect(
                model.notice?.message
                    == SendSheetText.sessionEnded(StandInAnchoredViewer.deviceWords, StandInAnchoredViewer.endedWords))
        }

        @Test func noHeadsetSaysToOpenDrawingRoom() async {
            let (model, _) = await open(viewer: .none)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .noAnchoredHeadset)
            #expect(model.anchoredSession == nil)
        }

        /// Once Drawing Room is open on the headset, Try Again connects from the same sheet (decision 1826).
        @Test func tryAgainConnectsOnceTheHeadsetIsThere() async {
            let (model, viewer) = await open(viewer: .none)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .noAnchoredHeadset && model.canSendAgain)
            viewer.mode = .paired
            await model.sendAgain()
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            #expect(!model.canSendAgain)
            await model.waitForAnchoredSends()
            await model.sendAgain()
            #expect(viewer.stops == 0 && viewer.sent.count == 1)
        }

        @Test func aHangingConnectionCanBeCanceled() async throws {
            let (model, _) = await open(viewer: .hanging)
            let send = Task { await model.sendToVisionPro() }
            try await Wait.until("the send to connect") { model.sendState?.phase == .connecting }
            model.cancelSend()
            try await Wait.value(of: send, "the canceled send to end")
            #expect(model.sendState?.phase == .canceled)
            #expect(model.anchoredSession == nil)
        }

        @Test func tryAgainBeforeTheCanceledConnectionEndsKeepsTheNewOne() async throws {
            let (model, viewer) = await open(viewer: .hanging)
            let send = Task { await model.sendToVisionPro() }
            try await Wait.until("the send to connect") { model.anchoredTask != nil }
            model.cancelSend()
            viewer.mode = .paired
            await model.sendAgain()
            try await Wait.value(of: send, "the canceled send to end")
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            #expect(model.anchoredSession != nil && viewer.stops == 0)
        }

        @Test func anInvalidLayoutIsAskedAboutOnceThenSent() async throws {
            let (model, viewer) = await open("chair-in-door-swing")
            await model.sendToVisionPro()
            guard case .confirmingInvalid = model.sendState?.phase else {
                Issue.record("expected the invalid question first")
                return
            }
            #expect(viewer.sent.isEmpty)
            await model.sendAnyway()
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            model.dismissSend()
            await nudge(model)
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 2)
            #expect(viewer.sent.allSatisfy { $0.invalidSummary != nil })
        }

        @Test func theDestinationIsRemembered() async throws {
            let (model, _) = await open()
            model.sendOptions.set(false, forKey: StudioModel.sendAnchoredKey)
            await model.sendToVisionPro()
            #expect(model.sendState?.destination == .applesViewer)
            await model.chooseDestination(.anchored)
            #expect(model.sendOptions.bool(forKey: StudioModel.sendAnchoredKey) == true)
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            await model.chooseDestination(.applesViewer)
            #expect(model.anchoredSession == nil)
            #expect(model.sendOptions.bool(forKey: StudioModel.sendAnchoredKey) == false)
            #expect(model.sendState?.phase == .noHeadset)
        }

        @Test func aStudioModelReachesNothingUntilTold() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.sendOptions.set(true, forKey: StudioModel.sendAnchoredKey)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .failed(StandInAnchoredViewer.failureWords))
            #expect(model.anchoredViewerIfMade is StandInAnchoredViewer)
        }

        @Test func closingTheWindowStopsTheSession() async throws {
            let (model, viewer) = try await onAir()
            #expect(model.hasSendSession)
            await model.closeSendSession(bound: .seconds(1))
            #expect(model.anchoredSession == nil)
            #expect(viewer.stops == 1)
            #expect(!model.hasSendSession)
        }

        @Test func quittingClosesTheSessionThenReplies() async throws {
            let (model, viewer) = try await onAir()
            let replied = Mutex<Bool?>(nil)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false },
                reply: { quit in replied.withLock { $0 = quit } })
            #expect(answer == .terminateLater)
            for _ in 0..<500 where replied.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.withLock { $0 } == true)
            #expect(viewer.stops == 1)
        }

        /// A send of an ended session that fails late ends nothing of the session after it (decision 532).
        @Test func aLateFailureOfAnOldSendEndsNothingNow() async throws {
            let (model, viewer) = try await onAir()
            viewer.holdsSends = true
            await nudge(model)
            await model.stopAnchoredSession()
            viewer.holdsSends = true
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
            viewer.releaseSends(failing: 1)
            await model.waitForAnchoredSends()
            try await Task.sleep(for: .milliseconds(50))
            #expect(model.anchoredSession != nil)
            #expect(model.sendState?.phase == .anchored(StandInAnchoredViewer.deviceWords))
        }

        @Test func anchoredWordsAreTheSheets() {
            #expect(SendSheetText.applesViewer == "In Apple's viewer")
            #expect(SendSheetText.anchored == "Anchored in the room")
            #expect(
                SendSheetText.pairingPrompt
                    == "In Drawing Room on your Vision Pro, choose Pair with a Mac, or Pair with Another Mac. Then type "
                    + "the six-digit code it shows.")
            #expect(
                SendSheetText.wrongCode == "That code did not match. Check the code on the Vision Pro and try again.")
            #expect(SendSheetText.malformedCode == "Type the six digits Drawing Room shows on your Vision Pro.")
            #expect(
                SendSheetText.pairingNotOffered
                    == "The Vision Pro is not offering pairing. In Drawing Room on it, choose Pair with a Mac, or Pair with "
                    + "Another Mac.")
            #expect(
                SendSheetText.noAnchoredHeadset
                    == "No Vision Pro running Drawing Room was found on this network. Open Drawing Room on your Vision Pro."
            )
            #expect(
                SendSheetText.anchoredDetail("Made-up Vision Pro")
                    == "Each edit you commit is shown on Made-up Vision Pro while the session is on. Stop ends it.")
        }

        // MARK: Finishes (decision 846)

        /// A made-up image stored in the house's `images/`, `fill` its bytes.
        private func storedImage(_ fill: UInt8) throws -> SurfaceImage {
            try SurfaceImageLibrary(house: house).store(
                PreparedSurfaceImage(
                    bytes: Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: fill, count: 20), fileExtension: .png,
                    pixelWidth: 1, pixelHeight: 1))
        }

        private func propose(_ model: StudioModel, wall: String = "wall-2", _ finish: SurfaceFinish) async {
            await model.setProposedSurfaces(
                RoomSurfaces(wallFinishes: [WallFinish(wallID: wall, finish: finish)]),
                replacing: model.proposedSurfaces)
            await model.waitForAnchoredSends()
        }

        private static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)

        @Test func aSendCarriesTheProposalsImages() async throws {
            let (model, viewer) = try await onAir()
            let image = try storedImage(1)
            await propose(model, SurfaceFinish(kind: .other, source: .image, image: image))
            let sent = try #require(viewer.sent.last)
            #expect(viewer.sent.count == 2)
            #expect(Set(sent.imageFiles.keys) == [image.fileName])
            #expect(sent.layout.proposedSurfaces?.wallFinishes.first?.finish.image == image)
        }

        @Test func aRugPiecesImageChangeSendsAgain() async throws {
            let (model, viewer) = try await onAir()
            let rug = try #require(model.session?.layout.item("rug-1"))
            let image = try storedImage(2)
            let piece = try PieceCatalog(house: house).add(
                PieceDraft(
                    name: "Made-up Wool Rug", kind: .rug, size: rug.size, status: .considering, surfaceImage: image))
            model.reloadPieces(readingPlacements: false)
            model.selectedItemID = "rug-1"
            await model.usePiece(piece.id)
            await model.waitForQueuedCommits()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.last?.pieceImages == [piece.id: image])
            let count = viewer.sent.count
            await model.turnRugImage()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == count + 1)
            #expect(viewer.sent.last?.pieceImages == [piece.id: image.turned()])
        }

        @Test func anUnchangedSceneIsStillSkipped() async throws {
            let (model, viewer) = try await onAir()
            model.anchoredPiecesChanged()
            model.anchoredPiecesChanged()
            await model.waitForAnchoredSends()
            #expect(viewer.sent.count == 1)
        }

        @Test func anOlderHeadsetIsSaid() async throws {
            let (model, viewer) = await open()
            viewer.drawsFinishes = false
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            model.dismissSend()
            // Nothing to paint: nothing to say.
            #expect(model.anchoredFinishesNote == nil)
            await propose(model, Self.green)
            #expect(model.anchoredFinishesNote == StudioModel.olderHeadsetNote)
            await model.setProposedSurfaces(nil, replacing: model.proposedSurfaces)
            await model.waitForAnchoredSends()
            #expect(model.anchoredFinishesNote == nil)
            await propose(model, Self.green)
            #expect(model.anchoredFinishesNote != nil)
            await model.stopAnchoredSession()
            #expect(model.anchoredFinishesNote == nil)
        }

        @Test func aNewHeadsetSaysNothing() async throws {
            let (model, _) = try await onAir()
            await propose(model, Self.green)
            #expect(model.anchoredFinishesNote == nil)
        }

        @Test func imagesAreAskedOfICloudOncePerSetOfNames() async throws {
            let (model, viewer) = await open()
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            let first = try storedImage(3)
            let second = try storedImage(4)
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            model.dismissSend()
            // No image named at the start: nothing asked.
            #expect(cloud.downloadedFiles.isEmpty)
            await propose(model, SurfaceFinish(kind: .other, source: .image, image: first))
            let folder = house.url.appending(path: "images")
            #expect(cloud.downloadedFiles == [[folder.appending(path: first.fileName)]])
            await nudge(model)
            await model.waitForAnchoredSends()
            #expect(cloud.downloadedFiles.count == 1)
            await propose(model, wall: "wall-3", SurfaceFinish(kind: .other, source: .image, image: second))
            #expect(cloud.downloadedFiles.count == 2)
            #expect(cloud.downloadedFiles.last == [folder.appending(path: second.fileName)])
            #expect(viewer.sent.last.map { Set($0.imageFiles.keys) } == [second.fileName])
        }

        /// `image` tiled in a made-up half-meter straight repeat cut from itself.
        private func tiled(_ image: SurfaceImage) -> SurfaceImage {
            var copy = image
            copy.tile = SurfaceTile(
                width: 0.5, height: 0.5, match: .straight, repeatWidth: 0.5, repeatHeight: 0.5, widthSource: .page,
                heightSource: .page,
                original: SurfaceTile.Original(
                    digest: image.digest, fileExtension: image.fileExtension, pixelWidth: 1, pixelHeight: 1),
                crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 1, height: 1))
            return copy
        }

        /// The stripped scene names no floor image and no tiled image, so iCloud Drive is not asked for them
        /// (decision 1186).
        @Test func theFloorsAndTiledImagesAreNotAskedOfICloud() async throws {
            let (model, _) = await open()
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            model.dismissSend()
            let floor = try storedImage(6)
            let wall = tiled(try storedImage(7))
            await model.setProposedSurfaces(
                RoomSurfaces(
                    floor: SurfaceFinish(kind: .wood, source: .image, image: floor),
                    wallFinishes: [
                        WallFinish(
                            wallID: "wall-2",
                            finish: SurfaceFinish(
                                kind: .paint, source: .image, image: wall))
                    ]),
                replacing: model.proposedSurfaces)
            await model.waitForAnchoredSends()
            #expect(cloud.downloadedFiles.isEmpty)
            let stretched = try storedImage(8)
            await propose(model, wall: "wall-3", SurfaceFinish(kind: .other, source: .image, image: stretched))
            #expect(
                cloud.downloadedFiles == [[house.url.appending(path: "images").appending(path: stretched.fileName)]])
        }

        /// A proposal whose only look is a tiled image is not painted by the headset, so an older headset is not told
        /// it cannot show it (decision 1186).
        @Test func aTiledImageAloneIsNotPaint() async throws {
            let (model, viewer) = await open()
            viewer.drawsFinishes = false
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            model.dismissSend()
            let image = tiled(try storedImage(9))
            await propose(model, SurfaceFinish(kind: .paint, source: .image, image: image))
            #expect(model.anchoredFinishesNote == nil)
            await propose(
                model, SurfaceFinish(kind: .paint, color: LabColor(l: 80, a: 2, b: 12), source: .lab, image: image))
            #expect(model.anchoredFinishesNote == StudioModel.olderHeadsetNote)
        }

        @Test func aSessionStartAsksForTheImagesAlreadyNamed() async throws {
            let (model, _) = await open()
            let image = try storedImage(5)
            await model.setProposedSurfaces(
                RoomSurfaces(walls: SurfaceFinish(kind: .other, source: .image, image: image)),
                replacing: model.proposedSurfaces)
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            await model.sendToVisionPro()
            await model.waitForAnchoredSends()
            #expect(cloud.downloadedFiles == [[house.url.appending(path: "images").appending(path: image.fileName)]])
        }

        @Test func theToolbarNamesTheHeadset() {
            #expect(SendSheetText.toolbarWords("Made-up Vision Pro") == "In the room on Made-up Vision Pro")
        }
    }
#endif
