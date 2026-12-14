import Foundation
import Synchronization
import Testing

@testable import DrawingRoomLink

/// Pairing a Mac and a headset over the memory network (decisions 519 and 524).
struct PairingTests {
    /// A headset's server on a memory network, a Mac's key store, and the events read in order.
    struct Rig {
        let network = MemoryLinkNetwork()
        let headsetKeys = MemoryLinkKeyStore()
        let macKeys = MemoryLinkKeyStore()
        let identity = ServiceAdvert(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!, name: "Made-up Vision Pro")
        let macID = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!
        let server: HeadsetLinkServer
        let work: URL

        init(seed: UInt64 = 1, restartDelays: [Duration] = [.milliseconds(10)]) async throws {
            work = try temporaryFolder()
            server = HeadsetLinkServer(
                identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
                keys: headsetKeys, cache: ModelCache(folder: work.appending(path: "cache")),
                imageCache: ModelCache(folder: work.appending(path: "images")), workFolder: work,
                random: seededRandom(seed), restartDelays: restartDelays)
            try await server.start()
        }

        /// The headset as the Mac sees it now.
        var peer: LinkPeer {
            get async throws {
                var peers = network.peers().makeAsyncIterator()
                return try #require(await peers.next()?.first { $0.id == identity.id })
            }
        }

        func pair(_ code: PairingCode) async throws(LinkError) -> PairingRecord {
            let peer = LinkPeer(
                id: identity.id, name: identity.name,
                offersPairing: network.identities(kind: .pairing, advertID: identity.id) != nil,
                service: identity.instanceName, pairingService: identity.instanceName)
            return try await AnchoredLinkConnector.pair(
                code: code, with: peer, macID: macID, macName: "Made-up Mac", via: network, keys: macKeys,
                workFolder: work)
        }

        /// A code other than `code`.
        static func wrong(_ code: PairingCode) -> PairingCode {
            PairingCode(typed: code.digits == "000000" ? "000001" : "000000")!
        }

        var sessionPeer: LinkPeer {
            LinkPeer(
                id: identity.id, name: identity.name, offersPairing: false, service: identity.instanceName,
                pairingService: nil)
        }
    }

    struct Constant: RandomNumberGenerator {
        var value: UInt64
        mutating func next() -> UInt64 { value }
    }

    @Test func codesAreSixDigitsWithLeadingZerosKept() {
        var generator = Constant(value: 42)
        let code = PairingCode.random(using: &generator)
        #expect(code.digits == "000042")
        #expect(code.description == "000 042")
        #expect(code.preSharedKey == PreSharedKey(identity: "pair", key: Data("000042".utf8)))
    }

    @Test func typedCodesIgnoreSpacesAndDashes() {
        for typed in ["123 456", "123-456", " 123456 "] {
            #expect(PairingCode(typed: typed)?.digits == "123456")
        }
        for typed in ["12345", "12a456", "1234567", "", "١٢٣٤٥٦"] {
            #expect(PairingCode(typed: typed) == nil)
        }
    }

