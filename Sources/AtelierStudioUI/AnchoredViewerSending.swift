#if os(macOS)
    import AtelierCore
    import Foundation

    /// What an anchored send carries (decision 526): the room, the layout, its name in words, what makes it invalid, and
    /// the model of each piece the layout names, by piece ID.
    public struct AnchoredPayload: Sendable, Equatable {
        public var room: Room
        public var layout: Layout
        public var name: String
        public var invalidSummary: String?
        public var pieceModels: [String: URL]

        public init(room: Room, layout: Layout, name: String, invalidSummary: String?, pieceModels: [String: URL]) {
            self.room = room
            self.layout = layout
            self.name = name
            self.invalidSummary = invalidSummary
            self.pieceModels = pieceModels
        }
    }

    /// Why an anchored send or pairing did not go through.
    public enum AnchoredViewerError: Error, Equatable, Sendable {
        /// No Vision Pro running Drawing Room was found on the network.
        case noHeadset
        /// No Vision Pro is paired with this Mac.
        case notPaired
        /// The code did not match.
        case wrongCode
        /// The Vision Pro is not offering pairing.
        case pairingNotOffered
        /// The Vision Pro runs another link version: why, in words.
        case versionMismatch(String)
        /// Anything else, in words.
        case failed(String)
        case canceled
    }

    /// The seam between the window and the anchored viewer's link (decision 526), so tests and screenshots never reach
    /// a headset: `AtelierStudioModels` fills it with the live link, the app sets it, and every other `StudioModel` has
    /// a stand-in that refuses.
    @MainActor
    public protocol AnchoredViewerSending: AnyObject {
        /// The paired Vision Pro's name; nil when none is paired.
        var pairedName: String? { get }
        /// Pairs with the Vision Pro showing `code`, and returns its name.
        func pair(code: String) async throws(AnchoredViewerError) -> String
        /// Connects to the paired Vision Pro, and returns its name.
        func start() async throws(AnchoredViewerError) -> String
        /// Sends the payload and returns once the headset shows it.
        func send(_ payload: AnchoredPayload) async throws(AnchoredViewerError)
        /// Ends the session; the headset keeps the scene.
        func stop() async
        /// Forgets the paired Vision Pro.
        func unpair() throws
        var isConnected: Bool { get }
        /// Called when the session ends: why, in words, or nil after `stop()`.
        var sessionEnded: (@MainActor (String?) -> Void)? { get set }
    }

    /// A made-up headset for tests and `--anchored-viewer` (decision 526): `none` is paired but never found,
    /// `unpaired` pairs under `code`, `paired` is "Made-up Vision Pro", `failing` refuses every start, and `hanging`
    /// never answers until canceled.
    @MainActor
    final class StandInAnchoredViewer: AnchoredViewerSending {
        enum Mode: String, Sendable, CaseIterable {
            case none
            case unpaired
            case paired
            case failing
            case hanging
        }

        static let deviceWords = "Made-up Vision Pro"
        static let code = "123456"
        static let failureWords = "The made-up headset refused the session."
        static let endedWords = "The Vision Pro ended the session."

        let mode: Mode
        private(set) var pairedName: String?
        private(set) var isConnected = false
        /// Every payload sent, in order.
        private(set) var sent: [AnchoredPayload] = []
        /// How many times `pair` was called.
        private(set) var pairAttempts = 0
        /// How many sessions were stopped.
        private(set) var stops = 0
        var sessionEnded: (@MainActor (String?) -> Void)?
        /// When true, each send waits until `releaseSends()`.
        var holdsSends = false
        private var heldSends: [CheckedContinuation<Bool, Never>] = []

        init(_ mode: Mode) {
            self.mode = mode
            pairedName = mode == .unpaired ? nil : StandInAnchoredViewer.deviceWords
        }

        func pair(code: String) async throws(AnchoredViewerError) -> String {
            pairAttempts += 1
            switch mode {
            case .none: throw .noHeadset
            case .failing: throw .failed(StandInAnchoredViewer.failureWords)
            case .hanging: throw await Self.hang()
            case .unpaired, .paired:
                guard code == StandInAnchoredViewer.code else { throw .wrongCode }
                pairedName = StandInAnchoredViewer.deviceWords
                return StandInAnchoredViewer.deviceWords
            }
        }

        func start() async throws(AnchoredViewerError) -> String {
            switch mode {
            case .none: throw .noHeadset
            case .failing: throw .failed(StandInAnchoredViewer.failureWords)
            case .hanging: throw await Self.hang()
            case .unpaired, .paired:
                guard let pairedName else { throw .notPaired }
                isConnected = true
                return pairedName
            }
        }

        func send(_ payload: AnchoredPayload) async throws(AnchoredViewerError) {
            guard isConnected else { throw .failed("No session is open.") }
            sent.append(payload)
            if holdsSends, await withCheckedContinuation({ heldSends.append($0) }) {
                throw .failed(StandInAnchoredViewer.lateFailureWords)
            }
        }

        static let lateFailureWords = "The made-up headset dropped a send."

        /// Lets every held send finish, the first `failing` of them with `lateFailureWords`, and holds no more.
        func releaseSends(failing: Int = 0) {
            holdsSends = false
            let held = heldSends
            heldSends = []
            for (index, send) in held.enumerated() { send.resume(returning: index < failing) }
        }

        func stop() async {
            guard isConnected else { return }
            isConnected = false
            stops += 1
            sessionEnded?(nil)
        }

        func unpair() throws {
            pairedName = nil
            isConnected = false
        }

        /// The headset leaves, as when its app closes: the session ends with words.
        func endFromHeadset() {
            guard isConnected else { return }
            isConnected = false
            sessionEnded?(StandInAnchoredViewer.endedWords)
        }

        private static func hang() async -> AnchoredViewerError {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            return .canceled
        }
    }
#endif
