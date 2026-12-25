import AtelierCore
import DrawingRoomLink
import Foundation
import Testing

@testable import AtelierVisionKit

/// `HeadsetModel` over the memory network, the Mac driven with the link's own connector and session (decision 528).
@MainActor
final class HeadsetModelTests {
    let network = MemoryLinkNetwork()
    let identity = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
    let headsetKeys = MemoryLinkKeyStore()
    let macKeys = MemoryLinkKeyStore()
    let cacheFolder: URL
    let imageCacheFolder: URL
    let supportFolder: URL
    let work: URL

    init() throws {
        cacheFolder = try visionFolder()
        imageCacheFolder = try visionFolder()
        supportFolder = try visionFolder()
        work = try visionFolder()
    }

    func model(restartDelays: [Duration] = [.milliseconds(10)]) -> HeadsetModel {
        HeadsetModel(
            identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
            keys: headsetKeys, cacheFolder: cacheFolder, imageCacheFolder: imageCacheFolder,
            supportFolder: supportFolder,
            random: { UInt64.random(in: 0...UInt64.max) }, restartDelays: restartDelays)
    }

    /// Waits, at most two seconds, until `condition` holds.
    func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<400 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    var pairingPeer: LinkPeer {
        LinkPeer(
            id: identity.id, name: identity.name, offersPairing: true, service: identity.instanceName,
            pairingService: identity.instanceName)
    }

    var sessionPeer: LinkPeer {
        LinkPeer(
            id: identity.id, name: identity.name, offersPairing: false, service: identity.instanceName,
            pairingService: nil)
    }

    /// The model started and paired with the made-up Mac, and the Mac's session open.
    func paired(_ model: HeadsetModel) async throws -> AnchoredLinkSession {
        await model.start()
        await model.pairWithAMac()
        let code = try #require(model.pairingCode)
        let record = try await AnchoredLinkConnector.pair(
            code: code, with: pairingPeer, macID: UUID(), macName: "Made-up Mac", via: network, keys: macKeys,
            workFolder: work)
        #expect(try await eventually { model.pairedMacName == "Made-up Mac" })
        #expect(try await eventually { self.network.identities(kind: .session, advertID: self.identity.id) != nil })
        return try await AnchoredLinkConnector.connect(with: record, to: sessionPeer, via: network, workFolder: work)
    }

    /// `living-rect/good`, `armchair-1` on a made-up model file, with the file.
    func scene(_ room: String = "living-rect", variant: String = "good", invalid: String? = nil) async throws
        -> (SceneMessage, [String: URL])
    {
        let made = work.appending(path: "chair.usdz")
        try Data(repeating: 7, count: 2_048).write(to: made)
        var layout = try visionFixtures.layout(room: room, variant: variant)
        if let index = layout.items.indices.first {
            layout.items[index].pieceID = "piece-a"
        }
        let scene = try await SceneMessage.make(
            room: try visionFixtures.room(room).validated(), layout: layout, layoutName: "\(room) – \(variant)",
            invalidSummary: invalid, pieceModels: ["piece-a": made], digests: ModelDigests())
        return (scene.scene, scene.files)
    }

