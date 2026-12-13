import CryptoKit
import Foundation

/// What a channel receives: a message, a model written to a file and checked against its digest, or a message frame
/// read whole whose JSON this build cannot read (decision 861), after which the channel goes on at the next frame.
public enum LinkIncoming: Sendable, Equatable {
    case message(LinkMessage)
    case model(ModelHeader, file: URL)
    case unreadable(UnreadableMessage)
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
/// hashed as they pass, never held whole in memory.
public actor LinkChannel {
    /// A model's bytes move in chunks of this size.
    public static let chunkSize = 1 << 20

    private let stream: any ByteStream
    private let limits: FrameLimits
    private let workFolder: URL
    private var buffer = Data()

    /// `workFolder` receives each model under a fresh name.
    public init(stream: any ByteStream, limits: FrameLimits = .standard, workFolder: URL) {
        self.stream = stream
        self.limits = limits
        self.workFolder = workFolder
    }

    public func send(_ message: LinkMessage) async throws(LinkError) {
        try await stream.write(try LinkFrame.encode(message, limits: limits))
    }

    /// Sends the model in `file`, which must be `header.byteCount` bytes long.
    public func sendModel(_ header: ModelHeader, from file: URL) async throws(LinkError) {
        let handle: FileHandle
        do {
            let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
            guard size == header.byteCount else {
                throw LinkError.malformed("a model file is not the size its header declares")
            }
            handle = try FileHandle(forReadingFrom: file)
        } catch let error as LinkError {
            throw error
        } catch {
            throw .transport("a model file cannot be read: \(error.localizedDescription)")
        }
        defer { try? handle.close() }
        try await stream.write(try LinkFrame.encodeModelHeader(header, limits: limits))
        var remaining = header.byteCount
        while remaining > 0 {
            let piece: Data
            do {
                piece = try handle.read(upToCount: min(remaining, Self.chunkSize)) ?? Data()
            } catch {
                throw .transport("a model file cannot be read: \(error.localizedDescription)")
            }
            guard !piece.isEmpty else { throw .malformed("a model file ended before its declared size") }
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
            do {
                try await receiveBody(of: model, into: file)
            } catch {
                try? FileManager.default.removeItem(at: file)
                throw error
            }
            return .model(model, file: file)
        }
    }

    public func close() async {
        await stream.close()
    }

    private func receiveBody(of model: ModelHeader, into file: URL) async throws(LinkError) {
        guard FileManager.default.createFile(atPath: file.path, contents: nil),
            let handle = try? FileHandle(forWritingTo: file)
        else { throw .transport("a model cannot be written to the work folder") }
        defer { try? handle.close() }
        var hasher = SHA256()
        var remaining = model.byteCount
        while remaining > 0 {
            if buffer.isEmpty {
                let piece = try await stream.read(upTo: min(remaining, Self.chunkSize))
                guard !piece.isEmpty else { throw .closedMidMessage }
                buffer = piece
            }
            let piece = take(min(remaining, buffer.count))
            hasher.update(data: piece)
            do {
                try handle.write(contentsOf: piece)
            } catch {
                throw .transport("a model cannot be written to the work folder: \(error.localizedDescription)")
            }
            remaining -= piece.count
        }
        let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard digest == model.digest else { throw .modelDigestMismatch(expected: model.digest) }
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
