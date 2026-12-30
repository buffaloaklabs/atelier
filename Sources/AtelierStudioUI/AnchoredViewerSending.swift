#if os(macOS)
    import AtelierCore
    import Foundation

    /// What an anchored send carries (decision 526): the room, the layout, its name in words, what makes it invalid,
    /// the model of each piece the layout names, by piece ID, and what the headset paints (decision 846): the files of
    /// the layout's proposed wall images and rug pieces' images, by file name, and the rug pieces' images, by piece ID.
    public struct AnchoredPayload: Sendable, Equatable {
        /// What tells a file from the one it replaced under the same name, as `ModelDigests` does.
        struct FileVersion: Sendable, Equatable {
            var byteCount: Int?
            var modified: Date?

            init(of file: URL) {
                let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
                byteCount = (attributes?[.size] as? NSNumber)?.intValue
                modified = attributes?[.modificationDate] as? Date
            }
        }

        public var room: Room
        public var layout: Layout
        public var name: String
        public var invalidSummary: String?
        public let pieceModels: [String: URL]
        /// Each model file's version when the payload was made: a piece's model keeps its name when it is replaced, so
        /// only this tells (decision 1986). An image's name is its digest.
        let modelVersions: [String: FileVersion]
        public var imageFiles: [String: URL]
        public var pieceImages: [String: SurfaceImage]
        /// The items whose piece is a change asked for in the headset and not kept (decision 2107).
        public var proposed: [String]
        /// Whether this Mac takes such changes.
        public var takesChanges: Bool

        public init(
            room: Room, layout: Layout, name: String, invalidSummary: String?, pieceModels: [String: URL],
            imageFiles: [String: URL] = [:], pieceImages: [String: SurfaceImage] = [:],
            proposed: [String] = [], takesChanges: Bool = false
        ) {
            self.room = room
            self.layout = layout
            self.name = name
            self.invalidSummary = invalidSummary
            self.pieceModels = pieceModels
            modelVersions = pieceModels.mapValues(FileVersion.init(of:))
            self.imageFiles = imageFiles
            self.pieceImages = pieceImages
            self.proposed = proposed
            self.takesChanges = takesChanges
        }
    }

    /// The headset's answer to a send (decision 846): whether its Drawing Room draws finishes, an older one does not;
    /// and what the send left out, an image too large to send say, in words (decision 843, as amended).
    public struct AnchoredShown: Sendable, Equatable {
        public var drawsFinishes: Bool
        public var notes: [String]

        public init(drawsFinishes: Bool, notes: [String] = []) {
            self.drawsFinishes = drawsFinishes
            self.notes = notes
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
        /// Sends the payload and returns once the headset shows it, with whether it draws finishes.
        func send(_ payload: AnchoredPayload) async throws(AnchoredViewerError) -> AnchoredShown
        /// Ends the session; the headset keeps the scene.
        func stop() async
        /// Forgets the paired Vision Pro.
        func unpair() throws
        var isConnected: Bool { get }
        /// Says where a change asked for in the headset stands (decision 2107); nothing with no session.
        func say(_ change: MacChange) async
        /// Called with what the headset says of changes, in order.
        var heard: (@MainActor (HeadsetChange) -> Void)? { get set }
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

        /// What the made-up headset does; tests alone change it, as a headset turned on would.
        var mode: Mode
        private(set) var pairedName: String?
        private(set) var isConnected = false
        /// Every payload sent, in order.
        private(set) var sent: [AnchoredPayload] = []
        /// What was said of changes, in order.
        private(set) var said: [MacChange] = []
        var heard: (@MainActor (HeadsetChange) -> Void)?
        /// How many times `pair` was called.
        private(set) var pairAttempts = 0
        /// How many sessions were stopped.
        private(set) var stops = 0
        var sessionEnded: (@MainActor (String?) -> Void)?
        /// Whether the made-up headset draws finishes; tests alone set it false, for an older headset (decision 846).
        var drawsFinishes = true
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

        func send(_ payload: AnchoredPayload) async throws(AnchoredViewerError) -> AnchoredShown {
            guard isConnected else { throw .failed("No session is open.") }
            sent.append(payload)
            if holdsSends, await withCheckedContinuation({ heldSends.append($0) }) {
                throw .failed(StandInAnchoredViewer.lateFailureWords)
            }
            return AnchoredShown(drawsFinishes: drawsFinishes)
        }

        func say(_ change: MacChange) async {
            if isConnected { said.append(change) }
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
