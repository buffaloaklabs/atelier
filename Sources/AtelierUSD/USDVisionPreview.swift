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

    /// One session of a route, as `USDVisionPreview` drives it: the live `USDPreviewSession` and
    /// `DocumentPreviewSession`, or a scripted one in tests, so the waiting, the time bound and the closing are tested
    /// without a device (decision 396).
    protocol PreviewSessionDriving: AnyObject, Sendable {
        /// The session's state, which `start` waits on.
        var state: SpatialPreviewSessionState { get }
        /// The first error the session reported, in words; `nil` while it has reported none.
        var reportedError: String? { get }
        /// Starts the session; the document route sends the file once it starts.
        func start() async throws
        /// Ends the session.
        func close() async throws
    }

    /// A `USDPreviewSession` over a stage, bound to its endpoint. Its `events` are read for `.error`, the only event a
    /// static room sends; the reader stops at the first element after `close`, or when the sequence ends, which the
    /// session's invalidation should bring about (the device check notes whether it does).
    final class LiveStageSession: PreviewSessionDriving {
        private let session: USDPreviewSession
        private let endpoint: SpatialPreviewEndpoint
        private let reported = Mutex<String?>(nil)
        private let reader = Mutex<Task<Void, Never>?>(nil)

        init(stage: USDStage, endpoint: SpatialPreviewEndpoint) {
            session = USDPreviewSession(stage: stage)
            self.endpoint = endpoint
        }

        var state: SpatialPreviewSessionState { session.state }
        var reportedError: String? { reported.withLock { $0 } }

        func start() async throws {
            let events = Task { [weak self, session] in
                for await event in session.events {
                    guard !Task.isCancelled, let self else { break }
                    if case .error(let error) = event {
                        self.reported.withLock { $0 = $0 ?? String(describing: error) }
                    }
                }
            }
            reader.withLock { $0 = events }
            try await session.start(
                endpoint: endpoint, parameters: .processed([.optimized, .compressed]), viewerOptions: [.annotations])
        }

        func close() async throws {
            reader.withLock {
                $0?.cancel()
                $0 = nil
            }
            try await session.close()
        }
    }

    /// A `DocumentPreviewSession` of the exported file, bound to its endpoint.
    final class LiveDocumentSession: PreviewSessionDriving {
        private let session: DocumentPreviewSession
        private let endpoint: SpatialPreviewEndpoint
        private let file: URL

        init(name: String, file: URL, endpoint: SpatialPreviewEndpoint) {
            session = DocumentPreviewSession(name: name, contentType: .usdz)
            self.endpoint = endpoint
            self.file = file
        }

        var state: SpatialPreviewSessionState { session.state }
        var reportedError: String? { nil }

        func start() async throws {
            try await session.start(endpoint: endpoint)
            try await session.updateContents(url: file)
        }

        func close() async throws {
            try await session.close()
        }
    }

    /// A preview of a room and layout on a Vision Pro: a `USDPreviewSession` over the stage `USDExporter.makeStage`
    /// builds, with `viewerOptions: [.annotations]`, else a `DocumentPreviewSession` of the exported file (ruling 13,
    /// decision 392). `.annotations` alone, not `.default`, which adds per-object manipulation and export: a piece moved
    /// in the headset would not come back, and Core would never measure it.
    ///
    /// `start` tries each route in order. A route fails when its session's `start` throws, when it reports an error,
    /// when it is invalidated before it connects, or when it has not connected within the preview's `timeout`, counted
    /// from before `start`, the call that waits for the headset; its session is closed before the next route, each close
    /// bounded at `closeBound` (decision 396). A cancellation closes the route's session and ends the routes. Only one
    /// session is held, the one that connected; `close` ends it, and ends a route still connecting, so a session that
    /// connects after `close` is closed rather than held. The device spike measured 2.6 to 3.4 s to connect, and a
    /// session the process leaves open is ended by `spatialpreviewd` about 0.2 s after the process exits.
    ///
    /// `Sendable` by a `Mutex` around its sessions. The `USDStage`, which is not `Sendable`, lives only inside `start`
    /// and the session that holds it. USDKit stays inside `AtelierUSD`: callers pass a room, a layout, the file and an
    /// endpoint.
    public final class USDVisionPreview: Sendable {
        /// How long each route of a send to a picked or mirrored Vision Pro may take to connect, `start` included.
        public static let connectionTimeout: Duration = .seconds(20)
        /// How long each route may take for a remembered Vision Pro, which has connected before: a stale one costs
        /// little before the window offers Mac Virtual Display's or the picker (decision 396).
        public static let rememberedTimeout: Duration = .seconds(6)
        /// How long a session's `close` is waited for.
        static let closeBound: Duration = .seconds(2)

        private let room: Room
        private let layout: Layout
        private let options: USDExportOptions
        private let file: URL
        private let name: String
        private let timeout: Duration
        /// A bound for a route in place of `timeout`; tests give a failing route a short one and the rest a long one.
        private let routeTimeouts: [USDVisionPreviewRoute: Duration]
        private let sessions = Mutex(Sessions())

        private static let log = Logger(subsystem: "com.buffaloak.Atelier", category: "vision")

        /// The session held, the one a route is connecting, and whether `close` has ended the preview.
        struct Sessions: Sendable {
            var held: (any PreviewSessionDriving)?
            var opening: (any PreviewSessionDriving)?
            var ended = false
        }

        /// A preview of `room` and `layout` drawn with `options`, the stage route, whose exported file is at `url` for
        /// the document route, shown in the headset under `name`; each route may take `timeout` to connect.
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
            self.routeTimeouts = [:]
        }

        /// As the public initializer, with `routeTimeouts` in place of `timeout` for the routes it names.
        init(
            room: Room, layout: Layout, options: USDExportOptions, fileAt url: URL, name: String, timeout: Duration,
            routeTimeouts: [USDVisionPreviewRoute: Duration]
        ) {
            self.room = room
            self.layout = layout
            self.options = options
            self.file = url
            self.name = name
            self.timeout = timeout
            self.routeTimeouts = routeTimeouts
        }

        /// Tries each route in `routes` order against `endpoint`; returns the one that connected, or throws the last
        /// route's error, or `CancellationError` when the task is canceled or the preview closed. A session already
        /// held is closed first.
        public func start(
            endpoint: SpatialPreviewEndpoint, routes: [USDVisionPreviewRoute] = [.usdStage, .document]
        ) async throws -> USDVisionPreviewRoute {
            try await start(routes: routes) { route in
                switch route {
                case .usdStage: try await self.stageSession(endpoint: endpoint)
                case .document: LiveDocumentSession(name: self.name, file: self.file, endpoint: endpoint)
                }
            }
        }

        /// The stage route's session, its stage built in a turn of `USDWork` off the concurrency pool (decision 1721). The
        /// session then holds the stage and closes it in its own time, outside any turn.
        private func stageSession(endpoint: SpatialPreviewEndpoint) async throws -> any PreviewSessionDriving {
            try await withTaskExecutorPreference(USDWork.executor) { () async throws -> any PreviewSessionDriving in
                try USDWork.exclusively { () throws -> any PreviewSessionDriving in
                    LiveStageSession(stage: try self.makeStage(), endpoint: endpoint)
                }
            }
        }

        /// `start(endpoint:routes:)` over the sessions `open` makes, one per route; tests pass scripted ones, and a slow
        /// `open` in place of a stage that takes long to build.
        func start(
            routes: [USDVisionPreviewRoute], open: (USDVisionPreviewRoute) async throws -> any PreviewSessionDriving
        ) async throws -> USDVisionPreviewRoute {
            if let held = sessions.withLock({ current -> (any PreviewSessionDriving)? in
                defer { current.held = nil }
                return current.held
            }) {
                await USDVisionPreview.close(held)
            }
            var lastError: any Error = USDVisionPreviewError.notStaged("no route was tried")
            for route in routes {
                try checkGoing()
                do {
                    let opened = try await open(route)
                    // Registered under the lock that `close` takes, so a close while the session was being made,
                    // during a stage's build, ends it here rather than after it has connected (the fixes review's N2).
                    let registered = sessions.withLock { current -> Bool in
                        guard !current.ended else { return false }
                        current.opening = opened
                        return true
                    }
                    guard registered else {
                        await USDVisionPreview.close(opened)
                        throw CancellationError()
                    }
                    do {
                        let limit = routeTimeouts[route] ?? timeout
                        try await USDVisionPreview.bounded(limit, onTimeout: USDVisionPreviewError.timedOut(route)) {
                            try await USDVisionPreview.connect(opened, route: route)
                        }
                        // A close or a cancel while it connected ended the send: the session is closed, not held.
                        let canceled = Task.isCancelled
                        let kept = sessions.withLock { current -> Bool in
                            current.opening = nil
                            guard !current.ended, !canceled else { return false }
                            current.held = opened
                            return true
                        }
                        guard kept else { throw CancellationError() }
                        return route
                    } catch {
                        sessions.withLock { if $0.opening === opened { $0.opening = nil } }
                        await USDVisionPreview.close(opened)
                        throw error
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if Task.isCancelled || sessions.withLock({ $0.ended }) { throw CancellationError() }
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
            sessions.withLock { $0.held?.state }
        }

        /// Ends the preview: closes the session held, and the one a route is connecting, whose `start` then fails.
        /// Both sessions' `close()` throw; the error is logged, not thrown.
        public func close() async {
            let (held, opening) = sessions.withLock { current in
                defer {
                    current.held = nil
                    current.opening = nil
                    current.ended = true
                }
                return (current.held, current.opening)
            }
            if let opening { await USDVisionPreview.close(opening) }
            if let held { await USDVisionPreview.close(held) }
        }

        private func checkGoing() throws {
            try Task.checkCancellation()
            if sessions.withLock({ $0.ended }) { throw CancellationError() }
        }

        /// Closes `session`, waiting at most `closeBound`.
        private static func close(_ session: any PreviewSessionDriving) async {
            do {
                try await bounded(closeBound, onTimeout: CloseTimedOut()) { try await session.close() }
            } catch {
                log.error("Closing the preview session failed: \(String(describing: error), privacy: .public)")
            }
        }

        private struct CloseTimedOut: Error, CustomStringConvertible {
            var description: String { "it did not close within \(USDVisionPreview.closeBound)" }
        }

        /// Runs `work` and returns its result, throwing `onTimeout` when it has not finished within `limit` and
        /// `CancellationError` when the task is canceled first. `work` is canceled either way but not waited for: a call
        /// that ignores cancellation cannot hold the caller, which closes the session to end it. The studio bounds its
        /// wait for Mac Virtual Display's endpoint with it too.
        public static func bounded<Value: Sendable>(
            _ limit: Duration, onTimeout: any Error, _ work: @escaping @Sendable () async throws -> Value
        ) async throws -> Value {
            let (outcome, finish) = AsyncThrowingStream.makeStream(of: Value.self)
            let worker = Task {
                do {
                    finish.yield(try await work())
                    finish.finish()
                } catch {
                    finish.finish(throwing: error)
                }
            }
            let timer = Task {
                try? await Task.sleep(for: limit)
                finish.finish(throwing: onTimeout)
            }
            defer {
                worker.cancel()
                timer.cancel()
            }
            for try await value in outcome { return value }
            throw CancellationError()
        }

        /// A new session's `start`, then its state until it connects; throws when `start` throws, the session reports
        /// an error or it is invalidated first. `bounded` limits the whole.
        private static func connect(_ opened: any PreviewSessionDriving, route: USDVisionPreviewRoute) async throws {
            do {
                try await opened.start()
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as USDVisionPreviewError {
                throw error
            } catch {
                throw USDVisionPreviewError.refused(route, String(describing: error))
            }
            while true {
                if let words = opened.reportedError { throw USDVisionPreviewError.sessionError(words) }
                switch opened.state {
                case .connected: return
                case .invalidated: throw USDVisionPreviewError.invalidated(route)
                default: break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
        }

        /// The stage the stage route streams: the one the exported file is written from, built in memory. A room or
        /// layout that cannot be staged fails before anything reaches the network.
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
    }
#endif
