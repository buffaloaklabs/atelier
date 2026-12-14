import Foundation
import Testing

@testable import DrawingRoomLink

/// A listener's trouble sorted by what the headset says and does, and a listener whose Bonjour connection died made
/// again (decision 861).
struct ListenerTroubleTests {
    @Test func dnsCodesAreSorted() {
        #expect(ListenerTrouble.classify(dnsStatus: -65569, words: "w") == .serviceLost("w"))
        #expect(ListenerTrouble.classify(dnsStatus: -65563, words: "w") == .serviceLost("w"))
        #expect(ListenerTrouble.classify(dnsStatus: -65570, words: "w") == .localNetworkDenied("w"))
        #expect(ListenerTrouble.classify(dnsStatus: -65537, words: "w") == .other("w"))
        #expect(ListenerTrouble.classify(dnsStatus: nil, words: "w") == .other("w"))
    }

    @Test func aStartsFailureKeepsItsTrouble() {
        #expect(ListenerTrouble(.listenerUnavailable(.serviceLost("w"))) == .serviceLost("w"))
        #expect(ListenerTrouble(.transport("w")) == .other("w"))
    }

    /// While starting a wait has failed; once ready a wait without a DNS error is left running, and one with a DNS
    /// error, or any failure, ends the listener.
    @Test func listenerStatesAreJudged() {
        typealias Judge = ListenerStateJudge
        #expect(Judge.verdict(.ready, wasReady: false) == .ready)
        #expect(
            Judge.verdict(.waiting(dnsStatus: nil, words: "w"), wasReady: false) == .failed(.other("w")))
        #expect(Judge.verdict(.waiting(dnsStatus: nil, words: "w"), wasReady: true) == .keepRunning)
        #expect(
            Judge.verdict(.waiting(dnsStatus: -65569, words: "w"), wasReady: true) == .failed(.serviceLost("w")))
        #expect(
            Judge.verdict(.waiting(dnsStatus: -65570, words: "w"), wasReady: true)
                == .failed(.localNetworkDenied("w")))
        #expect(Judge.verdict(.failed(dnsStatus: -65569, words: "w"), wasReady: true) == .failed(.serviceLost("w")))
        #expect(Judge.verdict(.failed(dnsStatus: nil, words: "w"), wasReady: false) == .failed(.other("w")))
        #expect(Judge.verdict(.cancelled, wasReady: true) == .cancelled)
        #expect(Judge.verdict(.other, wasReady: false) == .keepRunning)
    }

    /// A session listener whose Bonjour connection died is reported as such, made again, and said to be listening.
    @Test func aLostServiceIsReportedAndTheListenerMadeAgain() async throws {
        let rig = try await PairingTests.Rig()
        var events = rig.server.events.makeAsyncIterator()
        let record = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let lost = ListenerTrouble.serviceLost("DefunctConnection (made up)")
        await rig.network.failListeners(kind: .session, advertID: rig.identity.id, trouble: lost)
        #expect(await events.next() == .listenerFailed(lost))
        #expect(await events.next() == .listening)
        _ = try await rig.network.connect(to: rig.sessionPeer, key: record.preSharedKey)
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
    }

    /// A restart that fails for another reason says the new one, once.
    @Test func aRestartsNewTroubleIsSaidOnce() async throws {
        let rig = try await PairingTests.Rig()
        var events = rig.server.events.makeAsyncIterator()
        _ = try await rig.pair(try await rig.server.offerPairing())
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let denied = ListenerTrouble.localNetworkDenied("PolicyDenied (made up)")
        rig.network.refuseListenerStarts(3, trouble: denied)
        await rig.network.failListeners(
            kind: .session, advertID: rig.identity.id, trouble: .serviceLost("DefunctConnection (made up)"))
        #expect(await events.next() == .listenerFailed(.serviceLost("DefunctConnection (made up)")))
        #expect(await events.next() == .listenerFailed(denied))
        #expect(await events.next() == .listening)
    }
}
