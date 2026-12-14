import CryptoKit
import Foundation
import Testing

@testable import DrawingRoomLink

/// Frames over a byte stream, and models streamed through files (decision 523).
struct LinkChannelTests {
    /// A made-up model of `count` bytes in `folder`, and its digest.
    static func madeUpModel(bytes count: Int, in folder: URL) throws -> (URL, ModelHeader) {
        var generator = SystemRandomNumberGenerator()
        let bytes = Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let file = folder.appending(path: "model.usdz")
        try bytes.write(to: file)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return (file, ModelHeader(digest: digest, byteCount: count))
    }

    static func contents(of folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
    }

    @Test(arguments: [1, 7, 4096, 65_536])
    func framesArriveWhateverTheReadSizes(_ chunk: Int) async throws {
        let (mac, headset) = MemoryByteStream.pair(chunk: chunk)
        let sender = LinkChannel(stream: mac, workFolder: try temporaryFolder())
        let receiver = LinkChannel(stream: headset, workFolder: try temporaryFolder())
        let messages: [LinkMessage] = [
            .scene(try sampleScene()), .needModels(digests: [madeUpDigest()], images: []), .stop,
        ]
        for message in messages {
            try await sender.send(message)
        }
        for message in messages {
            #expect(try await receiver.receive() == .message(message))
        }
    }

    @Test func aModelStreamsToAFileAndItsDigestIsChecked() async throws {
        let source = try temporaryFolder()
        let work = try temporaryFolder()
        let (file, header) = try Self.madeUpModel(bytes: 3 * 1024 * 1024 + 17, in: source)
        let (mac, headset) = MemoryByteStream.pair()
        let sender = LinkChannel(stream: mac, workFolder: source)
        let receiver = LinkChannel(stream: headset, workFolder: work)
        async let sent: Void = sender.sendModel(header, from: file)
        let incoming = try await receiver.receive()
        try await sent
        guard case .model(let received, let path) = incoming else {
            Issue.record("expected a model, got \(incoming)")
            return
        }
        #expect(received == header)
        #expect(try Data(contentsOf: path) == Data(contentsOf: file))
        #expect(path.deletingLastPathComponent().standardizedFileURL == work.standardizedFileURL)
    }

    @Test func aModelWhoseBytesDifferFromItsDigestIsRefused() async throws {
        let source = try temporaryFolder()
        let work = try temporaryFolder()
        let (file, header) = try Self.madeUpModel(bytes: 200_000, in: source)
        let wrong = ModelHeader(digest: madeUpDigest("c"), byteCount: header.byteCount)
        let (mac, headset) = MemoryByteStream.pair()
        let sender = LinkChannel(stream: mac, workFolder: source)
        let receiver = LinkChannel(stream: headset, workFolder: work)
        async let sent: Void = sender.sendModel(wrong, from: file)
        await #expect(throws: LinkError.modelDigestMismatch(expected: madeUpDigest("c"))) {
            try await receiver.receive()
        }
        try await sent
        #expect(try Self.contents(of: work).isEmpty)
    }

    @Test func aStreamThatEndsMidFrameSaysSo() async throws {
        let work = try temporaryFolder()
        let (mac, headset) = MemoryByteStream.pair()
        let receiver = LinkChannel(stream: headset, workFolder: work)
        let frame = try LinkFrame.encode(.stop)
        try await mac.write(frame.prefix(10))
        await mac.cut()
        await #expect(throws: LinkError.closedMidMessage) { try await receiver.receive() }

        // A model cut partway leaves no file behind.
        let (file, header) = try Self.madeUpModel(bytes: 100_000, in: try temporaryFolder())
        let (other, end) = MemoryByteStream.pair()
        try await other.write(try LinkFrame.encodeModelHeader(header) + Data(try Data(contentsOf: file).prefix(5_000)))
        await other.cut()
        await #expect(throws: LinkError.closedMidMessage) {
            try await LinkChannel(stream: end, workFolder: work).receive()
        }
        #expect(try Self.contents(of: work).isEmpty)
    }

    @Test func aCleanEndIsClosed() async throws {
        let (mac, headset) = MemoryByteStream.pair()
        let receiver = LinkChannel(stream: headset, workFolder: try temporaryFolder())
        await mac.close()
        await #expect(throws: LinkError.closed) { try await receiver.receive() }
    }

    @Test func aChannelCarriesAnImage() async throws {
        let source = try temporaryFolder()
        let work = try temporaryFolder()
        let (file, model) = try Self.madeUpModel(bytes: 70_000, in: source)
        let header = ImageHeader(digest: model.digest, fileExtension: .png, byteCount: model.byteCount)
        let (mac, headset) = MemoryByteStream.pair()
        let sender = LinkChannel(stream: mac, workFolder: source)
        let receiver = LinkChannel(stream: headset, workFolder: work)
        async let sent: Void = sender.sendImage(header, from: file)
        let incoming = try await receiver.receive()
        try await sent
        guard case .image(let received, let path) = incoming else {
            Issue.record("expected an image, got \(incoming)")
            return
        }
        #expect(received == header)
        #expect(path.pathExtension == "png")
        #expect(try Data(contentsOf: path) == Data(contentsOf: file))

        // A body shorter than its header says ends the channel with an error, and leaves no file.
        let (other, end) = MemoryByteStream.pair()
        let short = try temporaryFolder()
        try await other.write(try LinkFrame.encodeImageHeader(header) + Data(try Data(contentsOf: file).prefix(5_000)))
        await other.cut()
        await #expect(throws: LinkError.closedMidMessage) {
            try await LinkChannel(stream: end, workFolder: short).receive()
        }
        #expect(try Self.contents(of: short).isEmpty)
    }
}