    @Test func aSentSceneBecomesPiecesAndIsSaved() async throws {
        let model = model()
        let session = try await paired(model)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { model.scene?.message.sendID == scene.sendID })
        #expect(model.pieces.count == scene.layout.items.count)
        #expect(model.pieces.filter { $0.model != nil }.count == 1)
        #expect(model.statusLine == "Received living-rect – good.")
        #expect(SceneStore(folder: supportFolder).load()?.message == scene)
        #expect(model.alignment.phase == .fitting(nil))
    }

    @Test func aRelaunchShowsTheLastSceneWithoutTheMac() async throws {
        let first = model()
        let session = try await paired(first)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { first.scene != nil })
        let again = model()
        await again.start()
        #expect(again.scene?.message == scene)
        #expect(again.pieces.filter { $0.model != nil }.count == 1)
        #expect(again.missingModelsLine == nil)
        #expect(again.pairedMacName == "Made-up Mac")
    }

    @Test func aRelaunchWithoutTheModelsShowsBoxes() async throws {
        let first = model()
        let session = try await paired(first)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { first.scene != nil })
        for file in try FileManager.default.contentsOfDirectory(at: cacheFolder, includingPropertiesForKeys: nil) {
            try FileManager.default.removeItem(at: file)
        }
        let again = model()
        await again.start()
        #expect(again.pieces.allSatisfy { $0.model == nil })
        #expect(again.missingModelsLine == HeadsetModel.missingModelsWords)
    }

    @Test func pairingShowsACodeAndLocksAfterFiveWrongTries() async throws {
        let model = model()
        await model.start()
        await model.pairWithAMac()
        let code = try #require(model.pairingCode)
        let wrong = PairingCode(typed: code.digits == "000000" ? "000001" : "000000")!
        for _ in 0..<PairingGate.maximumFailures {
            _ = try? await AnchoredLinkConnector.pair(
                code: wrong, with: pairingPeer, macID: UUID(), macName: "Made-up Mac", via: network, keys: macKeys,
                workFolder: work)
        }
        #expect(try await eventually { model.pairingLocked })
        #expect(model.pairingCode == nil)
        await model.newCode()
        #expect(model.pairingCode != nil)
        #expect(!model.pairingLocked)
    }

    @Test func aRefusedPairingSaysToTryAgain() async throws {
        let model = model()
        await model.start()
        network.refuseListenerStarts(1)
        await model.pairWithAMac()
        #expect(model.pairingCode == nil)
        #expect(model.pairingMessage?.contains("choose Pair with a Mac again") == true)
        #expect(try await eventually { model.networkLine != nil })
        await model.pairWithAMac()
        #expect(model.pairingCode != nil)
        // The listener runs now, so the line that said it could not goes (decision 1625).
        #expect(try await eventually { model.networkLine == nil })
    }

    /// Pairing again starts a session listener that had failed, and says so without waiting for a connection
    /// (decision 1625).
    @Test func pairingAgainClearsTheNetworkLine() async throws {
        let model = model(restartDelays: [.seconds(600)])
        _ = try await paired(model)
        await network.failListeners(
            kind: .session, advertID: identity.id, trouble: .serviceLost("DefunctConnection (made up)"))
        #expect(try await eventually { model.networkLine != nil })
        await model.pairWithAMac()
        let code = try #require(model.pairingCode)
        // The code is offered, but the paired Mac still cannot reach the headset.
        #expect(model.networkLine != nil)
        _ = try await AnchoredLinkConnector.pair(
            code: code, with: pairingPeer, macID: UUID(), macName: "Made-up Mac", via: network, keys: macKeys,
            workFolder: work)
        #expect(try await eventually { model.pairingCode == nil })
        #expect(try await eventually { model.networkLine == nil })
        #expect(!model.isConnected)
    }

    /// A pairing that fails while the paired Mac can still reach the headset is said by the pairing's own words alone
    /// (decision 1625).
    @Test func aFailedPairingBesideAPairedMacLeavesNoLine() async throws {
        let model = model()
        _ = try await paired(model)
        network.refuseListenerStarts(1)
        await model.pairWithAMac()
        #expect(model.pairingMessage != nil)
        #expect(try await eventually { model.networkLine == nil })
        await model.pairWithAMac()
        #expect(model.pairingCode != nil)
        await network.failListeners(
            kind: .pairing, advertID: identity.id, trouble: .serviceLost("DefunctConnection (made up)"))
        #expect(try await eventually { model.pairingCode == nil })
        #expect(model.pairingMessage?.contains("Pairing stopped") == true)
        #expect(try await eventually { model.networkLine == nil })
    }

    /// With no Mac paired nothing listens, so nothing can fail to (decision 1625).
    @Test func unpairingClearsTheNetworkLine() async throws {
        let model = model(restartDelays: [.seconds(600)])
        _ = try await paired(model)
        await network.failListeners(
            kind: .session, advertID: identity.id, trouble: .serviceLost("DefunctConnection (made up)"))
        #expect(try await eventually { model.networkLine != nil })
        await model.unpair()
        #expect(model.networkLine == nil)
    }

    /// A room reopened stands nowhere until its anchor is found again: the space's origin has moved (decision 1626).
    @Test func closingTheRoomForgetsItsAnchorsPlace() async throws {
        let model = model()
        let session = try await paired(model)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { model.scene != nil })
        model.wallsDetected(AlignmentSessionTests.seen(scene.room))
        #expect(try await eventually { model.alignment.showsPieces })
        model.alignment.accept()
        try model.anchorAccepted(UUID())
        model.alignment.accept()
        model.roomAnchorPlaced(.identity, floorHeight: 0)
        #expect(model.canPlacePieces)
        model.startPlacing()
        model.roomClosed()
        guard case .trackingLost = model.alignment.phase else {
            Issue.record("\(model.alignment.phase)")
            return
        }
        #expect(!model.alignment.showsPieces)
        #expect(!model.canPlacePieces)
        #expect(model.anchorTransform == nil)
        #expect(model.alignment.detectedWalls.isEmpty)
        // Placing goes on when the room is found, as after any lost anchor (decision 1303).
        #expect(model.placement != nil)
        let place = AlignmentTransform(yawDegrees: 90, translation: Vec2(x: 3, z: 1))
        model.roomAnchorPlaced(place, floorHeight: 0.1)
        model.alignment.anchorTracked(true)
        guard case .anchored = model.alignment.phase else {
            Issue.record("\(model.alignment.phase)")
            return
        }
        #expect(model.anchorTransform == place)
        #expect(model.canPlacePieces)
    }

    /// A room closed before it was anchored is fitted from the start, over none of the walls seen before (decision
    /// 1626).
    @Test func closingARoomNotAnchoredFitsItAgain() async throws {
        let model = model()
        let session = try await paired(model)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { model.scene != nil })
        model.wallsDetected(AlignmentSessionTests.seen(scene.room))
        #expect(try await eventually { model.alignment.showsPieces })
        model.alignment.accept()
        model.roomClosed()
        #expect(model.alignment.phase == .fitting(nil))
        #expect(model.alignment.detectedWalls.isEmpty)
        model.wallsDetected(AlignmentSessionTests.seen(scene.room))
        #expect(try await eventually { model.alignment.showsPieces })
    }

    @Test func aSendOfAnotherRoomAsksToAlignAgain() async throws {
        let model = model()
        let session = try await paired(model)
        let (first, files) = try await scene()
        try await session.send(first, files: files)
        #expect(try await eventually { model.scene != nil })
        try model.anchorAccepted(UUID())
        let (other, otherFiles) = try await scene("bedroom-rect")
        try await session.send(other, files: otherFiles)
        #expect(try await eventually { model.scene?.message.room.id == "bedroom-rect" })
        #expect(model.alignment.phase == .fitting(nil))
        #expect(model.anotherRoomLine == AlignmentText.anotherRoom(other.room.name))
    }

    /// Walls seen are fitted off the main actor, and another room's line clears once that room is anchored
    /// (decision 533).
    @Test func wallsAreFittedAndAnAnchoredRoomClearsItsLine() async throws {
        let model = model()
        let session = try await paired(model)
        let (first, files) = try await scene()
        try await session.send(first, files: files)
        #expect(try await eventually { model.scene != nil })
        let (other, otherFiles) = try await scene("bedroom-rect")
        try await session.send(other, files: otherFiles)
        #expect(try await eventually { model.scene?.message.room.id == "bedroom-rect" })
        #expect(model.anotherRoomLine != nil)
        model.wallsDetected(AlignmentSessionTests.seen(other.room))
        #expect(try await eventually { model.alignment.showsPieces })
        model.alignment.accept()
        model.alignment.accept()
        #expect(model.anotherRoomLine == nil)
    }

    @Test func anInvalidLayoutShowsItsLine() async throws {
        let model = model()
        let session = try await paired(model)
        let (scene, files) = try await scene(invalid: "fails 1 hard rule (Door swing clear)")
        try await session.send(scene, files: files)
        #expect(try await eventually { model.scene != nil })
        #expect(model.invalidLine == "This layout fails 1 hard rule (Door swing clear).")
        #expect(model.statusLine == "Received living-rect – good. This layout fails 1 hard rule (Door swing clear).")
    }

    @Test func aRememberedAnchorIsKeptPerRoom() async throws {
        let model = model()
        let session = try await paired(model)
        let (scene, files) = try await scene()
        try await session.send(scene, files: files)
        #expect(try await eventually { model.scene != nil })
        let anchor = UUID()
        try model.anchorAccepted(anchor)
        #expect(model.rememberedAnchorID == anchor)
        let again = self.model()
        await again.start()
        #expect(again.rememberedAnchorID == anchor)
        #expect(again.alignment.phase == .waitingForAnchor)
    }

    /// A scene this build cannot read is refused to the Mac, and the window says to install the newer build
    /// (decision 861).
    @Test func anUnreadableSceneSaysToInstallTheNewerBuild() async throws {
        let model = model()
        let session = try await paired(model)
        var (scene, files) = try await scene()
        scene.models[0].itemID = "made-up-item"
        await #expect(throws: LinkError.refused(HeadsetLinkServer.newerBuildWords)) {
            try await session.send(scene, files: files)
        }
        #expect(try await eventually { model.statusLine == HeadsetModel.unreadableSceneLine })
        #expect(model.scene == nil)
    }

    /// A listener whose Bonjour connection died says so without the Local Network advice, and the line goes once it
    /// listens again (decision 861).
    @Test func aLostServiceSaysItIsStartingAgain() async throws {
        let model = model()
        _ = try await paired(model)
        let restart = network.hold(.listenerStart)
        await network.failListeners(
            kind: .session, advertID: identity.id, trouble: .serviceLost("DefunctConnection (made up)"))
        #expect(try await eventually { model.networkLine != nil })
        restart.release()
        #expect(model.networkLine?.contains("starting again") == true)
        #expect(model.networkLine?.contains("Local Network") == false)
        #expect(try await eventually { model.networkLine == nil })
    }

    @Test func networkWordsNameLocalNetworkOnlyWhenItCanBeTheCause() {
        #expect(!HeadsetModel.networkWords(.serviceLost("w")).contains("Local Network"))
        #expect(HeadsetModel.networkWords(.localNetworkDenied("w")).contains("Local Network access is off"))
        #expect(HeadsetModel.networkWords(.other("w")).contains("Local Network"))
    }
}
