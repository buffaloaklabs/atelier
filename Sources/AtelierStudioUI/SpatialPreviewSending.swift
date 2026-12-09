#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import SpatialPreview
    import os

    /// The room, the layout, the export's options and the file, for `USDVisionPreview`.
    struct SendPayload: Sendable, Equatable {
        var room: Room
        var layout: Layout
        var options: USDExportOptions
        var file: URL
        /// The name the headset shows: the room's slug and the layout's name.
        var name: String
    }

    /// A device the owner picked: its words, and the endpoint when real (`SpatialPreviewEndpoint` has no public
    /// initializer, so a stand-in passes a made-up device without one).
    struct PickedDevice: Equatable, Sendable {
        var description: String
        var endpoint: SpatialPreviewEndpoint?
    }

    /// Where a send went: the route that connected and the device in words.
    struct SendResult: Equatable, Sendable {
        var route: USDVisionPreviewRoute
        var device: String
    }

    /// Why a send reached no headset.
    enum SendError: Error, Equatable, Sendable {
        /// No Vision Pro was remembered and none runs Mac Virtual Display.
        case noHeadset
        /// A headset was tried and every route failed: why, in words.
        case failed(String)
        /// The person canceled the send, or the window closed under it; no other headset is tried (decision 397).
        case canceled
    }

    /// The seam between the window and `SpatialPreview` (decision 393), so tests and screenshots never reach a device.
    @MainActor protocol SpatialPreviewSending: AnyObject {
        /// Sends the room to `picked` when given, remembering it once it connects; else to the Vision Pro on Mac Virtual
        /// Display, then to the one last remembered (decision 401). Closes the last session first, so one session is
        /// open at a time.
        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult
        /// Whether a session is open.
        var hasSession: Bool { get }
        /// Closes the open session, if any.
        func closeSession() async
        /// Whether Choose Vision Pro… presents the system's device picker; a stand-in picks a made-up device instead.
        var usesSystemPicker: Bool { get }
    }

    /// The Vision Pro the owner last picked, kept as `SpatialPreviewEndpoint`'s own JSON in
    /// `ATELIER_DATA_DIR/vision-pro/endpoint.json`, never in the repo. The device spike found a saved endpoint connects
    /// from a new process, so the picker is needed only once per headset (decision 393).
    struct RememberedVisionPro: Sendable {
        let url: URL

        /// `DataDirectory.url()/vision-pro/endpoint.json`.
        static func standardURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
            DataDirectory.url(environment: environment).appending(path: "vision-pro/endpoint.json")
        }

        /// The endpoint saved, or `nil` when there is none or it cannot be read.
        func endpoint() -> SpatialPreviewEndpoint? {
            endpoint(as: SpatialPreviewEndpoint.self)
        }

        /// The endpoint saved as `type`; tests read a made-up `Codable` in its place, since `SpatialPreviewEndpoint`
        /// has no public initializer.
        func endpoint<Endpoint: Decodable>(as type: Endpoint.Type) -> Endpoint? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(type, from: data)
        }

        /// Whether a Vision Pro is remembered.
        var remembersOne: Bool {
            FileManager.default.fileExists(atPath: url.path)
        }

        /// Forgets the remembered Vision Pro, if any (Layout > Forget Vision Pro, decision 401).
        func forget() throws {
            guard remembersOne else { return }
            try FileManager.default.removeItem(at: url)
        }

        /// Saves `endpoint` in place of the last, its folder made first, through a temporary file renamed into place.
        func remember<Endpoint: Encodable>(_ endpoint: Endpoint) throws {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(endpoint).write(to: url, options: [.atomic])
        }
    }

    /// The order a send tries Vision Pros in, over endpoints of any type, so tests drive it with made-up ones;
    /// `LiveSpatialPreview` fills it with `SpatialPreviewEndpoint`s (decisions 393, 396 and 401). A picked Vision Pro is
    /// tried alone, at `USDVisionPreview.connectionTimeout`, and remembered once it connects; a failure to remember it is
    /// logged and the send still succeeds. Otherwise the one Mac Virtual Display reports is tried first, at
    /// `connectionTimeout`, since it is known to be there, then the remembered one, at `rememberedTimeout`, unless it is
    /// the same headset; when both fail the first failure is said, and with neither, `noHeadset`.
    @MainActor
    struct SendRouting<Endpoint: Sendable & Equatable> {
        /// The Vision Pro remembered, if any.
        var remembered: @MainActor () -> Endpoint?
        /// Remembers a picked Vision Pro once it connected.
        var remember: @MainActor (Endpoint) throws -> Void
        /// The Vision Pro Mac Virtual Display reports, if one does within a second.
        var mirrored: @MainActor () async -> Endpoint?
        /// Starts a preview of the payload at the endpoint, each route bounded at the duration.
        var start: @MainActor (SendPayload, Endpoint, Duration) async throws(SendError) -> USDVisionPreviewRoute

        private static var log: Logger { Logger(subsystem: "com.buffaloak.Atelier", category: "vision") }

        func send(_ payload: SendPayload, picked: Endpoint?) async throws(SendError) -> USDVisionPreviewRoute {
            if let picked {
                let route = try await start(payload, picked, USDVisionPreview.connectionTimeout)
                // A connection that lands after a cancel is not the owner's choice.
                if Task.isCancelled { throw .canceled }
                do {
                    try remember(picked)
                } catch {
                    SendRouting.log.error(
                        "The Vision Pro could not be remembered: \(String(describing: error), privacy: .public)")
                }
                return route
            }
            // Mac Virtual Display's headset is known to be there, so it goes first and its failure is the one said.
            var failure: SendError?
            let mirroredEndpoint = await mirrored()
            if let endpoint = mirroredEndpoint {
                if Task.isCancelled { throw .canceled }
                do throws(SendError) {
                    return try await start(payload, endpoint, USDVisionPreview.connectionTimeout)
                } catch {
                    if error == .canceled { throw .canceled }
                    failure = error
                }
            }
            if Task.isCancelled { throw .canceled }
            // The remembered headset is skipped when it is the one just tried, the usual case for a single headset.
            if let endpoint = remembered(), endpoint != mirroredEndpoint {
                do throws(SendError) {
                    return try await start(payload, endpoint, USDVisionPreview.rememberedTimeout)
                } catch {
                    if error == .canceled { throw .canceled }
                    failure = failure ?? error
                }
            }
            throw failure ?? .noHeadset
        }
    }

    /// The preview a send is connecting and the one it connected, so a close, or a cancel that lands as a route
    /// connects, ends whichever is open; generic so tests hold made-up previews (decision 397 and the fixes review's
    /// N1).
    @MainActor
    final class PreviewHolder<Preview: AnyObject & Sendable> {
        private let closing: @MainActor (Preview) async -> Void
        private var held: Preview?
        private var pending: Preview?

        /// Holds previews that `closing` ends.
        init(closing: @escaping @MainActor (Preview) async -> Void) {
            self.closing = closing
        }

        /// Whether a preview is connecting or connected.
        var hasSession: Bool { held != nil || pending != nil }

        /// Connects `preview` by `connect`, holding it from the start so `closeAll` reaches it. Once it has connected
        /// it is held, unless `closeAll` or a cancel came first: then it is closed and `SendError.canceled` thrown.
        /// `connect`'s own errors pass through.
        func connect<Route>(_ preview: Preview, by connect: @MainActor () async throws -> Route) async throws -> Route {
            pending = preview
            defer { if pending === preview { pending = nil } }
            let route = try await connect()
            guard pending === preview, !Task.isCancelled else {
                await closing(preview)
                throw SendError.canceled
            }
            held = preview
            return route
        }

        /// Closes the preview held and the one connecting.
        func closeAll() async {
            let open = [pending, held].compactMap { $0 }
            pending = nil
            held = nil
            for preview in open { await closing(preview) }
        }
    }

    /// `SpatialPreview` for real: the Vision Pro `ConnectedSpatialEndpointObserver` reports, then the remembered one
    /// (decision 401), or the one the owner picks; one `USDVisionPreview` at a time. Made on the first send, so no observer exists in a launch that
    /// never sends (decision 393).
    @MainActor
    final class LiveSpatialPreview: SpatialPreviewSending {
        /// The device's words: an endpoint's own description is an opaque identifier ("SpatialPreviewEndpoint(id:
        /// 91f393)" in the device spike), so the sheet names the headset plainly.
        static let deviceWords = "your Vision Pro"

        private let remembered: RememberedVisionPro
        private let observer = ConnectedSpatialEndpointObserver()
        private let previews: PreviewHolder<USDVisionPreview>

        init(remembered: RememberedVisionPro = RememberedVisionPro(url: RememberedVisionPro.standardURL())) {
            self.remembered = remembered
            previews = PreviewHolder { @MainActor (preview: USDVisionPreview) async in await preview.close() }
        }

        var hasSession: Bool { previews.hasSession }
        var usesSystemPicker: Bool { true }

        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult {
            await closeSession()
            let route = try await routing.send(payload, picked: picked?.endpoint)
            return SendResult(route: route, device: LiveSpatialPreview.deviceWords)
        }

        /// The send's order over the remembered Vision Pro's file, the observer and `USDVisionPreview`.
        private var routing: SendRouting<SpatialPreviewEndpoint> {
            SendRouting(
                remembered: { [remembered] in remembered.endpoint() },
                remember: { [remembered] endpoint in try remembered.remember(endpoint) },
                mirrored: { await self.mirroredEndpoint() },
                start: { (payload, endpoint, timeout) async throws(SendError) -> USDVisionPreviewRoute in
                    try await self.start(payload, at: endpoint, timeout: timeout)
                })
        }

        /// Closes the session held and ends the one a send is connecting, whose send then reports `canceled`.
        func closeSession() async {
            await previews.closeAll()
        }

        /// The headset on Mac Virtual Display, if one is there. A new observer learns the display's state from
        /// `spatialpreviewd` shortly after it is made, so it is given a second to say; then the endpoint itself is
        /// waited for at most the mirrored route's bound, `USDVisionPreview.connectionTimeout`, since nothing says
        /// the observer cannot wait (decision 401).
        private func mirroredEndpoint() async -> SpatialPreviewEndpoint? {
            for _ in 0..<10 where !observer.isEndpointAvailable {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard observer.isEndpointAvailable else { return nil }
            // The getter checks that it runs on the main actor. Handing `bounded` a `{ @MainActor in … }` closure, and
            // then a call to a main-actor static function, both ran it on the cooperative pool in the release build and
            // stopped the app (the second only after optimization, so the debug tests passed). A task made from a
            // main-actor closure starts on the main actor whatever the optimizer does, and `bounded` only waits for it.
            let observer = self.observer
            let reading = Task { @MainActor in try await observer.endpoint }
            defer { reading.cancel() }
            return try? await USDVisionPreview.bounded(
                USDVisionPreview.connectionTimeout, onTimeout: CancellationError()
            ) { try await reading.value }
        }

        /// Starts a preview at `endpoint`, each route bounded at `timeout` (decision 396).
        private func start(_ payload: SendPayload, at endpoint: SpatialPreviewEndpoint, timeout: Duration)
            async throws(SendError) -> USDVisionPreviewRoute
        {
            let preview = USDVisionPreview(
                room: payload.room, layout: payload.layout, options: payload.options, fileAt: payload.file,
                name: payload.name, timeout: timeout)
            do {
                return try await previews.connect(preview) { try await preview.start(endpoint: endpoint) }
            } catch let error as SendError {
                throw error
            } catch let error as USDVisionPreviewError {
                throw .failed(error.description)
            } catch is CancellationError {
                throw .canceled
            } catch {
                throw .failed(String(describing: error))
            }
        }
    }

    /// A made-up headset for tests and `--spatial-preview` (decision 393): `none` finds no headset but takes a picked
    /// one, `connected` is "Made-up Vision Pro", `failing` refuses every send, and `hanging` never answers until the
    /// send is canceled (decision 397).
    @MainActor
    final class StandInSpatialPreview: SpatialPreviewSending {
        enum Mode: String, Sendable, CaseIterable {
            case none
            case connected
            case failing
            case hanging
        }

        static let deviceWords = "Made-up Vision Pro"
        static let failureWords = "The made-up headset refused the room."

        let mode: Mode
        /// Every payload sent, in order.
        private(set) var sent: [SendPayload] = []
        /// How many sessions were closed.
        private(set) var closedSessions = 0
        private(set) var hasSession = false
        var usesSystemPicker: Bool { false }

        init(_ mode: Mode) {
            self.mode = mode
        }

        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult {
            await closeSession()
            switch (mode, picked) {
            case (.hanging, _):
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                throw .canceled
            case (.failing, _): throw .failed(StandInSpatialPreview.failureWords)
            case (.none, nil): throw .noHeadset
            case (.none, let picked?):
                sent.append(payload)
                hasSession = true
                return SendResult(route: .usdStage, device: picked.description)
            case (.connected, let picked):
                sent.append(payload)
                hasSession = true
                return SendResult(route: .usdStage, device: picked?.description ?? StandInSpatialPreview.deviceWords)
            }
        }

        func closeSession() async {
            guard hasSession else { return }
            hasSession = false
            closedSessions += 1
        }
    }
#endif
