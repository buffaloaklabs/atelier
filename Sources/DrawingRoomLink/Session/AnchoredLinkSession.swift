import AtelierCore
import Foundation

/// The Mac's session with its paired headset (decision 523): one scene at a time, the models the headset lacks sent
/// when it asks. There is no automatic reconnect: when the link ends, `ended` says so, and the owner sends again.
/// One send runs at a time; it honors its task's cancellation, and each wait for the headset's answer is bounded
/// (decision 530). What the headset says of changes comes on `changes`, during a send and between sends, and is never
/// taken for an answer to one (decision 2107).
public actor AnchoredLinkSession {
    /// How long a send waits for each answer from the headset.
    public static let answerDeadline: Duration = .seconds(30)

    private enum Wait {
        case message(LinkMessage)
        case ended
        case timedOut
        case canceled
    }

    private let channel: LinkChannel
    private let answerDeadline: Duration
    private var inbox: [LinkMessage] = []
    private var waiter: (id: UInt64, continuation: CheckedContinuation<Wait, Never>)?
    private var waits: UInt64 = 0
    private var sending = false
    /// How many `say(_:)`s are being written.
    private var saying = 0
    /// Whether a send waits for the headset's first answer to its scene.
    private var awaitingFirstAnswer = false
    private var endError: LinkError?
    private var isOver = false
    private var stopped = false
    private let endedContinuation: AsyncStream<LinkError?>.Continuation
    /// Yields once when the link ends: nil after `stop()`, else why.
    public nonisolated let ended: AsyncStream<LinkError?>
    /// What the headset says of changes, in order, the newest `changeBacklog` when nobody reads; it ends with the link.
    public nonisolated let changes: AsyncStream<HeadsetChange>
    private let changesContinuation: AsyncStream<HeadsetChange>.Continuation
    static let changeBacklog = 64

    init(channel: LinkChannel, answerDeadline: Duration = AnchoredLinkSession.answerDeadline) {
        self.channel = channel
        self.answerDeadline = answerDeadline
        (ended, endedContinuation) = AsyncStream.makeStream(of: LinkError?.self, bufferingPolicy: .bufferingNewest(1))
        (changes, changesContinuation) = AsyncStream.makeStream(
            of: HeadsetChange.self, bufferingPolicy: .bufferingNewest(Self.changeBacklog))
    }

    /// Starts reading what the headset sends.
    func begin() {
        Task { [channel, changesContinuation] in
            while true {
                do {
                    let incoming = try await channel.receive()
                    switch incoming {
                    case .message(.change(let request)):
                        changesContinuation.yield(.request(request))
                    case .message(.changeAction(let action)):
                        changesContinuation.yield(.action(action))
                    case .message(.pieceThumb(let thumb)):
                        changesContinuation.yield(.thumb(thumb))
                    case .message(let message):
                        self.deliver(message)
                    case .model(_, let file), .image(_, let file):
                        try? FileManager.default.removeItem(at: file)
                    case .unreadable:
                        // A newer headset's message this build does not know is passed over (decision 861).
                        continue
                    }
                } catch {
                    self.end(error as? LinkError ?? .closed)
                    return
                }
            }
        }
    }

    /// Sends the scene, answers `needModels` from `files` and `imageFiles` (both by digest), and returns the headset's
    /// `shown`, which says whether it draws finishes (decision 843); throws `.refused` with the headset's words,
    /// `.timedOut`, `.canceled`, `.malformed` when the headset asks for a model or image the scene does not list, or
    /// why the link ended. One at a time.
    @discardableResult
    public func send(
        _ scene: SceneMessage, files: [String: URL], imageFiles: [String: URL] = [:]
    ) async throws(LinkError) -> ShownAnswer {
        // One send at a time: a second while one runs is refused, not queued (decision 532).
        guard !sending else { throw .canceled }
        sending = true
        defer { sending = false }
        if isOver { throw endError ?? .closed }
        if Task.isCancelled { throw .canceled }
        // Set before the scene is written, so a headset that hangs up at once is not taken for a plain close.
        awaitingFirstAnswer = true
        defer { awaitingFirstAnswer = false }
        try await channel.send(.scene(scene))
        var sent: Set<String> = []
        var sentImages: Set<String> = []
        while true {
            let message: LinkMessage
            switch await next() {
            case .message(let next):
                message = next
                awaitingFirstAnswer = false
            case .ended: throw endError ?? .closed
            case .timedOut: throw .timedOut
            case .canceled: throw .canceled
            }
            switch message {
            case .needModels(let digests, let images):
                for digest in digests where sent.insert(digest).inserted {
                    guard let file = files[digest], scene.models.contains(where: { $0.digest == digest }) else {
                        throw .malformed("the headset asked for a model the scene does not name")
                    }
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                        .intValue
                    if Task.isCancelled { throw .canceled }
                    try await channel.sendModel(ModelHeader(digest: digest, byteCount: size ?? 0), from: file)
                }
                for digest in images where sentImages.insert(digest).inserted {
                    guard let file = imageFiles[digest],
                        let listed = scene.listedImages.first(where: { $0.digest == digest })
                    else { throw .malformed("the headset asked for an image the scene does not name") }
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                        .intValue
                    if Task.isCancelled { throw .canceled }
                    // A file gone since the scene was made is sent empty, so the headset completes without it
                    // (decision 843, as amended).
                    guard let size, size > 0 else {
                        try await channel.sendMissingImage(digest: digest, fileExtension: listed.fileExtension)
                        continue
                    }
                    let header = ImageHeader(digest: digest, fileExtension: listed.fileExtension, byteCount: size)
                    try await channel.sendImage(header, from: file)
                }
            case .shown(let sendID, let finishes, let changes) where sendID == scene.sendID:
                return ShownAnswer(finishes: finishes, changes: changes)
            case .refused(let sendID, let reason) where sendID == nil || sendID == scene.sendID:
                throw .refused(reason)
            default:
                continue
            }
        }
    }

    /// Tells the headset of a change, after whatever is being written; nothing waits for an answer.
    public func say(_ change: MacChange) async throws(LinkError) {
        if isOver { throw endError ?? .closed }
        saying += 1
        defer { saying -= 1 }
        try await channel.send(change.message)
    }

    /// Sends `stop` and closes; the headset keeps the scene. While anything is being sent its write may be stalled, so the
    /// link is closed without `stop`, which the headset takes the same way (decision 532).
    public func stop() async {
        guard !isOver else { return }
        stopped = true
        if !sending, saying == 0 { try? await channel.send(.stop) }
        await channel.close()
        end(nil)
    }

    private func deliver(_ message: LinkMessage) {
        if let waiter {
            self.waiter = nil
            waiter.continuation.resume(returning: .message(message))
        } else {
            inbox.append(message)
        }
    }

    /// The next message, or why there is none: the link ended, the deadline passed, or the task was canceled.
    private func next() async -> Wait {
        if !inbox.isEmpty { return .message(inbox.removeFirst()) }
        if isOver { return .ended }
        if Task.isCancelled { return .canceled }
        waits += 1
        let id = waits
        let deadline = answerDeadline
        let timer = Task { [weak self] in
            do {
                try await Task.sleep(for: deadline)
            } catch {
                return
            }
            await self?.resumeWaiter(id, with: .timedOut)
        }
        defer { timer.cancel() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiter = (id, $0) }
        } onCancel: {
            Task { await self.resumeWaiter(id, with: .canceled) }
        }
    }

    private func resumeWaiter(_ id: UInt64, with wait: Wait) {
        guard let waiter, waiter.id == id else { return }
        self.waiter = nil
        waiter.continuation.resume(returning: wait)
    }

    /// A headset that closes the link before any answer to a scene is likely too old to read it (decision 861).
    private func end(_ error: LinkError?) {
        guard !isOver else { return }
        isOver = true
        var error = error ?? .closed
        if awaitingFirstAnswer, error == .closed || error == .closedMidMessage { error = .closedBeforeAnswer }
        endError = stopped ? nil : error
        endedContinuation.yield(endError)
        endedContinuation.finish()
        changesContinuation.finish()
        waiter?.continuation.resume(returning: .ended)
        waiter = nil
    }
}

/// The headset's answer to a send it showed (decision 843).
public struct ShownAnswer: Sendable, Equatable {
    /// Whether the headset draws finishes; false from a build older than decision 843.
    public var finishes: Bool
    /// Whether its owner may ask for changes to the pieces (decision 2107).
    public var changes: Bool

    public init(finishes: Bool, changes: Bool = false) {
        self.finishes = finishes
        self.changes = changes
    }
}

extension AnchoredLinkConnector {
    /// A session with the paired headset `peer` under `record`'s key.
    public static func connect(
        with record: PairingRecord, to peer: LinkPeer, via transport: any LinkConnecting, workFolder: URL
    ) async throws(LinkError) -> AnchoredLinkSession {
        try checkVersion(of: peer)
        let stream = try await transport.connect(to: peer, key: record.preSharedKey)
        let session = AnchoredLinkSession(channel: LinkChannel(stream: stream, workFolder: workFolder))
        await session.begin()
        return session
    }
}
