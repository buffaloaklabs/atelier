import AtelierCore
import Foundation

/// Every message on the link (decision 523), encoded as `{"type": "<case>", …fields}`. Link messages are not
/// contracts: they carry the frame's version, not a `schemaVersion`, and have no schema under `schemas/`.
public enum LinkMessage: Codable, Sendable, Equatable {
    /// Mac to headset: show this scene.
    case scene(SceneMessage)
    /// Mac to headset: the session ends; the scene stays.
    case stop
    /// Headset to Mac, after a scene: the models it lacks, possibly none, and the images it lacks (decision 842),
    /// written only when there are any, so an older Mac reads it as before.
    case needModels(digests: [String], images: [String])
    /// Headset to Mac: the scene is complete and shown. `finishes` says the headset draws finishes (decision 842),
    /// written only when true, so an older headset's answer reads as false; `changes`, the same way, that its owner may
    /// ask for changes to the pieces (decision 2107).
    case shown(sendID: UUID, finishes: Bool, changes: Bool = false)
    /// Headset to Mac: a send, or the session, refused, in words.
    case refused(sendID: UUID?, reason: String)
    /// Headset to Mac, on the pairing connection only: the headset's ID and name, and the key it made.
    case pairingKey(PairingRecord)
    /// Mac to headset, on the pairing connection only: the Mac took the headset's key.
    case paired(peerID: UUID, peerName: String)
    /// Headset to Mac: a change asked for in words (decision 2107). This and the three after it are sent only once the
    /// other side has said it takes changes; an older build passes them over (decision 861).
    case change(ChangeRequest)
    /// Headset to Mac: what the owner does with changes.
    case changeAction(ChangeAction)
    /// Mac to headset: where a change stands.
    case changeState(ChangeState)
    /// Mac to headset: what models cost and what may be spent.
    case changeTerms(ChangeTerms)
    /// Headset to Mac: a thumb given to a piece (decision 2121), sent only once the Mac has sent `pieceThumbs`.
    case pieceThumb(PieceThumb)
    /// Mac to headset: which pieces may have a thumb, and those that do. An older headset passes it over.
    case pieceThumbs(PieceThumbs)

    private enum Kind: String, Codable {
        case scene, stop, needModels, shown, refused, pairingKey, paired
        case change, changeAction, changeState, changeTerms
        case pieceThumb, pieceThumbs
    }

    private enum Keys: String, CodingKey {
        case type, scene, digests, images, sendID, finishes, changes, reason, record, peerID, peerName, change
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .scene:
            self = .scene(try container.decode(SceneMessage.self, forKey: .scene))
        case .stop:
            self = .stop
        case .needModels:
            self = .needModels(
                digests: try container.decode([String].self, forKey: .digests),
                images: try container.decodeIfPresent([String].self, forKey: .images) ?? [])
        case .shown:
            self = .shown(
                sendID: try container.decode(UUID.self, forKey: .sendID),
                finishes: try container.decodeIfPresent(Bool.self, forKey: .finishes) ?? false,
                changes: try container.decodeIfPresent(Bool.self, forKey: .changes) ?? false)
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
        case .change:
            self = .change(try container.decode(ChangeRequest.self, forKey: .change))
        case .changeAction:
            self = .changeAction(try container.decode(ChangeAction.self, forKey: .change))
        case .changeState:
            self = .changeState(try container.decode(ChangeState.self, forKey: .change))
        case .changeTerms:
            self = .changeTerms(try container.decode(ChangeTerms.self, forKey: .change))
        case .pieceThumb:
            self = .pieceThumb(try container.decode(PieceThumb.self, forKey: .change))
        case .pieceThumbs:
            self = .pieceThumbs(try container.decode(PieceThumbs.self, forKey: .change))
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
        case .needModels(let digests, let images):
            try container.encode(Kind.needModels, forKey: .type)
            try container.encode(digests, forKey: .digests)
            if !images.isEmpty { try container.encode(images, forKey: .images) }
        case .shown(let sendID, let finishes, let changes):
            try container.encode(Kind.shown, forKey: .type)
            try container.encode(sendID, forKey: .sendID)
            if finishes { try container.encode(true, forKey: .finishes) }
            if changes { try container.encode(true, forKey: .changes) }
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
        case .change(let request):
            try container.encode(Kind.change, forKey: .type)
            try container.encode(request, forKey: .change)
        case .changeAction(let action):
            try container.encode(Kind.changeAction, forKey: .type)
            try container.encode(action, forKey: .change)
        case .changeState(let state):
            try container.encode(Kind.changeState, forKey: .type)
            try container.encode(state, forKey: .change)
        case .changeTerms(let terms):
            try container.encode(Kind.changeTerms, forKey: .type)
            try container.encode(terms, forKey: .change)
        case .pieceThumb(let thumb):
            try container.encode(Kind.pieceThumb, forKey: .type)
            try container.encode(thumb, forKey: .change)
        case .pieceThumbs(let thumbs):
            try container.encode(Kind.pieceThumbs, forKey: .type)
            try container.encode(thumbs, forKey: .change)
        }
    }
}
