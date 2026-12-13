import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// A scene the headset cannot read, as a newer Mac's, is refused in words and the session goes on; a headset that
/// closes without answering, as an older one does, is said so on the Mac (decision 861).
struct UnreadableSceneTests {
    /// `scene`'s message as JSON, changed by `edit` as a newer build's would be.
    static func json(of scene: SceneMessage, _ edit: (inout [String: Any]) -> Void) throws -> Data {
        let encoded = try ContractCoding.encoder.encode(LinkMessage.scene(scene))
        var object = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        edit(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    /// A message frame around `json`, written as it is.
    static func frame(_ json: Data) -> Data {
        FrameHeader(kind: .message, jsonLength: json.count, bodyLength: 0).encoded() + json
    }

    /// The scene's layout with its first item of a kind this build does not know.
    static func withUnknownKind(_ object: inout [String: Any]) {
        guard var scene = object["scene"] as? [String: Any], var layout = scene["layout"] as? [String: Any],
            var items = layout["items"] as? [[String: Any]], !items.isEmpty
        else { return }
        items[0]["kind"] = "madeUpLaterKind"
        layout["items"] = items
        scene["layout"] = layout
        object["scene"] = scene
    }

    /// The scene's layout with a schema version newer than any this build knows.
    static func withNewerLayout(_ object: inout [String: Any]) {
        guard var scene = object["scene"] as? [String: Any], var layout = scene["layout"] as? [String: Any] else {
            return
        }
        layout["schemaVersion"] = 999
        scene["layout"] = layout
        object["scene"] = scene
    }

    @Test func anEnvelopeIsReadWhenTheMessageIsNot() throws {
        let scene = try sampleScene()
        let json = try Self.json(of: scene, Self.withUnknownKind)
        #expect(LinkFrame.envelope(of: json).type == "scene")
        #expect(LinkFrame.envelope(of: json).sendID == scene.sendID)
        let noID = Data(#"{"type": "scene", "scene": {"sendID": "not a UUID"}}"#.utf8)
        #expect(LinkFrame.envelope(of: noID).type == "scene")
        #expect(LinkFrame.envelope(of: noID).sendID == nil)
        #expect(LinkFrame.envelope(of: Data("{not json".utf8)).type == nil)
    }

    /// The frame is read whole, so the channel reads the next one.
    @Test func aChannelGoesOnPastAnUnreadableMessage() async throws {
        let (mac, headset) = MemoryByteStream.pair()
        let receiver = LinkChannel(stream: headset, workFolder: try temporaryFolder())
        let scene = try sampleScene()
        try await mac.write(Self.frame(try Self.json(of: scene, Self.withNewerLayout)))
        try await mac.write(LinkFrame.encode(.stop))
        guard case .unreadable(let unreadable) = try await receiver.receive() else {
            Issue.record("expected an unreadable message")
            return
        }
        #expect(unreadable.type == "scene")
        #expect(unreadable.sendID == scene.sendID)
        #expect(!unreadable.reason.isEmpty)
        #expect(try await receiver.receive() == .message(.stop))
    }

    /// A paired headset, and the Mac's raw stream to it.
    struct Rig {
        let rig: LinkSessionTests.Rig
        let mac: LinkChannel
        let stream: any ByteStream

        init() async throws {
            rig = try await LinkSessionTests.Rig()
            // The session listener starts once the pairing is kept.
            let network = rig.network
            let id = rig.identity.id
            for _ in 0..<200 where network.identities(kind: .session, advertID: id) == nil {
                try await Task.sleep(for: .milliseconds(5))
            }
            stream = try await rig.network.connect(to: rig.peer, key: rig.record.preSharedKey)
            mac = LinkChannel(stream: stream, workFolder: try temporaryFolder())
        }
    }

    @Test(arguments: [false, true])
    func aSceneTheHeadsetCannotReadIsRefusedInWords(newerLayout: Bool) async throws {
        let rig = try await Rig()
        var events = rig.rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        let (scene, _) = try await rig.rig.scene()
        let json = try Self.json(of: scene, newerLayout ? Self.withNewerLayout : Self.withUnknownKind)
        try await rig.stream.write(Self.frame(json))
        #expect(
            try await rig.mac.receive()
                == .message(.refused(sendID: scene.sendID, reason: HeadsetLinkServer.newerBuildWords)))
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        #expect(await events.next() == .sceneUnreadable)
        // The session goes on: a scene it can read is answered.
        try await rig.mac.send(.scene(scene))
        guard case .message(.needModels) = try await rig.mac.receive() else {
            Issue.record("expected needModels")
            return
        }
    }

    @Test func aSceneWhoseSendIDCannotBeReadIsRefusedWithoutOne() async throws {
        let rig = try await Rig()
        try await rig.stream.write(Self.frame(Data(#"{"type": "scene", "scene": {"sendID": 7}}"#.utf8)))
        #expect(
            try await rig.mac.receive()
                == .message(.refused(sendID: nil, reason: HeadsetLinkServer.newerBuildWords)))
    }

    /// A newer Mac's message of a kind the headset does not know is passed over.
    @Test func aMessageOfAnUnknownKindIsPassedOver() async throws {
        let rig = try await Rig()
        var events = rig.rig.server.events.makeAsyncIterator()
        #expect(await events.next() == .paired(macName: "Made-up Mac"))
        #expect(await events.next() == .connected(macName: "Made-up Mac"))
        try await rig.stream.write(Self.frame(Data(#"{"type": "madeUpLaterMessage"}"#.utf8)))
        try await rig.mac.send(.stop)
        #expect(await events.next() == .stopped)
    }

    /// The Mac's session hears the refusal as `refused`, with the headset's words.
    @Test func theMacsSendIsRefusedWithTheHeadsetsWords() async throws {
        // The rig waits for the session listener; the session replaces its raw connection.
        let rig = try await Rig().rig
        let session = try await rig.session()
        var (scene, files) = try await rig.scene()
        // A scene the headset's check refuses, as one its build cannot read.
        scene.models[0].itemID = "made-up-item"
        await #expect(throws: LinkError.refused(HeadsetLinkServer.newerBuildWords)) {
            try await session.send(scene, files: files)
        }
    }

    /// An older headset hangs up on a scene it cannot read; the Mac says that may be why.
    @Test func aHeadsetThatClosesBeforeAnsweringIsSaidSo() async throws {
        let network = MemoryLinkNetwork()
        let identity = ServiceAdvert(id: UUID(), name: "Made-up Vision Pro")
        let record = PairingRecord(
            peerID: identity.id, peerName: identity.name, keyID: UUID(), key: Data(repeating: 7, count: 32))
        let listener = network.listener()
        _ = try await listener.start(kind: .session, keys: [record.preSharedKey], advert: identity)
        let work = try temporaryFolder()
        let headset = Task {
            for await connection in listener.connections {
                guard case .accepted(let stream, _) = connection else { continue }
                let channel = LinkChannel(stream: stream, workFolder: work)
                _ = try? await channel.receive()
                await channel.close()
                return
            }
        }
        defer { headset.cancel() }
        let peer = LinkPeer(
            id: identity.id, name: identity.name, offersPairing: false, service: identity.instanceName,
            pairingService: nil)
        let session = try await AnchoredLinkConnector.connect(with: record, to: peer, via: network, workFolder: work)
        await #expect(throws: LinkError.closedBeforeAnswer) { try await session.send(try sampleScene(), files: [:]) }
        var ended = session.ended.makeAsyncIterator()
        #expect(await ended.next() == .some(.closedBeforeAnswer))
    }
}
