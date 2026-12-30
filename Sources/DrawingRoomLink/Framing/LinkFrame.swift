import AtelierCore
import Foundation

/// What a frame carries: a message (JSON, no body), a model (a JSON `ModelHeader`, then the model's bytes) or an image
/// (a JSON `ImageHeader`, then the image's bytes; decision 842).
public enum FrameKind: UInt8, Sendable {
    case message = 0
    case model = 1
    case image = 2
}

/// A frame's first 16 bytes, big-endian (decision 523): `DRLK`, the version, the kind, two reserved zero bytes, the
/// JSON's length and the body's length.
public struct FrameHeader: Sendable, Equatable {
    public static let size = 16
    public static let magic: [UInt8] = Array("DRLK".utf8)
    public static let version: UInt8 = 1

    public var kind: FrameKind
    public var jsonLength: Int
    public var bodyLength: Int

    public init(kind: FrameKind, jsonLength: Int, bodyLength: Int) {
        self.kind = kind
        self.jsonLength = jsonLength
        self.bodyLength = bodyLength
    }

    public func encoded() -> Data {
        var bytes = Self.magic
        bytes.append(Self.version)
        bytes.append(kind.rawValue)
        bytes += [0, 0]
        bytes += Self.bigEndian(UInt32(jsonLength))
        bytes += Self.bigEndian(UInt32(bodyLength))
        return Data(bytes)
    }

    /// The header in `bytes`' first 16, checked: the magic, the version, the kind, the reserved bytes, a message with
    /// no body, and each length within `limits`, all before anything after it is read.
    public static func decode(_ bytes: Data, limits: FrameLimits = .standard) throws(LinkError) -> FrameHeader {
        let raw = [UInt8](bytes.prefix(size))
        guard raw.count == size else { throw .malformed("a frame header is \(raw.count) bytes, not \(size)") }
        guard Array(raw[0..<4]) == magic else { throw .badMagic }
        guard raw[4] == version else { throw .unsupportedVersion(raw[4]) }
        guard let kind = FrameKind(rawValue: raw[5]) else { throw .malformed("an unknown frame kind, \(raw[5])") }
        guard raw[6] == 0, raw[7] == 0 else { throw .malformed("a frame's reserved bytes are not zero") }
        let jsonLength = Int(integer(raw[8..<12]))
        let bodyLength = Int(integer(raw[12..<16]))
        switch kind {
        case .message:
            guard jsonLength <= limits.messageJSON else {
                throw .tooLarge(bytes: jsonLength, limit: limits.messageJSON)
            }
            guard bodyLength == 0 else { throw .malformed("a message frame carries a body") }
        case .model:
            guard jsonLength <= limits.modelJSON else { throw .tooLarge(bytes: jsonLength, limit: limits.modelJSON) }
            guard bodyLength <= limits.modelBody else { throw .tooLarge(bytes: bodyLength, limit: limits.modelBody) }
        case .image:
            guard jsonLength <= limits.modelJSON else { throw .tooLarge(bytes: jsonLength, limit: limits.modelJSON) }
            guard bodyLength <= limits.imageBody else { throw .tooLarge(bytes: bodyLength, limit: limits.imageBody) }
        }
        return FrameHeader(kind: kind, jsonLength: jsonLength, bodyLength: bodyLength)
    }

