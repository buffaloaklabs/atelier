#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierTestSupport
    import AtelierUSD
    import AppKit
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing
    import USDKit

    @testable import AtelierStudioUI

    /// Send to Vision Pro and Export USDZ… over a fixture house in a temporary folder, with a stand-in headset, so the
    /// files stay in the test's folder and nothing reaches a device (decisions 392 to 394).
    @MainActor
    final class StudioVisionTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(
            _ variant: String = "good", headset mode: StandInSpatialPreview.Mode = .connected
        ) async -> (StudioModel, StandInSpatialPreview) {
            let model = StudioModel(house: house, playbook: nil)
            let sender = StandInSpatialPreview(mode)
            model.makeSpatialSender = { sender }
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return (model, sender)
        }

        private var exported: URL {
            house.url.appending(path: "exports/living-rect/good.usdz")
        }

        /// Whether the file at `url` holds a prim at `path`. The stage is held while the prim is asked, since a prim
        /// does not keep its stage alive.
        private func hasPrim(_ path: String, in url: URL) throws -> Bool {
            try USDWork.exclusively { () throws in
                let stage = try USDStage.open(url)
                return withExtendedLifetime(stage) { stage.prim(at: USDLayer.Path(path)).isValid }
            }
        }

        @Test func sendingExportsWithACeilingAndSends() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            let state = try #require(model.sendState)
            #expect(state.phase == .sent(SendResult(route: .usdStage, device: "Made-up Vision Pro")))
            #expect(state.file == exported)
            #expect(FileManager.default.fileExists(atPath: exported.path))
            #expect(try hasPrim("/Room/Ceiling", in: exported))
            #expect(sender.sent.count == 1)
            #expect(sender.sent.first?.options.includeCeiling == true)
            #expect(sender.sent.first?.file == exported)
            #expect(model.hasSendSession)
            // Tests never open Quick Look's panel.
            #expect(model.quickLookURL == nil)
        }

        @Test func withoutAHeadsetTheFileIsKept() async throws {
            let (model, _) = await open(headset: .none)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .noHeadset)
            #expect(model.sendState?.file == exported)
            #expect(FileManager.default.fileExists(atPath: exported.path))
            #expect(!model.hasSendSession)
        }

        @Test func choosingAVisionProAfterNoHeadsetSendsToIt() async throws {
            let (model, sender) = await open(headset: .none)
            await model.sendToVisionPro()
            await model.chooseVisionPro()
            #expect(model.sendState?.phase == .sent(SendResult(route: .usdStage, device: "Made-up Vision Pro")))
            #expect(sender.sent.count == 1)
            #expect(!model.showsDevicePicker)
        }

        @Test func aFailedSendKeepsTheFile() async throws {
            let (model, _) = await open(headset: .failing)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .failed(StandInSpatialPreview.failureWords))
            #expect(FileManager.default.fileExists(atPath: exported.path))
        }

        @Test func anInvalidLayoutAsksFirst() async throws {
            let (model, sender) = await open("chair-in-door-swing")
            await model.sendToVisionPro()
            let name = RuleCatalog.displayName(of: DoorSwingClearRule().id)
            #expect(model.sendState?.phase == .confirmingInvalid("fails 1 hard rule (\(name))"))
            let file = house.url.appending(path: "exports/living-rect/chair-in-door-swing.usdz")
            #expect(!FileManager.default.fileExists(atPath: file.path))
            #expect(sender.sent.isEmpty)
            await model.sendAnyway()
            #expect(FileManager.default.fileExists(atPath: file.path))
            #expect(model.sendState?.invalidBanner?.contains(name) == true)
            #expect(sender.sent.count == 1)
        }

        @Test func cancelingTheQuestionWritesNothing() async throws {
            let (model, sender) = await open("chair-in-door-swing")
            await model.sendToVisionPro()
            model.dismissSend()
            #expect(model.sendState == nil)
            #expect(sender.sent.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: house.url.appending(path: "exports").path))
        }

        @Test func sendingSendsTheLayoutAsItStands() async throws {
            let (model, sender) = await open()
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.325, z: 3.325)))
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .sent(SendResult(route: .usdStage, device: "Made-up Vision Pro")))
            let sent = try #require(sender.sent.first)
            #expect(sent.layout.item("armchair-1")?.position == Vec2(x: 3.325, z: 3.325))
            try USDWork.exclusively { () throws in
                let stage = try USDStage.open(exported)
                // USD's row-vector matrices keep the translation in the last row.
                let local = try #require(stage.prim(at: USDLayer.Path("/Room/Items/armchair_1")).transform())
                #expect(abs(local[3][0] - 3.325) < 1e-9)
                #expect(abs(local[3][2] - 3.325) < 1e-9)
                withExtendedLifetime(stage) {}
            }
        }

        @Test func togglingTheCeilingExportsAgain() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            await model.setSendOptions(includeCeiling: false)
            #expect(model.sendState?.includeCeiling == false)
            #expect(!(try hasPrim("/Room/Ceiling", in: exported)))
            #expect(sender.sent.count == 2)
            #expect(sender.sent.last?.options.includeCeiling == false)
            #expect(sender.closedSessions == 1)
            // Remembered for the next send.
            model.dismissSend()
            await model.sendToVisionPro()
            #expect(model.sendState?.includeCeiling == false)
        }

        @Test func quickLookOpensOnlyWhenAskedAndClosesBeforeTheFileIsReplaced() async throws {
            let (model, _) = await open()
            await model.sendToVisionPro()
            #expect(model.quickLookURL == nil)
            model.quickLookURL = exported
            await model.setSendOptions(includeCeiling: false)
            #expect(model.quickLookURL == nil)
            #expect(model.sendState?.phase == .sent(SendResult(route: .usdStage, device: "Made-up Vision Pro")))
        }

        @Test func seeThroughWallsDrawTheWallsAtTheCheckpointsOpacity() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            await model.setSendOptions(seeThroughWalls: true)
            #expect(sender.sent.last?.options.wallOpacity == 0.4)
        }

        @Test func dismissingTheSheetKeepsTheSession() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            model.dismissSend()
            #expect(model.sendState == nil)
            #expect(model.hasSendSession)
            #expect(sender.closedSessions == 0)
        }

        @Test func anotherSheetHoldsTheSend() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            #expect(!model.canSend)
            #expect(!model.canDesign || model.designBlock != nil)
            model.dismissSend()
            #expect(model.canSend)
            #expect(sender.sent.count == 1)
        }

        @Test func exportUSDZWritesWhereAsked() async throws {
            let (model, sender) = await open()
            let url = try temporaryDirectory().appending(path: "living-rect-good.usdz")
            #expect(await model.exportUSDZ(to: url))
            #expect(try hasPrim("/Room/Ceiling", in: url))
            #expect(model.notice == StudioModel.Notice(message: "Exported living-rect-good.usdz.", revealedFile: url))
            #expect(sender.sent.isEmpty)
            #expect(!model.hasSendSession)
        }

        /// A wall image another Mac added: the send asks iCloud Drive for that image by name before it writes the file, and a
        /// download that fails still sends, the wall in its color with a note (decision 825).
        @Test(arguments: [false, true])
        func theSendAsksTheCloudForImagesFirst(failing: Bool) async throws {
            let image = SurfaceImage(digest: String(repeating: "7", count: 64), fileExtension: .png)
            let store = try house.store(forRoom: "living-rect")
            let room = try store.room()
            var imaged = room
            imaged.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: image))
            try store.replaceRoom(
                with: imaged, expecting: room,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .surfaces(imaged.surfaces), actor: .user))
            let (model, sender) = await open()
            let file = exported
            let fileExisted = Mutex<Bool?>(nil)
            let cloud = StandInCloudFiles(failure: failing ? .failed(path: "images", reason: "Made-up failure") : nil) {
                _ in
                fileExisted.withLock { $0 = FileManager.default.fileExists(atPath: file.path) }
            }
            model.houseCloud = cloud
            await model.sendToVisionPro()
            // Only the image the export names, never the whole folder (the review's finding 2).
            #expect(cloud.downloadedFiles == [[house.url.appending(path: "images").appending(path: image.fileName)]])
            #expect(cloud.downloaded.isEmpty)
            if !failing { #expect(fileExisted.withLock { $0 } == false) }
            #expect(sender.sent.count == 1)
            #expect(model.sendState?.notes.contains { $0.contains("is not on this Mac") } == true)
        }

        @Test func aSendWithoutImagesAsksNothing() async throws {
            let (model, _) = await open()
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            await model.sendToVisionPro()
            #expect(cloud.downloaded.isEmpty && cloud.downloadedFiles.isEmpty)
        }

        @Test func aFailedExportSaysWhy() async throws {
            let (model, _) = await open()
            let url = try temporaryDirectory().appending(path: "missing/living-rect-good.usdz")
            #expect(!(await model.exportUSDZ(to: url)))
            #expect(model.notice?.message.contains("could not be written") == true)
        }

        /// A file that could not be written is written and sent by Try Again, once it can be (decision 1826).
        @Test func tryAgainWritesTheFileThatFailed() async throws {
            let (model, _) = await open()
            let folder = house.url.appending(path: "exports")
            try? FileManager.default.removeItem(at: folder)
            try Data().write(to: folder)
            await model.sendToVisionPro()
            guard case .exportFailed? = model.sendState?.phase else {
                Issue.record("expected the export to fail, got \(String(describing: model.sendState?.phase))")
                return
            }
            #expect(model.canSendAgain)
            try FileManager.default.removeItem(at: folder)
            await model.sendAgain()
            guard case .sent? = model.sendState?.phase else {
                Issue.record("expected the send, got \(String(describing: model.sendState?.phase))")
                return
            }
            #expect(!model.canSendAgain)
        }

        @Test func closingTheWindowClosesTheSession() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(), confirm: { _ in false }, quit: {})
            #expect(closes)
            for _ in 0..<500 where sender.hasSession { try await Task.sleep(for: .milliseconds(10)) }
            #expect(sender.closedSessions == 1)
            #expect(!model.hasSendSession)
        }

        @Test func quittingClosesTheSessionBeforeReplying() async throws {
            let (model, sender) = await open()
            await model.sendToVisionPro()
            let asked = Mutex(false)
            let replied = Mutex<Bool?>(nil)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(),
                confirm: { _ in
                    asked.withLock { $0 = true }
                    return false
                },
                reply: { quit in
                    // The session is closed before the reply.
                    #expect(!sender.hasSession)
                    replied.withLock { $0 = quit }
                })
            #expect(answer == .terminateLater)
            for _ in 0..<500 where replied.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.withLock { $0 } == true)
            #expect(sender.closedSessions == 1)
            // An open session alone is not worth a question: the headset's daemon ends it when the app exits.
            #expect(!asked.withLock { $0 })
        }

        @Test func cancelEndsASendThatHangs() async throws {
            let (model, _) = await open(headset: .hanging)
            let sending = Task { await model.sendToVisionPro() }
            try await Wait.until("the send to start") { model.sendState?.phase == .sending }
            model.cancelSend()
            #expect(model.sendState?.phase == .canceled)
            try await Wait.value(of: sending, "the canceled send to end")
            let state = try #require(model.sendState)
            #expect(state.phase == .canceled)
            #expect(state.file == exported)
            #expect(!state.isBusy)
            model.dismissSend()
            #expect(model.sendState == nil)
        }

        @Test func closingTheWindowEndsASendUnderWay() async throws {
            let (model, _) = await open(headset: .hanging)
            let sending = Task { await model.sendToVisionPro() }
            try await Wait.until("the send to start") { model.sendState?.phase == .sending }
            await model.closeSendSession()
            try await Wait.value(of: sending, "the send to end with the window")
            #expect(model.sendState?.phase == .canceled)
        }

        @Test func aSendThatConnectsAfterItsCancelIsClosed() async throws {
            let (model, _) = await open()
            let sender = LateSender()
            model.makeSpatialSender = { sender }
            let sending = Task { await model.sendToVisionPro() }
            try await Wait.until("the send to start") { sender.isSending }
            model.cancelSend()
            sender.connect()
            try await Wait.value(of: sending, "the canceled send to end")
            #expect(sender.closedSessions == 1)
            #expect(!sender.hasSession)
            #expect(model.sendState?.phase == .canceled)
        }

        @Test func theSendSheetHoldsTheLayoutsEditsAndChoices() async throws {
            let (model, _) = await open(headset: .none)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.325, z: 3.325)))
            model.selectedItemID = "armchair-1"
            #expect(model.canRemoveSelection && model.canChooseLayout && model.canOpenNewPiece && !model.editsAreOff)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .noHeadset)
            #expect(!model.canRemoveSelection)
            #expect(!model.canChooseLayout)
            #expect(!model.canOpenNewPiece)
            #expect(model.editsAreOff)
            await model.requestUndo().value
            #expect(model.session?.layout.item("armchair-1")?.position == Vec2(x: 3.325, z: 3.325))
            model.openNewPiece()
            #expect(model.pieceSheet == nil)
            model.dismissSend()
            #expect(model.canRemoveSelection && model.canChooseLayout && model.canOpenNewPiece && !model.editsAreOff)
        }

        @Test func aModelReachesNoHeadsetAndKeepsNoSettingUntilTheAppSaysSo() async throws {
            let model = StudioModel(house: house, playbook: nil)
            #expect(!model.sendOptions.isPersistent)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .failed(StandInSpatialPreview.failureWords))
            #expect(!model.usesSystemPicker)
        }

        @Test func forgetVisionProDeletesTheRememberedOne() async throws {
            let (model, _) = await open()
            #expect(!model.remembersVisionPro)
            let remembered = RememberedVisionPro(
                url: house.url.appending(path: "made-up-data/vision-pro/endpoint.json"))
            try remembered.remember(["id": "made-up"])
            model.rememberedVisionPro = remembered
            #expect(model.remembersVisionPro)
            model.forgetVisionPro()
            #expect(!model.remembersVisionPro)
            #expect(!FileManager.default.fileExists(atPath: remembered.url.path))
        }

        @Test func makingASenderThatPicksTellsTheSheet() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.makeSpatialSender = { PickingSender() }
            let changed = Mutex(false)
            withObservationTracking {
                _ = model.usesSystemPicker
            } onChange: {
                changed.withLock { $0 = true }
            }
            _ = model.spatialSender()
            #expect(changed.withLock { $0 })
            #expect(model.usesSystemPicker)
        }

        @Test func quittingWithNoSessionQuitsAtOnce() async throws {
            let (model, _) = await open()
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false }, reply: { _ in })
            #expect(answer == .terminateNow)
        }

        @Test func noSenderIsMadeUntilTheFirstSend() async throws {
            let model = StudioModel(house: house, playbook: nil)
            let made = Mutex(0)
            model.makeSpatialSender = {
                made.withLock { $0 += 1 }
                return StandInSpatialPreview(.connected)
            }
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            #expect(!model.hasSendSession)
            #expect(made.withLock { $0 } == 0)
            await model.sendToVisionPro()
            #expect(made.withLock { $0 } == 1)
        }

        @Test func everyPhaseOfTheSheetLaysOut() async throws {
            let (model, _) = await open()
            await model.sendToVisionPro()
            let base = try #require(model.sendState)
            let phases: [StudioModel.SendState.Phase] = [
                .confirmingInvalid("fails 1 hard rule (Door swing clear)"), .exporting, .exportFailed("No room."),
                .sending, .sent(SendResult(route: .document, device: "Made-up Vision Pro")), .noHeadset,
                .failed(StandInSpatialPreview.failureWords), .canceled,
            ]
            for phase in phases {
                var state = base
                state.phase = phase
                state.notes = ["Harbor Sofa is drawn as a box: The piece has no model."]
                let host = NSHostingView(rootView: SendSheet(model: model, state: state))
                host.frame = NSRect(x: 0, y: 0, width: 520, height: 400)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.height > 0)
            }
            #expect(SendSheetText.sentDetail(SendResult(route: .usdStage, device: "x")).contains("live stage"))
        }
    }

    /// A sender that presents the system's picker and reaches nothing.
    @MainActor
    /// A sender whose send ignores its cancel and connects when told, as one that connects in the main actor turn
    /// between the send's task ending and the window resuming would.
    private final class LateSender: SpatialPreviewSending {
        private(set) var isSending = false
        private(set) var hasSession = false
        private(set) var closedSessions = 0
        private var connected: CheckedContinuation<Void, Never>?
        var usesSystemPicker: Bool { false }

        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult {
            await withCheckedContinuation {
                connected = $0
                isSending = true
            }
            hasSession = true
            return SendResult(route: .usdStage, device: "Made-up Vision Pro")
        }

        func connect() {
            connected?.resume()
            connected = nil
        }

        func closeSession() async {
            guard hasSession else { return }
            hasSession = false
            closedSessions += 1
        }
    }

    private final class PickingSender: SpatialPreviewSending {
        var hasSession: Bool { false }
        var usesSystemPicker: Bool { true }
        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult {
            throw .noHeadset
        }
        func closeSession() async {}
    }
#endif
