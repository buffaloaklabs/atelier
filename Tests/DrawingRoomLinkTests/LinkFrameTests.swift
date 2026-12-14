import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// Frames: the header, the caps, and what a corrupted frame does (decision 523).
struct LinkFrameTests {
    @Test func aFrameStartsWithItsMagicAndVersion() throws {
        let frame = try LinkFrame.encode(.stop)
        #expect(Array(frame.prefix(8)) == Array("DRLK".utf8) + [1, 0, 0, 0])
        let header = try FrameHeader.decode(frame)
        #expect(header == FrameHeader(kind: .message, jsonLength: frame.count - 16, bodyLength: 0))
        #expect(
            FrameHeader(kind: .model, jsonLength: 0x0102_0304, bodyLength: 7).encoded().suffix(8)
                == Data([1, 2, 3, 4, 0, 0, 0, 7]))
    }

    @Test func aSceneOverFourMebibytesIsRefusedOnSend() throws {
        var scene = try sampleScene()
        scene.layoutName = String(repeating: "x", count: 5 * 1024 * 1024)
        #expect {
            try LinkFrame.encode(.scene(scene))
        } throws: { error in
            guard case .tooLarge(_, let limit) = error as? LinkError else { return false }
            return limit == 4_194_304
        }
    }

    @Test func aHeaderDeclaringTooMuchIsRefusedBeforeReading() {
        let json = FrameHeader(kind: .message, jsonLength: 5 * 1024 * 1024, bodyLength: 0).encoded()
        #expect(throws: LinkError.tooLarge(bytes: 5 * 1024 * 1024, limit: 4_194_304)) {
            try FrameHeader.decode(json)
        }
        let body = FrameHeader(kind: .model, jsonLength: 100, bodyLength: 512 * 1024 * 1024 + 1).encoded()
        #expect(throws: LinkError.tooLarge(bytes: 512 * 1024 * 1024 + 1, limit: 512 * 1024 * 1024)) {
            try FrameHeader.decode(body)
        }
        let modelJSON = FrameHeader(kind: .model, jsonLength: 64 * 1024 + 1, bodyLength: 1).encoded()
        #expect(throws: LinkError.tooLarge(bytes: 64 * 1024 + 1, limit: 64 * 1024)) {
            try FrameHeader.decode(modelJSON)
        }
    }

    @Test func anotherVersionIsRefused() throws {
        var bytes = [UInt8](try LinkFrame.encode(.stop))
        bytes[4] = 2
        #expect(throws: LinkError.unsupportedVersion(2)) { try FrameHeader.decode(Data(bytes)) }
    }

    @Test func aCorruptedFrameIsRefused() throws {
        let frame = try LinkFrame.encode(.stop)
        var bytes = [UInt8](frame)
        bytes[0] = UInt8(ascii: "X")
        #expect(throws: LinkError.badMagic) { try FrameHeader.decode(Data(bytes)) }

        let garbage = Data("{not json".utf8)
        let header = FrameHeader(kind: .message, jsonLength: garbage.count, bodyLength: 0)
        #expect(throws: LinkError.self) { try LinkFrame.decodeMessage(header: header, json: garbage) }

        let withBody = FrameHeader(kind: .message, jsonLength: 10, bodyLength: 1).encoded()
        #expect {
            try FrameHeader.decode(withBody)
        } throws: { error in
            guard case .malformed = error as? LinkError else { return false }
            return true
        }
        var kind = [UInt8](frame)
        kind[5] = 9
        #expect(throws: LinkError.self) { try FrameHeader.decode(Data(kind)) }
        #expect(throws: LinkError.self) { try FrameHeader.decode(frame.prefix(10)) }
    }

    @Test func aDigestMustBeSixtyFourHexDigits() throws {
        #expect(LinkFrame.isDigest(madeUpDigest("0")))
        #expect(LinkFrame.isDigest(String(repeating: "0123456789abcdef", count: 4)))
        #expect(!LinkFrame.isDigest(madeUpDigest("A")))
        #expect(!LinkFrame.isDigest(String(repeating: "a", count: 63)))
        #expect(!LinkFrame.isDigest(String(repeating: "a", count: 63) + "g"))
        var scene = try sampleScene()
        scene.models[0].digest = madeUpDigest("A")
        let frame = try LinkFrame.encode(.scene(scene))
        #expect {
            try LinkFrame.decodeMessage(header: try FrameHeader.decode(frame), json: frame.dropFirst(16))
        } throws: { error in
            guard case .malformed = error as? LinkError else { return false }
            return true
        }
        #expect(throws: LinkError.self) {
            try LinkFrame.encodeModelHeader(ModelHeader(digest: "abc", byteCount: 1))
        }
    }

    @Test func anImageFrameIsCapped() throws {
        let big = FrameHeader(kind: .image, jsonLength: 100, bodyLength: 128 * 1024 * 1024 + 1).encoded()
        #expect(throws: LinkError.tooLarge(bytes: 128 * 1024 * 1024 + 1, limit: 128 * 1024 * 1024)) {
            try FrameHeader.decode(big)
        }
        let fits = FrameHeader(kind: .image, jsonLength: 100, bodyLength: 128 * 1024 * 1024).encoded()
        #expect(try FrameHeader.decode(fits).kind == .image)
        #expect(throws: LinkError.self) { try FrameHeader.decode(fits, limits: .pairing) }
        let small = FrameHeader(kind: .image, jsonLength: 100, bodyLength: 1).encoded()
        #expect(throws: LinkError.self) { try FrameHeader.decode(small, limits: .pairing) }
        var unknown = [UInt8](small)
        unknown[5] = 3
        #expect {
            try FrameHeader.decode(Data(unknown))
        } throws: { error in
            guard case .malformed = error as? LinkError else { return false }
            return true
        }
        let header = ImageHeader(digest: madeUpDigest(), fileExtension: .jpg, byteCount: 12)
        let frame = try LinkFrame.encodeImageHeader(header)
        let decoded = try FrameHeader.decode(frame)
        #expect(decoded.kind == .image && decoded.bodyLength == 12)
        #expect(try LinkFrame.decodeImageHeader(header: decoded, json: frame.dropFirst(16)) == header)
        #expect(throws: LinkError.self) {
            try LinkFrame.encodeImageHeader(ImageHeader(digest: "abc", fileExtension: .png, byteCount: 1))
        }
    }
}