    private static func bigEndian(_ value: UInt32) -> [UInt8] {
        [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
    }

    private static func integer(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

/// The caps on a frame's parts (decision 523), checked before anything is read or allocated.
public struct FrameLimits: Sendable, Equatable {
    /// A message's JSON: 4 MiB, the scene cap.
    public var messageJSON: Int
    /// A model frame's JSON header: 64 KiB.
    public var modelJSON: Int
    /// A model's bytes: 512 MiB.
    public var modelBody: Int
    /// An image's bytes: 128 MiB (decision 842). An image frame's JSON header is capped by `modelJSON`.
    public var imageBody: Int

    public init(messageJSON: Int, modelJSON: Int, modelBody: Int, imageBody: Int = 128 * 1024 * 1024) {
        self.messageJSON = messageJSON
        self.modelJSON = modelJSON
        self.modelBody = modelBody
        self.imageBody = imageBody
    }

    public static let standard = FrameLimits(
        messageJSON: 4 * 1024 * 1024, modelJSON: 64 * 1024, modelBody: 512 * 1024 * 1024,
        imageBody: 128 * 1024 * 1024)

    /// The pairing connection's (decision 530): a key and a name, so 16 KiB of JSON and no model or image at all.
    public static let pairing = FrameLimits(messageJSON: 16 * 1024, modelJSON: 0, modelBody: 0, imageBody: 0)
}

/// Encoding and decoding frames.
public enum LinkFrame {
    /// A message frame: the header, then the message's JSON; `.tooLarge` over the message cap.
    public static func encode(_ message: LinkMessage, limits: FrameLimits = .standard) throws(LinkError) -> Data {
        let json: Data
        do {
            json = try ContractCoding.encoder.encode(message)
        } catch {
            throw .malformed("the message does not encode: \(error)")
        }
        guard json.count <= limits.messageJSON else { throw .tooLarge(bytes: json.count, limit: limits.messageJSON) }
        return FrameHeader(kind: .message, jsonLength: json.count, bodyLength: 0).encoded() + json
    }

    /// A model frame's header and JSON; the model's `header.byteCount` bytes follow.
    public static func encodeModelHeader(
        _ header: ModelHeader, limits: FrameLimits = .standard
    ) throws(LinkError) -> Data {
        guard isDigest(header.digest) else { throw .malformed("a model digest is not 64 lowercase hex digits") }
        guard header.byteCount >= 0, header.byteCount <= limits.modelBody else {
            throw .tooLarge(bytes: header.byteCount, limit: limits.modelBody)
        }
        let json: Data
        do {
            json = try ContractCoding.encoder.encode(header)
        } catch {
            throw .malformed("the model header does not encode: \(error)")
        }
        guard json.count <= limits.modelJSON else { throw .tooLarge(bytes: json.count, limit: limits.modelJSON) }
        return FrameHeader(kind: .model, jsonLength: json.count, bodyLength: header.byteCount).encoded() + json
    }

    /// An image frame's header and JSON (decision 842); the image's `header.byteCount` bytes follow.
    public static func encodeImageHeader(
        _ header: ImageHeader, limits: FrameLimits = .standard
    ) throws(LinkError) -> Data {
        guard isDigest(header.digest) else { throw .malformed("an image digest is not 64 lowercase hex digits") }
        guard header.byteCount >= 0, header.byteCount <= limits.imageBody else {
            throw .tooLarge(bytes: header.byteCount, limit: limits.imageBody)
        }
        let json: Data
        do {
            json = try ContractCoding.encoder.encode(header)
        } catch {
            throw .malformed("the image header does not encode: \(error)")
        }
        guard json.count <= limits.modelJSON else { throw .tooLarge(bytes: json.count, limit: limits.modelJSON) }
        return FrameHeader(kind: .image, jsonLength: json.count, bodyLength: header.byteCount).encoded() + json
    }

    /// The `ImageHeader` an image frame's JSON holds, checked against the frame's body length.
    public static func decodeImageHeader(header: FrameHeader, json: Data) throws(LinkError) -> ImageHeader {
        guard header.kind == .image else { throw .malformed("a frame that is not an image read as one") }
        let image: ImageHeader
        do {
            image = try ContractCoding.decoder.decode(ImageHeader.self, from: json)
        } catch {
            throw .malformed("an image header does not decode: \(error)")
        }
        guard isDigest(image.digest) else { throw .malformed("an image digest is not 64 lowercase hex digits") }
        guard image.byteCount == header.bodyLength else {
            throw .malformed("an image's declared size is not its frame's body length")
        }
        return image
    }

    /// The message a message frame's JSON holds, checked: a scene through `SceneMessage.checked`, and every digest
    /// named.
    public static func decodeMessage(
        header: FrameHeader, json: Data, limits: FrameLimits = .standard
    ) throws(LinkError) -> LinkMessage {
        guard header.kind == .message else { throw .malformed("a model or image frame read as a message") }
        guard json.count == header.jsonLength else { throw .malformed("a message's JSON is not its declared length") }
        let message: LinkMessage
        do {
            message = try ContractCoding.decoder.decode(LinkMessage.self, from: json)
        } catch {
            throw .malformed("a message does not decode: \(error)")
        }
        switch message {
        case .scene(let scene):
            return .scene(try scene.checked(limits: limits))
        case .needModels(let digests, let images):
            guard digests.allSatisfy(isDigest) else { throw .malformed("a needed model's digest is not valid") }
            guard images.allSatisfy(isDigest) else { throw .malformed("a needed image's digest is not valid") }
            return message
        case .change(let request):
            try request.check()
            return message
        case .changeAction(let action):
            try action.check()
            return message
        case .changeState(let state):
            try state.check()
            return message
        case .changeTerms(let terms):
            try terms.check()
            return message
        case .pieceThumb(let thumb):
            try thumb.check()
            return message
        case .pieceThumbs(let thumbs):
            try thumbs.check()
            return message
        default:
            return message
        }
    }

    /// What a message's JSON says of itself, read leniently so that a message this build cannot decode, as a newer
    /// build's scene with a furniture kind it does not know, can still be answered: its `type`, and a scene's
    /// `sendID` (decision 861). Either is nil when it is missing or not what it should be.
    public static func envelope(of json: Data) -> (type: String?, sendID: UUID?) {
        guard let envelope = try? ContractCoding.decoder.decode(Envelope.self, from: json) else { return (nil, nil) }
        return (envelope.type, envelope.sendID)
    }

    /// The `ModelHeader` a model frame's JSON holds, checked against the frame's body length.
    public static func decodeModelHeader(header: FrameHeader, json: Data) throws(LinkError) -> ModelHeader {
        guard header.kind == .model else { throw .malformed("a message frame read as a model") }
        let model: ModelHeader
        do {
            model = try ContractCoding.decoder.decode(ModelHeader.self, from: json)
        } catch {
            throw .malformed("a model header does not decode: \(error)")
        }
        guard isDigest(model.digest) else { throw .malformed("a model digest is not 64 lowercase hex digits") }
        guard model.byteCount == header.bodyLength else {
            throw .malformed("a model's declared size is not its frame's body length")
        }
        return model
    }

    /// A message's `type` and a scene's `sendID`, each read only if it is there and of the right kind.
    private struct Envelope: Decodable {
        var type: String?
        var sendID: UUID?

        private enum Keys: String, CodingKey {
            case type, scene, sendID
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            type = try? container.decodeIfPresent(String.self, forKey: .type)
            let scene = try? container.nestedContainer(keyedBy: Keys.self, forKey: .scene)
            sendID = (try? scene?.decodeIfPresent(UUID.self, forKey: .sendID)) ?? nil
        }
    }

    /// Whether `text` is 64 lowercase hex digits, a SHA-256 as the link writes it.
    public static func isDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
