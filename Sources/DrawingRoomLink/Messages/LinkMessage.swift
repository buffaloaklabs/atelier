import AtelierCore
import Foundation

/// Every message on the link (decision 523), encoded as `{"type": "<case>", …fields}`. Link messages are not
/// contracts: they carry the frame's version, not a `schemaVersion`, and have no schema under `schemas/`.
public enum LinkMessage: Codable, Sendable, Equatable {
    /// Mac to headset: show this scene.
    case scene(SceneMessage)
    /// Mac to headset: the session ends; the scene stays.
    case stop
    /// Headset to Mac, after a scene: the models it lacks, possibly none.
    case needModels(digests: [String])
    /// Headset to Mac: the scene is complete and shown.
    case shown(sendID: UUID)
    /// Headset to Mac: a send, or the session, refused, in words.
    case refused(sendID: UUID?, reason: String)
    /// Headset to Mac, on the pairing connection only: the headset's ID and name, and the key it made.
    case pairingKey(PairingRecord)
    /// Mac to headset, on the pairing connection only: the Mac took the headset's key.
    case paired(peerID: UUID, peerName: String)

    private enum Kind: String, Codable {
        case scene, stop, needModels, shown, refused, pairingKey, paired
    }

    private enum Keys: String, CodingKey {
        case type, scene, digests, sendID, reason, record, peerID, peerName
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .scene:
            self = .scene(try container.decode(SceneMessage.self, forKey: .scene))
        case .stop:
            self = .stop
        case .needModels:
            self = .needModels(digests: try container.decode([String].self, forKey: .digests))
        case .shown:
            self = .shown(sendID: try container.decode(UUID.self, forKey: .sendID))
        case .refused:
            self = .refused(
                sendID: try container.decodeIfPresent(UUID.self, forKey: .sendID),
                reason: try container.decode(String.self, forKey: .reason))
        case .pairingKey:
            self = .pairingKey(try container.decode(PairingRecord.self, forKey: .record))
        case .paired:
            self = .paired(
                peerID: try container.decode(UUID.self, forKey: .peerID),
                peerName: try container.decode(String.self, forKey: .peerName))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Keys.self)
        switch self {
        case .scene(let scene):
            try container.encode(Kind.scene, forKey: .type)
            try container.encode(scene, forKey: .scene)
        case .stop:
            try container.encode(Kind.stop, forKey: .type)
        case .needModels(let digests):
            try container.encode(Kind.needModels, forKey: .type)
            try container.encode(digests, forKey: .digests)
        case .shown(let sendID):
            try container.encode(Kind.shown, forKey: .type)
            try container.encode(sendID, forKey: .sendID)
        case .refused(let sendID, let reason):
            try container.encode(Kind.refused, forKey: .type)
            try container.encodeIfPresent(sendID, forKey: .sendID)
            try container.encode(reason, forKey: .reason)
        case .pairingKey(let record):
            try container.encode(Kind.pairingKey, forKey: .type)
            try container.encode(record, forKey: .record)
        case .paired(let peerID, let peerName):
            try container.encode(Kind.paired, forKey: .type)
            try container.encode(peerID, forKey: .peerID)
            try container.encode(peerName, forKey: .peerName)
        }
    }
}