    @Test func theRightCodePairsAndBothKeepTheSameKey() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        let record = try await rig.pair(code)
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let headset = try #require(rig.headsetKeys.record())
        let mac = try #require(rig.macKeys.record())
        #expect(headset.key == mac.key && headset.keyID == mac.keyID && mac == record)
        #expect(mac.key.count == 32)
        #expect(headset.peerID == rig.macID && headset.peerName == "Made-up Mac")
        #expect(mac.peerID == rig.identity.id && mac.peerName == "Made-up Vision Pro")
    }

    /// The session key comes from the system's generator, never from the injected one, which makes only codes: a
    /// generator that always says 0 is called once, for the code, and two pairings under it get different keys.
    @Test func theKeyDoesNotComeFromTheInjectedGenerator() async throws {
        let calls = Mutex(0)
        let work = try temporaryFolder()
        let network = MemoryLinkNetwork()
        let identity = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let server = HeadsetLinkServer(
            identity: identity, sessionListener: network.listener(), pairingListener: network.listener(),
            keys: MemoryLinkKeyStore(), cache: ModelCache(folder: work.appending(path: "cache")),
            imageCache: ModelCache(folder: work.appending(path: "images")), workFolder: work,
            random: {
                calls.withLock { $0 += 1 }
                return 0
            })
        var events = server.events.makeAsyncIterator()
        try await server.start()
        let peer = LinkPeer(
            id: identity.id, name: identity.name, offersPairing: true, service: identity.instanceName,
            pairingService: identity.instanceName)
        var keys: [Data] = []
        for _ in 0..<2 {
            let code = try await server.offerPairing()
            #expect(code.digits == "000000")
            let record = try await AnchoredLinkConnector.pair(
                code: code, with: peer, macID: UUID(), macName: "Made-up Mac", via: network,
                keys: MemoryLinkKeyStore(), workFolder: work)
            #expect(await events.next() == .paired(macName: "Made-up Mac"))
            keys.append(record.key)
        }
        #expect(calls.withLock { $0 } == 2)
        #expect(keys[0] != keys[1] && keys.allSatisfy { $0.count == 32 && $0 != Data(count: 32) })
    }

    @Test func aWrongCodeFailsTheHandshake() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
        #expect(await events.next() == .pairingFailed(triesLeft: 4))
        #expect(rig.headsetKeys.record() == nil && rig.macKeys.record() == nil)
        #expect(await rig.server.pairingState.failures == 1)
    }

    @Test func fiveWrongCodesLockPairingUntilANewCode() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        for tries in (0..<4).reversed() {
            await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
            #expect(await events.next() == .pairingFailed(triesLeft: tries + 1))
        }
        await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
        #expect(await events.next() == .pairingLocked)
        // Unpaired, the headset has no listener left, so the Mac sees no pairing offered.
        var peers = rig.network.peers().makeAsyncIterator()
        #expect(await peers.next()?.contains { $0.id == rig.identity.id && $0.offersPairing } == false)
        await #expect(throws: LinkError.pairingNotOffered) { try await rig.pair(code) }
        let fresh = try await rig.server.offerPairing()
        _ = try await rig.pair(fresh)
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
    }

    @Test func anUnpairedMacCanNeitherSendNorRead() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        var random = SystemRandomNumberGenerator()
        let stranger = PairingRecord(
            peerID: rig.identity.id, peerName: rig.identity.name, keyID: UUID(),
            key: Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &random) }))
        await #expect(throws: LinkError.handshakeFailed) {
            try await rig.network.connect(to: rig.sessionPeer, key: stranger.preSharedKey)
        }
        // The same key ID with another key fails too.
        let forged = PairingRecord(peerID: record.peerID, peerName: "", keyID: record.keyID, key: stranger.key)
        await #expect(throws: LinkError.handshakeFailed) {
            try await rig.network.connect(to: rig.sessionPeer, key: forged.preSharedKey)
        }
        // Neither raised an event: the next is the paired Mac's.
        _ = try await rig.network.connect(to: rig.sessionPeer, key: record.preSharedKey)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
    }

    @Test func pairingAgainReplacesTheOldKey() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let first = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let second = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        #expect(first.keyID != second.keyID && first.key != second.key)
        await #expect(throws: LinkError.handshakeFailed) {
            try await rig.network.connect(to: rig.sessionPeer, key: first.preSharedKey)
        }
        _ = try await rig.network.connect(to: rig.sessionPeer, key: second.preSharedKey)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
    }

    @Test func handshakeReportsAreJudgedAsDecision519Says() {
        typealias H = LinkHandshake
        #expect(H.verdict(.ready(suite: 0xCCAC)) == .usable)
        #expect(H.verdict(.ready(suite: 0x00A8)) == .refusedSuite(0x00A8))
        #expect(H.verdict(.waiting(tlsStatus: -9820)) == .handshakeFailed(-9820))
        #expect(H.verdict(.waiting(tlsStatus: -9864)) == .handshakeFailed(-9864))
        #expect(H.verdict(.failed(tlsStatus: -9846)) == .handshakeFailed(-9846))
        #expect(H.verdict(.waiting(tlsStatus: nil)) == .notYet)
        #expect(H.verdict(.failed(tlsStatus: nil)) == .ended)
        #expect(H.verdict(.cancelled) == .ended)
    }

    @Test func aWrongKeyLeavesTheClientWaitingAndFailsTheListener() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
        #expect(
            rig.network.attempts == [
                MemoryLinkNetwork.Attempt(
                    kind: .pairing, client: .waiting(tlsStatus: -9820), listener: .failed(tlsStatus: -9846))
            ])
        // One attempt, one try counted: the connector does not try again.
        #expect(await events.next() == .pairingFailed(triesLeft: 4))
    }

    @Test func anUnknownIdentityIsAFailedHandshakeOnBothEnds() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        _ = try await rig.server.offerPairing()
        let unknown = PreSharedKey(identity: "not-pair", key: Data(repeating: 1, count: 32))
        await #expect(throws: LinkError.handshakeFailed) {
            try await rig.network.connect(to: try await rig.peer, key: unknown, service: .pairing)
        }
        #expect(
            rig.network.attempts
                == [
                    MemoryLinkNetwork.Attempt(
                        kind: .pairing, client: .waiting(tlsStatus: -9864), listener: .failed(tlsStatus: -9864))
                ])
        #expect(await events.next() == .pairingFailed(triesLeft: 4))
        #expect(await rig.server.pairingState.failures == 1)
    }

    @Test func aPlainSuiteIsRefusedOnBothEnds() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        rig.network.negotiatedSuite = 0x00A8
        await #expect(throws: LinkError.self) { try await rig.pair(code) }
        rig.network.negotiatedSuite = 0xCCAC
        // Nothing was yielded for the refused suite and no try was counted: the next event is this wrong code's.
        await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
        #expect(await events.next() == .pairingFailed(triesLeft: 4))
        #expect(rig.headsetKeys.record() == nil && rig.macKeys.record() == nil)
    }

    @Test func aResetBeforeTheHandshakeIsNotATry() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let code = try await rig.server.offerPairing()
        rig.network.resetBeforeHandshake()
        await #expect(throws: LinkError.self) { try await rig.pair(Rig.wrong(code)) }
        await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(code)) }
        #expect(await events.next() == .pairingFailed(triesLeft: 4))
        #expect(await rig.server.pairingState.failures == 1)
    }

    @Test func thePairingListenerRunsOnlyWhileACodeIsShown() async throws {
        let rig = try await Rig()
        var events = rig.server.events.makeAsyncIterator()
        let id = rig.identity.id
        #expect(rig.network.identities(kind: .pairing, advertID: id) == nil)
        let code = try await rig.server.offerPairing()
        #expect(rig.network.identities(kind: .pairing, advertID: id) == ["pair"])
        #expect(try await rig.peer.offersPairing)
        await rig.server.endPairing()
        #expect(rig.network.identities(kind: .pairing, advertID: id) == nil)
        await #expect(throws: LinkError.pairingNotOffered) { try await rig.pair(code) }

        let again = try await rig.server.offerPairing()
        for _ in 0..<PairingGate.maximumFailures {
            await #expect(throws: LinkError.handshakeFailed) { try await rig.pair(Rig.wrong(again)) }
        }
        for _ in 0..<4 { _ = await events.next() }
        #expect(await events.next() == .pairingLocked)
        #expect(rig.network.identities(kind: .pairing, advertID: id) == nil)

        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        #expect(rig.network.identities(kind: .pairing, advertID: id) == nil)
        #expect(rig.network.identities(kind: .session, advertID: id) == [record.keyID.uuidString])
    }
}

/// A seeded SplitMix64, as a closure.
func seededRandom(_ seed: UInt64) -> @Sendable () -> UInt64 {
    let state = Mutex(seed)
    return {
        state.withLock { value in
            value &+= 0x9E37_79B9_7F4A_7C15
            var z = value
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
