import RealityKit
import SwiftUI

@main
struct VisionCaptureApp: App {
    @State private var model = CaptureModel()

    var body: some SwiftUI.Scene {
        WindowGroup {
            ContentView(model: model)
        }
        .defaultSize(width: 620, height: 760)

        ImmersiveSpace(id: CaptureModel.immersiveSpaceID) {
            RealityView { content in
                content.add(model.overlayRoot)
            }
            .onAppear {
                model.immersiveSpaceIsOpen = true
            }
            .onDisappear {
                // The system can close the space (for example with the Digital Crown); keep what was captured.
                model.immersiveSpaceIsOpen = false
                model.stop()
            }
        }
        .immersionStyle(selection: .constant(.mixed), in: .mixed)
    }
}

struct ContentView: View {
    @Bindable var model: CaptureModel
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @State private var confirmingDiscard = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(status)
                        .font(.headline)
                    if let notice = model.notice {
                        Text(notice).foregroundStyle(.orange)
                    }
                    HStack {
                        Button("Start") {
                            if model.hasUnexportedCapture {
                                confirmingDiscard = true
                            } else {
                                Task { await start() }
                            }
                        }
                        .disabled(model.isRunning || !CaptureModel.unsupportedProviders.isEmpty)
                        Button("Stop") { Task { await stop() } }
                            .disabled(!model.isRunning)
                        Button("Export") { Task { await model.export() } }
                            .disabled(model.planes.isEmpty || model.isExporting)
                    }
                    .buttonStyle(.borderedProminent)
                    Toggle("Also save raw meshes (a second, much larger file)", isOn: $model.includeMeshes)
                    if model.isRunning || model.poseCount > 0 {
                        Text("Device poses: \(model.poseCount), saved in the raw meshes file")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Detected") {
                    LabeledContent("Room anchors", value: "\(model.roomAnchors.count)")
                    LabeledContent("Current room wall planes", value: currentRoomWallPlanes)
                    LabeledContent("Mesh anchors", value: "\(model.meshes.count)")
                    ForEach(model.planeCounts, id: \.classification) { entry in
                        LabeledContent("Planes: \(entry.classification)", value: "\(entry.count)")
                    }
                    if !model.planesWithoutVertices.isEmpty {
                        Text(
                            "Warning: \(model.planesWithoutVertices.count) wall, door, window, floor or ceiling plane(s) "
                                + "have no readable vertices; the Mac will read them from their extents instead."
                        )
                        .foregroundStyle(.orange)
                    }
                }

                if let export = model.lastExport {
                    Section("Last export") {
                        Text(export.url.lastPathComponent)
                        Text(ByteCountFormatter.string(fromByteCount: Int64(export.bytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                        Text(export.check)
                        if let dropped = export.dropped {
                            Text(dropped).foregroundStyle(.orange)
                        }
                        ShareLink(item: export.url) {
                            Label("Share (AirDrop to the Mac)", systemImage: "square.and.arrow.up")
                        }
                        if let meshesURL = export.meshesURL {
                            Text(meshesSummary(export, name: meshesURL.lastPathComponent))
                                .foregroundStyle(.secondary)
                            if export.meshUpdateLogIsFull {
                                Text("The mesh-update log reached its memory limit; later mesh changes are not in it.")
                                    .foregroundStyle(.orange)
                            }
                            ShareLink(item: meshesURL) {
                                Label("Share the mesh file", systemImage: "square.and.arrow.up")
                            }
                        }
                        Text("Also in the Files app: On My Apple Vision Pro > Drawing Room Capture.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Drawing Room Capture")
            .alert("Discard the capture that has not been exported?", isPresented: $confirmingDiscard) {
                Button("Discard and Start", role: .destructive) { Task { await start() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "Start begins a new capture and discards the one in memory. To keep it, press Cancel, then "
                        + "Export.")
            }
        }
    }

    /// The meshes file's name, size, device poses and mesh-update log.
    private func meshesSummary(_ export: CaptureModel.Export, name: String) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(export.meshesBytes ?? 0), countStyle: .file)
        let rate = export.poseRate.map { String(format: " (%.0f a second)", $0) } ?? ""
        return "\(name), \(size): \(export.poseCount) device poses\(rate), \(export.meshUpdateCount) mesh updates"
    }

    /// ARKit can split one wall into several planes, so this can be more than the room's walls.
    private var currentRoomWallPlanes: String {
        model.currentRoom == nil ? "no current room yet" : "\(model.currentRoomWallPlanes)"
    }

    private var status: String {
        if !CaptureModel.unsupportedProviders.isEmpty {
            return "Room capture is not supported on this device (missing "
                + CaptureModel.unsupportedProviders.joined(separator: ", ") + ")."
        }
        switch model.phase {
        case .idle: return "Press Start, then walk the room. Blue is wall, green is door, yellow is window."
        case .starting: return "Starting…"
        case .running: return "Capturing. Walk the perimeter and look at every corner, floor to ceiling."
        case .stopped: return "Stopped. Export to save what was captured."
        case .failed(let message): return message
        }
    }

    private func start() async {
        // Starting at once disables Start, so a second tap while the space opens does nothing.
        model.phase = .starting
        if !model.immersiveSpaceIsOpen {
            switch await openImmersiveSpace(id: CaptureModel.immersiveSpaceID) {
            case .opened:
                model.immersiveSpaceIsOpen = true
            default:
                model.phase = .failed("The immersive space did not open, so ARKit cannot run. Press Start again.")
                return
            }
            // Stop was pressed while the space opened.
            guard model.phase == .starting else {
                await closeSpace()
                return
            }
        }
        if await !model.run() {
            await closeSpace()
        }
    }

    private func stop() async {
        model.stop()
        await closeSpace()
    }

    private func closeSpace() async {
        guard model.immersiveSpaceIsOpen else { return }
        await dismissImmersiveSpace()
        model.immersiveSpaceIsOpen = false
    }
}
