import AtelierCore
import AtelierTestSupport
import Foundation
import Testing

@testable import DrawingRoomLink

/// The link's robustness rules after the Phase 2 security review (decision 530).
struct LinkRobustnessTests {
    typealias Rig = PairingTests.Rig

    /// A handshake begun under code A and finished after code B is offered is refused, and B still pairs.
    @Test func aHandshakeParkedUnderAnOldCodeIsRefused() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let first = try await rig.server.offerPairing()
        let hold = rig.network.hold(.handshake)
        let attempt = Task { try await rig.pair(first) }
        await hold.waitUntilParked()
        let second = try await rig.server.offerPairing()
        #expect(first != second)
        hold.release()
        await #expect(throws: LinkError.self) { try await attempt.value }
        #expect(rig.headsetKeys.record() == nil && rig.macKeys.record() == nil)
        _ = try await rig.pair(second)
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
    }

    /// An end of pairing asked while the pairing listener starts leaves no listener running.
    @Test func endingPairingDuringItsStartLeavesNoListener() async throws {
        let rig = try await Rig()
        let hold = rig.network.hold(.listenerStart)
        let offer = Task { try await rig.server.offerPairing() }
        await hold.waitUntilParked()
        let end = Task { await rig.server.endPairing() }
        hold.release()
        _ = try await offer.value
        await end.value
        #expect(rig.network.listenerCount(kind: .pairing, advertID: rig.identity.id) == 0)
        #expect(await rig.server.pairingState.isOffered == false)
    }

    /// Two offers that overlap leave one listener, holding the later code alone.
    @Test func overlappingOffersLeaveOneListener() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let hold = rig.network.hold(.listenerStart)
        let firstOffer = Task { try await rig.server.offerPairing() }
        await hold.waitUntilParked()
        let secondOffer = Task { try await rig.server.offerPairing() }
        hold.release()
        let first = try await firstOffer.value
        let second = try await secondOffer.value
        #expect(rig.network.listenerCount(kind: .pairing, advertID: rig.identity.id) == 1)
        #expect(await rig.server.pairingState.code == second)
        if first != second {
            await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(first) }
            #expect(await events.next() == .pairingFailed(triesLeft: 4))
        }
        _ = try await rig.pair(second)
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
    }

    /// A headset that advertises another link version is refused before any connection.
    @Test func anotherLinkVersionIsRefusedBeforeConnecting() async throws {
        let rig = try await Rig()
        let code = try await rig.server.offerPairing()
        rig.network.advertisedVersion = 2
        let peer = try await rig.peer
        await #expect(throws: LinkError.unsupportedVersion(2)) {
            try await AnchoredLinkConnector.pair(
                code: code, with: peer, macID: rig.macID, macName: "Made-up Mac", via: rig.network,
                keys: rig.macKeys, workFolder: rig.work)
        }
        #expect(rig.network.attempts.isEmpty)
    }

    /// A peer's name over 64 characters is refused.
    @Test func aNameOverSixtyFourCharactersIsRefused() async throws {
        #expect(PairingRecord.isAcceptableName(String(repeating: "x", count: 64)))
        #expect(!PairingRecord.isAcceptableName(String(repeating: "x", count: 65)))
        #expect(!PairingRecord.isAcceptableName(""))
        let rig = try await Rig()
        let code = try await rig.server.offerPairing()
        let peer = try await rig.peer
        await #expect(throws: LinkError.self) {
            try await AnchoredLinkConnector.pair(
                code: code, with: peer, macID: rig.macID, macName: String(repeating: "x", count: 65),
                via: rig.network, keys: rig.macKeys, workFolder: rig.work)
        }
    }

    /// The pairing connection takes no model: a model frame's header is refused before anything is read.
    @Test func thePairingConnectionTakesNoModel() throws {
        let frame = FrameHeader(kind: .model, jsonLength: 60, bodyLength: 10).encoded()
        #expect(throws: LinkError.tooLarge(bytes: 60, limit: 0)) { try FrameHeader.decode(frame, limits: .pairing) }
    }

    /// The server may be stopped and started again, its session listener back under the paired key.
    @Test func theServerStartsAgainAfterAStop() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        await rig.server.stop()
        #expect(rig.network.identities(kind: .session, advertID: rig.identity.id) == nil)
        try await rig.server.start()
        _ = try await rig.network.connect(to: rig.sessionPeer, key: record.preSharedKey)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
    }

    /// A new pairing ends the session open under the old key.
    @Test func aNewPairingClosesTheOpenSession() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let session = try await AnchoredLinkConnector.connect(
            with: record, to: rig.sessionPeer, via: rig.network, workFolder: rig.work)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        _ = try await rig.pair(try await rig.server.offerPairing())
        var ended = session.ended.makeAsyncIterator()
        #expect(await ended.next() == .some(.closed))
    }

    /// A send waits for the headset's answer at most its deadline, and honors its task's cancellation.
    @Test func aSendWaitsBoundedAndCanBeCanceled() async throws {
        let network = MemoryLinkNetwork()
        let listener = network.listener()
        let advert = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let key = PreSharedKey(identity: UUID().uuidString, key: Data(repeating: 3, count: 32))
        _ = try await listener.start(kind: .session, keys: [key], advert: advert)
        let peer = LinkPeer(
            id: advert.id, name: advert.name, offersPairing: false, service: advert.instanceName,
            pairingService: nil)
        let stream = try await network.connect(to: peer, key: key)
        // The far end takes the connection and says nothing.
        let session = AnchoredLinkSession(
            channel: LinkChannel(stream: stream, workFolder: try temporaryFolder()), answerDeadline: .milliseconds(50))
        await session.begin()
        let scene = try sampleScene()
        await #expect(throws: LinkError.timedOut) { try await session.send(scene, files: [:]) }

        let patient = AnchoredLinkSession(
            channel: LinkChannel(
                stream: try await network.connect(to: peer, key: key), workFolder: try temporaryFolder()))
        await patient.begin()
        let sending = Task { try await patient.send(scene, files: [:]) }
        try await Task.sleep(for: .milliseconds(20))
        sending.cancel()
        await #expect(throws: LinkError.canceled) { try await sending.value }
    }

    /// The shown scene's models stay in the cache when the next scene arrives (decision 525).
    @Test func theShownScenesModelsStayPinned() async throws {
        let rig = try await LinkSessionTests.Rig(cacheCapacity: 7_000)
        var events = rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let session = try await rig.session()
        let (scene, files) = try await rig.scene(modelBytes: 3_000)
        try await session.send(scene, files: files)
        var next = scene
        next.sendID = UUID()
        let folder = try temporaryFolder()
        let other = folder.appending(path: "c.usdz")
        try Data(repeating: 9, count: 3_000).write(to: other)
        let (digest, bytes) = try await ModelDigests().digest(of: other)
        next.models = [ItemModel(itemID: "plant-1", digest: digest, byteCount: bytes)]
        await #expect {
            try await session.send(next, files: [digest: other])
        } throws: { error in
            guard case .refused(let words) = error as? LinkError else { return false }
            return words.contains("full")
        }
        #expect(await rig.cache.missing(scene.models.map(\.digest)).isEmpty)
    }

    /// Waits, at most a second, until `condition` holds.
    static func eventually(_ condition: () async -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if await condition() { return true }
            try await Task.sleep(for: .milliseconds(5))
        }
        return await condition()
    }

    /// A session listener that fails after it was ready, as on a network change, starts again, and the Mac connects
    /// (decision 532).
    @Test func aFailedSessionListenerStartsAgain() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        await rig.network.failListeners(kind: .session, advertID: rig.identity.id)
        #expect(await events.next() == .listenerFailed(.other("The network changed.")))
        #expect(await events.next() == .listening)
        #expect(rig.network.identities(kind: .session, advertID: rig.identity.id) != nil)
        _ = try await rig.network.connect(to: rig.sessionPeer, key: record.preSharedKey)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
    }

    /// A session listener that keeps failing to start is tried again until it starts.
    @Test func aRestartThatFailsIsTriedAgain() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        _ = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        rig.network.refuseListenerStarts(3)
        await rig.network.failListeners(kind: .session, advertID: rig.identity.id)
        #expect(try await Self.eventually { rig.network.identities(kind: .session, advertID: rig.identity.id) != nil })
    }

    /// A stopped server does not start its listener again.
    @Test func aStoppedServerStaysStopped() async throws {
        let rig = try await Rig(restartDelays: [.milliseconds(50)])
        _ = try await rig.pair(try await rig.server.offerPairing())
        await rig.network.failListeners(kind: .session, advertID: rig.identity.id)
        await rig.server.stop()
        try await Task.sleep(for: .milliseconds(150))
        #expect(rig.network.identities(kind: .session, advertID: rig.identity.id) == nil)
    }

    /// A pairing listener that fails ends the code; a new code starts it again.
    @Test func aFailedPairingListenerEndsTheCode() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        _ = try await rig.server.offerPairing()
        await rig.network.failListeners(kind: .pairing, advertID: rig.identity.id)
        #expect(await events.next() == .listenerFailed(.other("The network changed.")))
        #expect(await rig.server.pairingState.isOffered == false)
        _ = try await rig.pair(try await rig.server.offerPairing())
        // What was said to have failed is taken back once the new code is offered (decision 1625).
        #expect(await events.next() == .listening)
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
    }

    /// With the paired Mac's listener running, a pairing listener that is refused or fails is reported and taken back at
    /// once, since nothing tries it again (decision 1625).
    @Test func aPairingFailureBesideARunningSessionListenerIsTakenBack() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        _ = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let denied = ListenerTrouble.localNetworkDenied("PolicyDenied (made up)")
        rig.network.refuseListenerStarts(1, trouble: denied)
        await #expect(throws: LinkError.self) { try await rig.server.offerPairing() }
        #expect(await events.next() == .listenerFailed(denied))
        #expect(await events.next() == .listening)
        _ = try await rig.server.offerPairing()
        await rig.network.failListeners(kind: .pairing, advertID: rig.identity.id)
        #expect(await events.next() == .listenerFailed(.other("The network changed.")))
        #expect(await events.next() == .listening)
    }

    /// On first launch the pairing listener may be refused while the Local Network question is up; once allowed, a
    /// new try pairs.
    @Test func aRefusedPairingStartCanBeTriedAgain() async throws {
        let rig = try await Rig()
        rig.network.refuseListenerStarts(1)
        await #expect(throws: LinkError.self) { try await rig.server.offerPairing() }
        #expect(await rig.server.pairingState.isOffered == false)
        #expect(rig.network.listenerCount(kind: .pairing, advertID: rig.identity.id) == 0)
        _ = try await rig.pair(try await rig.server.offerPairing())
        #expect(try await Self.eventually { rig.headsetKeys.record() != nil })
    }

    /// A second send while one runs is refused, and a stop during a send ends it without waiting on its write.
    @Test func aSecondSendIsRefusedAndAStopEndsTheFirst() async throws {
        let network = MemoryLinkNetwork()
        let listener = network.listener()
        let advert = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let key = PreSharedKey(identity: UUID().uuidString, key: Data(repeating: 3, count: 32))
        _ = try await listener.start(kind: .session, keys: [key], advert: advert)
        let peer = LinkPeer(
            id: advert.id, name: advert.name, offersPairing: false, service: advert.instanceName,
            pairingService: nil)
        let headsetFolder = try temporaryFolder()
        // The headset's end: it reads the first scene, never answers, and stays open.
        let headset = Task { () -> LinkChannel? in
            for await connection in listener.connections {
                guard case .accepted(let stream, _) = connection else { continue }
                let channel = LinkChannel(stream: stream, workFolder: headsetFolder)
                guard case .message(.scene)? = try? await channel.receive() else { return nil }
                return channel
            }
            return nil
        }
        defer { headset.cancel() }
        let session = AnchoredLinkSession(
            channel: LinkChannel(
                stream: try await network.connect(to: peer, key: key), workFolder: try temporaryFolder()))
        await session.begin()
        let scene = try sampleScene()
        let first = Task { try await session.send(scene, files: [:]) }
        // With the first scene read and unanswered, the first send is under way.
        let farEnd = try #require(try await Wait.value(of: headset, "the headset to read the first scene"))
        await #expect(throws: LinkError.canceled) { try await session.send(scene, files: [:]) }
        await session.stop()
        await #expect(throws: LinkError.self) { try await Wait.value(of: first, "the stopped send to end") }
        await farEnd.close()
    }
}
