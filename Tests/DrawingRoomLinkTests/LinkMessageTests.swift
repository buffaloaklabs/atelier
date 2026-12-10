import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// The link's messages and their JSON (decision 523).
struct LinkMessageTests {
    static func roundTrip(_ message: LinkMessage) throws -> LinkMessage {
        let frame = try LinkFrame.encode(message)
        let header = try FrameHeader.decode(frame)
        return try LinkFrame.decodeMessage(header: header, json: frame.dropFirst(FrameHeader.size))
    }

    @Test func everyMessageRoundTrips() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000002A")!
        let messages: [LinkMessage] = [
            .scene(try sampleScene()), .stop, .needModels(digests: [madeUpDigest(), madeUpDigest("b")]),
            .needModels(digests: []), .shown(sendID: id), .refused(sendID: id, reason: "The cache is full."),
            .refused(sendID: nil, reason: "Another Mac is connected."),
            .paired(peerID: id, peerName: "Made-up Mac"),
            .pairingKey(
                PairingRecord(peerID: id, peerName: "Made-up Vision Pro", keyID: id, key: Data(repeating: 7, count: 32))
            ),
        ]
        for message in messages {
            #expect(try Self.roundTrip(message) == message)
        }
    }

    @Test func aSceneCarriesItsTypeTag() throws {
        let json = try ContractCoding.encoder.encode(LinkMessage.scene(try sampleScene()))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["type"] as? String == "scene")
        #expect(object["scene"] is [String: Any])
    }

    @Test func aSceneIsCheckedOnDecode() throws {
        var scene = try sampleScene()
        scene.models.append(ItemModel(itemID: "no-such-item", digest: madeUpDigest(), byteCount: 10))
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.models.append(scene.models[0])
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.models[0].byteCount = 0
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.layout.items[0].yawDegrees = 400
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }
    }
}
