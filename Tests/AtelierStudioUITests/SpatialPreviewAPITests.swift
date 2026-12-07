#if os(macOS)
    import SpatialPreview
    import SwiftUI
    import Testing
    import _SpatialPreview_SwiftUI

    /// Compile probes for the parts of `SpatialPreview` the window uses (decision 391): the device picker, and the
    /// observer of a headset on Mac Virtual Display. Never called, so `just check` starts no device discovery.
    @MainActor
    enum StudioSpatialPreviewProbes {
        /// A view that would present the picker.
        struct PickerProbe: View {
            @State private var isPresented = false

            var body: some View {
                Color.clear.background(SpatialPreviewDevicePicker(isPresented: $isPresented) { _ in })
            }
        }

        /// The observer's two members.
        static func observe() async throws -> (Bool, SpatialPreviewEndpoint) {
            let observer = ConnectedSpatialEndpointObserver()
            let available = observer.isEndpointAvailable
            return (available, try await observer.endpoint)
        }

        /// The observer's error, which the live sender reads as no headset.
        nonisolated static func isUnavailable(_ error: any Error) -> Bool {
            error is ConnectedSpatialEndpointObserver.UnavailableError
        }
    }

    struct StudioSpatialPreviewAPITests {
        @Test func theProbesBuild() {
            #expect(!StudioSpatialPreviewProbes.isUnavailable(CancellationError()))
        }
    }
#endif
