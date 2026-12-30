import AtelierCore
import CryptoKit
import Foundation

/// What a channel receives: a message, a model written to a file and checked against its digest, an image written to
/// a file and not checked here (decision 842: the cache checks it, so a damaged image is refused in words and the
/// link goes on), or a message frame read whole whose JSON this build cannot read (decision 861), after which the
/// channel goes on at the next frame.
public enum LinkIncoming: Sendable, Equatable {
    case message(LinkMessage)
    case model(ModelHeader, file: URL)
    case image(ImageHeader, file: URL)
    case unreadable(UnreadableMessage)

    /// The file a model or an image was written to, which its reader deletes when it does not keep it.
    public var file: URL? {
        switch self {
        case .model(_, let file), .image(_, let file): file
        case .message, .unreadable: nil
        }
    }
}

/// A message frame whose JSON does not decode, or decodes to something the link refuses, as a newer build's may: what
/// its JSON says of itself, read leniently, and why it was not read (decision 861).
public struct UnreadableMessage: Sendable, Equatable {
    /// The message's `type`, when its JSON names one.
    public var type: String?
    /// A scene's `sendID`, when it can be read.
    public var sendID: UUID?
    /// Why the message was not read, in the link's words.
    public var reason: String

    public init(type: String?, sendID: UUID?, reason: String) {
        self.type = type
        self.sendID = sendID
        self.reason = reason
    }
}

