#if os(macOS)
    import AtelierCore
    import AtelierStudioUI
    import DrawingRoomLink
    import Foundation
    import Synchronization

    /// The anchored viewer over `DrawingRoomLink` (decision 526): pairs with a Vision Pro showing a code, connects to the
    /// paired one, and sends each payload as a scene, the models it lacks when it asks. The app makes it with the live
    /// browser, transport and keychain (`StudioAppSupport`); tests make it over `MemoryLinkNetwork`.
    @MainActor
    public final class AnchoredViewer: AnchoredViewerSending {
        private let browser: any LinkBrowsing
        private let transport: any LinkConnecting
        private let keys: any LinkKeyStore
        private let macID: UUID
        private let macName: String
        private let workFolder: URL
        private let discoveryTimeout: Duration
        private let digests = ModelDigests()
        private var session: AnchoredLinkSession?
        /// Bumped with each session, so a late end of an old one is not taken for the current one's.
        private var sessionNumber = 0
        public var sessionEnded: (@MainActor (String?) -> Void)?
        public var heard: (@MainActor (HeadsetChange) -> Void)?

        public init(
            browser: any LinkBrowsing, transport: any LinkConnecting, keys: any LinkKeyStore, macID: UUID,
            macName: String, workFolder: URL, discoveryTimeout: Duration = .seconds(3)
        ) {
            self.browser = browser
            self.transport = transport
            self.keys = keys
            self.macID = macID
            self.macName = macName
            self.workFolder = workFolder
            self.discoveryTimeout = discoveryTimeout
        }

        public var pairedName: String? { (try? keys.record())?.peerName }

        public var isConnected: Bool { session != nil }

        public func pair(code: String) async throws(AnchoredViewerError) -> String {
            guard let code = PairingCode(typed: code) else { throw .wrongCode }
            let (offering, seen) = await discover { $0.first { $0.offersPairing } }
            guard let peer = offering else { throw seen.isEmpty ? .noHeadset : .pairingNotOffered }
            do throws(LinkError) {
                let record = try await AnchoredLinkConnector.pair(
                    code: code, with: peer, macID: macID, macName: macName, via: transport, keys: keys,
                    workFolder: workFolder)
                return record.peerName
            } catch {
                throw Self.viewerError(error, pairing: true)
            }
        }

        public func start() async throws(AnchoredViewerError) -> String {
            let kept: PairingRecord?
            do {
                kept = try keys.record()
            } catch {
                throw .failed("The pairing could not be read from the keychain: \(error.localizedDescription)")
            }
            guard let record = kept else { throw .notPaired }
            if session != nil { await stop() }
            let (found, _) = await discover { $0.first { $0.id == record.peerID } }
            guard let peer = found else { throw .noHeadset }
            let opened: AnchoredLinkSession
            do throws(LinkError) {
                opened = try await AnchoredLinkConnector.connect(
                    with: record, to: peer, via: transport, workFolder: workFolder)
            } catch {
                throw Self.viewerError(error, pairing: false)
            }
            // Canceled as it opened: another may be opening in its place.
            if Task.isCancelled {
                await opened.stop()
                throw .canceled
            }
            sessionNumber += 1
            let number = sessionNumber
            session = opened
            Task { [weak self] in
                for await change in opened.changes {
                    // One that comes late, of a session replaced since, is not this one's.
                    guard let self, number == self.sessionNumber else { return }
                    self.heard?(change)
                }
            }
            Task { [weak self] in
                var ended = opened.ended.makeAsyncIterator()
                let why = await ended.next() ?? nil
                self?.sessionDidEnd(number, why)
            }
            return record.peerName
        }

        public func send(_ payload: AnchoredPayload) async throws(AnchoredViewerError) -> AnchoredShown {
            guard let session else { throw .failed("No session is open.") }
            var made: (scene: SceneMessage, files: [String: URL], imageFiles: [String: URL], notes: [String])
            do {
                made = try await SceneMessage.make(
                    room: payload.room, layout: payload.layout, layoutName: payload.name,
                    invalidSummary: payload.invalidSummary, pieceModels: payload.pieceModels,
                    imageFiles: payload.imageFiles, pieceImages: payload.pieceImages, digests: digests)
            } catch {
                throw Self.sceneError(error)
            }
            made.scene.proposed = payload.proposed.isEmpty ? nil : payload.proposed
            made.scene.takesChanges = payload.takesChanges ? true : nil
            do throws(LinkError) {
                let shown = try await session.send(made.scene, files: made.files, imageFiles: made.imageFiles)
                return AnchoredShown(drawsFinishes: shown.finishes, notes: made.notes)
            } catch {
                throw Self.viewerError(error, pairing: false)
            }
        }

        /// A change that cannot be said is not said again: the link has ended, which `sessionEnded` tells.
        public func say(_ change: MacChange) async {
            try? await session?.say(change)
        }

        public func stop() async {
            guard let session else { return }
            self.session = nil
            sessionNumber += 1
            await session.stop()
            sessionEnded?(nil)
        }

        public func unpair() throws {
            try keys.forget()
            if session != nil { Task { await stop() } }
        }

        private func sessionDidEnd(_ number: Int, _ why: LinkError?) {
            guard number == sessionNumber, session != nil else { return }
            session = nil
            sessionEnded?(why.map { Self.endWords($0) })
        }

        /// The first peer `match` picks within the discovery timeout, and every peer seen last.
        private func discover(
            _ match: @escaping @Sendable ([LinkPeer]) -> LinkPeer?
        ) async -> (LinkPeer?, [LinkPeer]) {
            let seen = Mutex<[LinkPeer]>([])
            let peers = browser.peers()
            let timeout = discoveryTimeout
            let found = await withTaskGroup(of: LinkPeer?.self) { group in
                group.addTask {
                    for await list in peers {
                        seen.withLock { $0 = list }
                        if let peer = match(list) { return peer }
                    }
                    return nil
                }
                group.addTask {
                    try? await Task.sleep(for: timeout)
                    return nil
                }
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
            return (found, seen.withLock { $0 })
        }

        /// Why the scene could not be made, as the window says it: a room or layout that no longer validates once its
        /// floor and tiled images are removed for the headset (`HeadsetSurfaces.stripped`) says so, and anything else
        /// is a file that could not be read.
        static func sceneError(_ error: any Error) -> AnchoredViewerError {
            if let invalid = error as? ValidationError {
                let problems = invalid.issues.map(\.description).joined(separator: "; ")
                return .failed("The room or layout could not be prepared for the Vision Pro: \(problems)")
            }
            return .failed("A piece's model or an image could not be read: \(error.localizedDescription)")
        }

        /// A link error as the window says it.
        static func viewerError(_ error: LinkError, pairing: Bool) -> AnchoredViewerError {
            switch error {
            case .handshakeFailed:
                pairing
                    ? .wrongCode : .failed("The Vision Pro refused this Mac's key. Unpair, then pair again.")
            case .unsupportedVersion(let version):
                .versionMismatch(
                    "The Vision Pro runs another version of Drawing Room (link version \(version)). Install the same "
                        + "build on both.")
            case .pairingNotOffered: .pairingNotOffered
            case .noHeadset: .noHeadset
            case .canceled: .canceled
            default: .failed(endWords(error))
            }
        }

        /// Why the link ended, in words.
        static func endWords(_ error: LinkError) -> String {
            switch error {
            case .closed, .closedMidMessage: "The Vision Pro closed the session."
            case .closedBeforeAnswer:
                "The Vision Pro closed the session without answering. If its Drawing Room is older than this Mac's, it "
                    + "cannot read this room: install the newer build on the Vision Pro."
            case .refused(let words): words
            case .timedOut: "The Vision Pro did not answer in time."
            case .canceled: "The send was canceled."
            case .transport(let words): "The network failed: \(words)"
            case .handshakeFailed: "The Vision Pro refused this Mac's key."
            case .noHeadset: "No Vision Pro running Drawing Room was found."
            case .pairingNotOffered: "The Vision Pro is not offering pairing."
            case .unsupportedVersion(let version): "The Vision Pro runs link version \(version)."
            case .modelDigestMismatch: "A model arrived damaged."
            case .badMagic, .tooLarge, .malformed: "The Vision Pro sent something this Mac cannot read."
            case .listenerUnavailable(let trouble): "The network failed: \(trouble.words)"
            }
        }
    }
#endif
