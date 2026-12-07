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
    }

    /// The seam between the window and `SpatialPreview` (decision 393), so tests and screenshots never reach a device.
    @MainActor protocol SpatialPreviewSending: AnyObject {
        /// Sends the room to `picked` when given, remembering it once it connects; else to the Vision Pro last
        /// remembered, then to one on Mac Virtual Display. Closes the last session first, so one session is open at a
        /// time.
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
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(SpatialPreviewEndpoint.self, from: data)
        }

        /// Saves `endpoint` in place of the last.
        func remember(_ endpoint: SpatialPreviewEndpoint) throws {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(endpoint).write(to: url, options: [.atomic])
        }
    }

    /// `SpatialPreview` for real: the remembered Vision Pro, then `ConnectedSpatialEndpointObserver`, or the one the
    /// owner picks; one `USDVisionPreview` at a time. Made on the first send, so no observer exists in a launch that
    /// never sends (decision 393).
    @MainActor
    final class LiveSpatialPreview: SpatialPreviewSending {
        /// The device's words: an endpoint's own description is an opaque identifier ("SpatialPreviewEndpoint(id:
        /// 91f393)" in the device spike), so the sheet names the headset plainly.
        static let deviceWords = "your Vision Pro"

        private let remembered: RememberedVisionPro
        private let observer = ConnectedSpatialEndpointObserver()
        private var preview: USDVisionPreview?
        private static let log = Logger(subsystem: "com.buffaloak.Atelier", category: "vision")

        init(remembered: RememberedVisionPro = RememberedVisionPro(url: RememberedVisionPro.standardURL())) {
            self.remembered = remembered
        }

        var hasSession: Bool { preview != nil }
        var usesSystemPicker: Bool { true }

        func send(_ payload: SendPayload, to picked: PickedDevice?) async throws(SendError) -> SendResult {
            await closeSession()
            if let endpoint = picked?.endpoint {
                let route = try await start(payload, at: endpoint)
                do {
                    try remembered.remember(endpoint)
                } catch {
                    LiveSpatialPreview.log.error(
                        "The Vision Pro could not be remembered: \(String(describing: error), privacy: .public)")
                }
                return SendResult(route: route, device: LiveSpatialPreview.deviceWords)
            }
            var failure: SendError?
            if let endpoint = remembered.endpoint() {
                do throws(SendError) {
                    return SendResult(
                        route: try await start(payload, at: endpoint, timeout: USDVisionPreview.rememberedTimeout),
                        device: LiveSpatialPreview.deviceWords)
                } catch {
                    failure = error
                }
            }
            if let endpoint = await mirroredEndpoint() {
                return SendResult(route: try await start(payload, at: endpoint), device: LiveSpatialPreview.deviceWords)
            }
            throw failure ?? .noHeadset
        }

        func closeSession() async {
            guard let preview else { return }
            self.preview = nil
            await preview.close()
        }

        /// The headset on Mac Virtual Display, if one is there. A new observer learns the display's state from
        /// `spatialpreviewd` shortly after it is made, so it is given a second to say.
        private func mirroredEndpoint() async -> SpatialPreviewEndpoint? {
            for _ in 0..<10 where !observer.isEndpointAvailable {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard observer.isEndpointAvailable else { return nil }
            return try? await observer.endpoint
        }

        /// Starts a preview at `endpoint`, each route bounded at `timeout` (decision 396).
        private func start(
            _ payload: SendPayload, at endpoint: SpatialPreviewEndpoint,
            timeout: Duration = USDVisionPreview.connectionTimeout
        ) async throws(SendError) -> USDVisionPreviewRoute {
            let preview = USDVisionPreview(
                room: payload.room, layout: payload.layout, options: payload.options, fileAt: payload.file,
                name: payload.name, timeout: timeout)
            do {
                let route = try await preview.start(endpoint: endpoint)
                self.preview = preview
                return route
            } catch let error as USDVisionPreviewError {
                throw .failed(error.description)
            } catch is CancellationError {
                throw .failed("The send was stopped.")
            } catch {
                throw .failed(String(describing: error))
            }
        }
    }

    /// A made-up headset for tests and `--spatial-preview` (decision 393): `none` finds no headset but takes a picked
    /// one, `connected` is "Made-up Vision Pro", and `failing` refuses every send.
    @MainActor
    final class StandInSpatialPreview: SpatialPreviewSending {
        enum Mode: String, Sendable, CaseIterable {
            case none
            case connected
            case failing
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
