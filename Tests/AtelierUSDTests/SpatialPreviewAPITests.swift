#if os(macOS) && canImport(SpatialPreview)
    import Foundation
    import SpatialPreview
    import Testing
    import USDKit
    import UniformTypeIdentifiers
    import _SpatialPreview_USDKit

    /// Compile probes for `SpatialPreview` as the macOS 27.2 SDK declares it (decision 391): building this file is the
    /// check, so a later SDK that renames or removes what Send to Vision Pro calls breaks `swift test`, not the app at
    /// the owner's desk. Nothing here is called; no test connects to a device.
    enum SpatialPreviewAPIProbes {
        /// The stage route and the document route, with the parameters `USDVisionPreview` passes.
        static func sessions(stage: USDStage, endpoint: SpatialPreviewEndpoint, file: URL) async throws {
            let usd = USDPreviewSession(stage: stage)
            try await usd.start(
                endpoint: endpoint, parameters: .processed([.optimized, .compressed]), viewerOptions: [.annotations])
            try await usd.start(endpoint: endpoint, parameters: .unmodified, viewerOptions: .default)
            for await event in usd.events {
                switch event {
                case .error(.assetUnshareable), .error(.readOnlyStage): break
                case .timeChanged, .playbackStateChanged: break
                @unknown default: break
                }
            }
            _ = usd.progress
            try await usd.close()

            let document = DocumentPreviewSession(name: "room", contentType: UTType.usdz)
            try await document.start(endpoint: endpoint)
            try await document.updateContents(url: file)
            try await document.close()

            let encoded = try JSONEncoder().encode(endpoint)
            _ = try JSONDecoder().decode(SpatialPreviewEndpoint.self, from: encoded)
        }

        /// Every session state, so a removed or renamed case fails the build; a new one only warns.
        static func words(for state: SpatialPreviewSessionState) -> String {
            switch state {
            case .waiting: "waiting"
            case .connected: "connected"
            case .interrupted: "interrupted"
            case .invalidated: "invalidated"
            @unknown default: "unknown"
            }
        }

        /// Every session error.
        static func words(for error: SpatialPreviewSessionError) -> String {
            switch error {
            case .invalidated: "invalidated"
            case .invalidSpatialPreviewEndpoint: "invalid endpoint"
            case .tooManySessions: "too many sessions"
            @unknown default: "unknown"
            }
        }
    }

    /// Present so `swift test --filter SpatialPreviewAPITests` builds the probes and runs something.
    struct SpatialPreviewAPITests {
        @Test func theProbesBuild() {
            #expect(SpatialPreviewAPIProbes.words(for: .connected) == "connected")
            #expect(SpatialPreviewAPIProbes.words(for: .tooManySessions) == "too many sessions")
        }
    }
#endif