/// Frames over a `ByteStream` (decision 523): messages as JSON, models streamed from and to files in 1 MiB chunks and
/// hashed as they pass, never held whole in memory. Frames go out whole, one after another: a message sent while a
/// model is going out waits for the model's end (decision 2107).
public actor LinkChannel {
    /// A model's bytes move in chunks of this size.
    public static let chunkSize = 1 << 20

    private let stream: any ByteStream
    private let limits: FrameLimits
    private let workFolder: URL
    private var buffer = Data()
    /// Whether a frame is being written, and the writers waiting for their turn, in order.
    private var isWriting = false
    private var writers: [CheckedContinuation<Void, Never>] = []
    /// When bytes last arrived, in the middle of a model too, so a long one is not taken for silence.
    public private(set) var lastHeard: ContinuousClock.Instant?

    /// `workFolder` receives each model under a fresh name.
    public init(stream: any ByteStream, limits: FrameLimits = .standard, workFolder: URL) {
        self.stream = stream
        self.limits = limits
        self.workFolder = workFolder
    }

    public func send(_ message: LinkMessage) async throws(LinkError) {
        let frame = try LinkFrame.encode(message, limits: limits)
        await takeTurn()
        defer { endTurn() }
        try await stream.write(frame)
    }

    /// Sends the model in `file`, which must be `header.byteCount` bytes long.
    public func sendModel(_ header: ModelHeader, from file: URL) async throws(LinkError) {
        let frame = try LinkFrame.encodeModelHeader(header, limits: limits)
        try await sendBody(frame, byteCount: header.byteCount, from: file, noun: "model")
    }

    /// Sends the image in `file`, which must be `header.byteCount` bytes long (decision 842).
    public func sendImage(_ header: ImageHeader, from file: URL) async throws(LinkError) {
        let frame = try LinkFrame.encodeImageHeader(header, limits: limits)
        try await sendBody(frame, byteCount: header.byteCount, from: file, noun: "image")
    }

    /// Sends an image frame with no body: the Mac no longer has the image the headset asked for, so the headset
    /// completes the scene without it (decision 843, as amended).
    public func sendMissingImage(digest: String, fileExtension: SurfaceImage.FileExtension) async throws(LinkError) {
        let frame = try LinkFrame.encodeImageHeader(
            ImageHeader(digest: digest, fileExtension: fileExtension, byteCount: 0), limits: limits)
        await takeTurn()
        defer { endTurn() }
        try await stream.write(frame)
    }

    private func takeTurn() async {
        guard isWriting else {
            isWriting = true
            return
        }
        await withCheckedContinuation { writers.append($0) }
    }

    /// Hands the turn to the next writer. One whose link has closed meanwhile fails at its own write.
    private func endTurn() {
        if writers.isEmpty {
            isWriting = false
        } else {
            writers.removeFirst().resume()
        }
    }

    /// Writes `frame` (a header and its JSON), then `byteCount` bytes of `file` in chunks.
    private func sendBody(_ frame: Data, byteCount: Int, from file: URL, noun: String) async throws(LinkError) {
        let handle: FileHandle
        do {
            let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
            guard size == byteCount else {
                throw LinkError.malformed("a \(noun) file is not the size its header declares")
            }
            handle = try FileHandle(forReadingFrom: file)
        } catch let error as LinkError {
            throw error
        } catch {
            throw .transport("a \(noun) file cannot be read: \(error.localizedDescription)")
        }
        defer { try? handle.close() }
        await takeTurn()
        defer { endTurn() }
        try await stream.write(frame)
        var remaining = byteCount
        while remaining > 0 {
            let piece: Data
            do {
                piece = try handle.read(upToCount: min(remaining, Self.chunkSize)) ?? Data()
            } catch {
                throw .transport("a \(noun) file cannot be read: \(error.localizedDescription)")
            }
            guard !piece.isEmpty else { throw .malformed("a \(noun) file ended before its declared size") }
            try await stream.write(piece)
            remaining -= piece.count
        }
    }

    /// The next frame: `.closed` at a clean end between frames, `.closedMidMessage` when the stream ends inside one.
    /// A message frame whose header is sound but whose JSON does not decode or check is `.unreadable`, not thrown: the
    /// frame was read whole, so the next one can still be read (decision 861). A frame refused by its header, which
    /// leaves the stream mid-frame, still throws.
    public func receive() async throws(LinkError) -> LinkIncoming {
        guard try await fill(FrameHeader.size, atFrameStart: true) else { throw .closed }
        let header = try FrameHeader.decode(take(FrameHeader.size), limits: limits)
        guard try await fill(header.jsonLength, atFrameStart: false) else { throw .closedMidMessage }
        let json = take(header.jsonLength)
        switch header.kind {
        case .message:
            do throws(LinkError) {
                return .message(try LinkFrame.decodeMessage(header: header, json: json, limits: limits))
            } catch {
                let envelope = LinkFrame.envelope(of: json)
                let reason: String =
                    switch error {
                    case .malformed(let words): words
                    default: String(describing: error)
                    }
                return .unreadable(UnreadableMessage(type: envelope.type, sendID: envelope.sendID, reason: reason))
            }
        case .model:
            let model = try LinkFrame.decodeModelHeader(header: header, json: json)
            let file = workFolder.appending(path: "incoming-\(UUID().uuidString).usdz")
            do throws(LinkError) {
                let digest = try await receiveBody(byteCount: model.byteCount, into: file, noun: "model")
                guard digest == model.digest else { throw LinkError.modelDigestMismatch(expected: model.digest) }
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            return .model(model, file: file)
        case .image:
            let image = try LinkFrame.decodeImageHeader(header: header, json: json)
            let file = workFolder.appending(path: "incoming-\(UUID().uuidString).\(image.fileExtension.rawValue)")
            do throws(LinkError) {
                // Read whole, the frame ends where it should, so a damaged image is the cache's to refuse.
                _ = try await receiveBody(byteCount: image.byteCount, into: file, noun: "image")
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            return .image(image, file: file)
        }
    }

    public func close() async {
        await stream.close()
    }

    /// Writes the frame's `byteCount` bytes of body to `file`, and returns their SHA-256; `noun` names the body in a
    /// failure's words.
    private func receiveBody(byteCount: Int, into file: URL, noun: String) async throws(LinkError) -> String {
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: file)
        else { throw .transport("a \(noun) cannot be written to the work folder") }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = byteCount
        while remaining > 0 {
            if buffer.isEmpty {
                let piece = try await stream.read(upTo: min(remaining, Self.chunkSize))
                guard !piece.isEmpty else { throw .closedMidMessage }
                lastHeard = .now
                buffer = piece
            }
            let piece = take(min(remaining, buffer.count))
            hasher.update(data: piece)
            do {
                try handle.write(contentsOf: piece)
            } catch {
                throw .transport("a \(noun) cannot be written to the work folder: \(error.localizedDescription)")
            }
            remaining -= piece.count
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads until the buffer holds `count` bytes; false when the stream ends first, which at a frame's start with
    /// nothing read is a clean end. Bytes read past `count` stay in the buffer for the next frame.
    private func fill(_ count: Int, atFrameStart: Bool) async throws(LinkError) -> Bool {
        while buffer.count < count {
            let piece = try await stream.read(upTo: min(count - buffer.count, Self.chunkSize))
            if piece.isEmpty {
                if atFrameStart && buffer.isEmpty { return false }
                throw .closedMidMessage
            }
            lastHeard = .now
            buffer.append(piece)
        }
        return true
    }

    private func take(_ count: Int) -> Data {
        let taken = Data(buffer.prefix(count))
        buffer = Data(buffer.dropFirst(count))
        return taken
    }
}
