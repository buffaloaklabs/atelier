#if os(macOS) && canImport(SpatialPreview)
    import AtelierCore
    import Foundation
    import SpatialPreview
    import Synchronization
    import USDKit
    import UniformTypeIdentifiers
    import _SpatialPreview_USDKit
    import os

    /// The two ways a room reaches a Vision Pro (ruling 13, decision 392).
    public enum USDVisionPreviewRoute: String, Sendable, Equatable {
        /// A `USDPreviewSession` over the stage `USDExporter` builds, streamed to the headset.
        case usdStage
        /// A `DocumentPreviewSession` of the exported USDZ file.
        case document
    }

    /// Why a route did not connect.
    public enum USDVisionPreviewError: Error, Sendable, Equatable, CustomStringConvertible {
        /// The room or the layout could not be made into a stage: the reason.
        case notStaged(String)
        /// The session's `start` or `updateContents` threw: the route and the error in `SpatialPreview`'s words.
        case refused(USDVisionPreviewRoute, String)
        /// The session reported an error while connecting: `assetUnshareable` or `readOnlyStage`.
        case sessionError(String)
        /// The session ended before it connected.
        case invalidated(USDVisionPreviewRoute)
        /// The session did not connect within the wait.
        case timedOut(USDVisionPreviewRoute)

        public var description: String {
            switch self {
            case .notStaged(let reason): "The room could not be prepared for the headset: \(reason)"
            case .refused(let route, let reason): "The \(route.words) was refused: \(reason)"
            case .sessionError(let reason): "The headset could not show the room: \(reason)"
            case .invalidated(let route): "The \(route.words) ended before it connected."
            case .timedOut(let route): "The \(route.words) did not connect in time."
            }
        }
    }

    extension USDVisionPreviewRoute {
        /// "live stage", "file": how the sheet names a route.
        public var words: String {
            switch self {
            case .usdStage: "live stage"
            case .document: "file"
            }
        }
    }

    /// A preview of a room and layout on a Vision Pro: a `USDPreviewSession` over the stage `USDExporter.makeStage`
    /// builds, with `viewerOptions: [.annotations]`, else a `DocumentPreviewSession` of the exported file (ruling 13,
    /// decision 392). `.annotations` alone, not `.default`, which adds per-object manipulation and export: a piece moved
    /// in the headset would not come back, and Core would never measure it.
    ///
    /// `start` tries each route in order. A route fails when its session's `start` throws, when it reports an error
    /// event, when it is invalidated before it connects, or when it has not connected within `connectionTimeout`; its
    /// session is closed before the next route. Only one session is held, the one that connected; `close` ends it.
    /// The device spike measured 2.6 to 3.4 s to connect, and a session the process leaves open is ended by
    /// `spatialpreviewd` about 0.2 s after the process exits.
    ///
    /// `Sendable` by a `Mutex` around its session. The `USDStage`, which is not `Sendable`, lives only inside `start`
    /// and the session that holds it. USDKit stays inside `AtelierUSD`: callers pass a room, a layout, the file and an
    /// endpoint.
    public final class USDVisionPreview: Sendable {
        /// How long a route waits for its session to connect after `start` returns.
        public static let connectionTimeout: Duration = .seconds(20)

        private let room: Room
        private let layout: Layout
        private let options: USDExportOptions
        private let file: URL
        private let name: String
        private let timeout: Duration
        private let session = Mutex<Session?>(nil)

        private static let log = Logger(subsystem: "com.buffaloak.Atelier", category: "vision")

        /// A session of either route; both are `Sendable`.
        enum Session: Sendable {
            case stage(USDPreviewSession)
            case document(DocumentPreviewSession)

            var state: SpatialPreviewSessionState {
                switch self {
                case .stage(let session): session.state
                case .document(let session): session.state
                }
            }

            func close() async throws {
                switch self {
                case .stage(let session): try await session.close()
                case .document(let session): try await session.close()
                }
            }
        }

        /// A preview of `room` and `layout` drawn with `options`, the stage route, whose exported file is at `url` for
        /// the document route, shown in the headset under `name`.
        public init(
            room: Room, layout: Layout, options: USDExportOptions, fileAt url: URL, name: String,
            timeout: Duration = USDVisionPreview.connectionTimeout
        ) {
            self.room = room
            self.layout = layout
            self.options = options
            self.file = url
            self.name = name
            self.timeout = timeout
        }

        /// Tries each route in `routes` order against `endpoint`; returns the one that connected, or throws the last
        /// route's error. A session already held is closed first.
        public func start(
            endpoint: SpatialPreviewEndpoint, routes: [USDVisionPreviewRoute] = [.usdStage, .document]
        ) async throws -> USDVisionPreviewRoute {
            await close()
            var lastError: any Error = USDVisionPreviewError.notStaged("no route was tried")
            for route in routes {
                try Task.checkCancellation()
                do {
                    let opened = try makeSession(route)
                    do {
                        try await connect(opened, route: route, endpoint: endpoint)
                    } catch {
                        await USDVisionPreview.close(opened)
                        throw error
                    }
                    session.withLock { $0 = opened }
                    return route
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    USDVisionPreview.log.error(
                        "The \(route.rawValue, privacy: .public) route failed: \(String(describing: error), privacy: .public)"
                    )
                    lastError = error
                }
            }
            throw lastError
        }

        /// The connected session's state; `nil` when none is held.
        public var state: SpatialPreviewSessionState? {
            session.withLock { $0?.state }
        }

        /// Closes the session held, if any. Both sessions' `close()` throw; the error is logged, not thrown.
        public func close() async {
            guard
                let held = session.withLock({ current -> Session? in
                    defer { current = nil }
                    return current
                })
            else { return }
            await USDVisionPreview.close(held)
        }

        private static func close(_ held: Session) async {
            do {
                try await held.close()
            } catch {
                log.error("Closing the preview session failed: \(String(describing: error), privacy: .public)")
            }
        }

        /// A new session of `route`, before any connection: the stage route builds the stage first, so a room or
        /// layout that cannot be staged fails before anything reaches the network.
        private func makeSession(_ route: USDVisionPreviewRoute) throws -> Session {
            switch route {
            case .usdStage: .stage(USDPreviewSession(stage: try makeStage()))
            case .document: .document(DocumentPreviewSession(name: name, contentType: .usdz))
            }
        }

        /// The stage the stage route streams: the one the exported file is written from, built in memory.
        func makeStage() throws -> USDStage {
            do {
                let room = try room.validated()
                return try USDExporter.makeStage(room: room, layout: try layout.validated(in: room), options: options)
            } catch let error as ValidationError {
                throw USDVisionPreviewError.notStaged(error.description)
            } catch {
                throw USDVisionPreviewError.notStaged(String(describing: error))
            }
        }

        private func connect(_ opened: Session, route: USDVisionPreviewRoute, endpoint: SpatialPreviewEndpoint)
            async throws
        {
            let reported = Mutex<String?>(nil)
            var reader: Task<Void, Never>?
            defer { reader?.cancel() }
            do {
                switch opened {
                case .stage(let session):
                    // A static room sends no events; an error is the only one this route reads.
                    reader = Task {
                        for await event in session.events {
                            if case .error(let error) = event {
                                reported.withLock { $0 = String(describing: error) }
                            }
                        }
                    }
                    try await session.start(
                        endpoint: endpoint, parameters: .processed([.optimized, .compressed]),
                        viewerOptions: [.annotations])
                case .document(let session):
                    try await session.start(endpoint: endpoint)
                    try await session.updateContents(url: file)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as USDVisionPreviewError {
                throw error
            } catch {
                throw USDVisionPreviewError.refused(route, String(describing: error))
            }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: timeout)
            while true {
                if let words = reported.withLock({ $0 }) { throw USDVisionPreviewError.sessionError(words) }
                switch opened.state {
                case .connected: return
                case .invalidated: throw USDVisionPreviewError.invalidated(route)
                default: break
                }
                guard clock.now < deadline else { throw USDVisionPreviewError.timedOut(route) }
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }
#endif
