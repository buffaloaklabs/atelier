import ARKit
import AtelierCore
import Foundation
import Observation
import QuartzCore
import RealityKit
import UIKit

/// Runs room tracking, plane detection, scene reconstruction and world tracking, keeps the latest version of every
/// anchor, samples the headset's pose, logs how the meshes change, draws the detected wall, door and window planes, and
/// exports everything as a `VisionCaptureBundle`.
@MainActor
@Observable
final class CaptureModel {
    static let immersiveSpaceID = "capture"

    enum Phase: Equatable {
        case idle
        case starting
        case running
        case stopped
        case failed(String)
    }

    struct Export: Equatable {
        /// The bundle without meshes: everything extraction reads.
        var url: URL
        var bytes: Int
        /// The same bundle with scene-reconstruction meshes, the mesh-update log and the device poses, when they were
        /// asked for and written.
        var meshesURL: URL?
        var meshesBytes: Int?
        /// Device poses in the meshes file, and how many a second they came at.
        var poseCount = 0
        var poseRate: Double?
        /// Entries in the meshes file's mesh-update log, and whether the log stopped at its memory limit.
        var meshUpdateCount = 0
        var meshUpdateLogIsFull = false
        /// What `VisionCaptureExtractor` made of the export.
        var check: String
        /// What was left out because it was not finite, when anything was.
        var dropped: String?
    }

    var phase = Phase.idle
    /// Also write a second file with the scene-reconstruction meshes. It is large and extraction does not read it.
    var includeMeshes = false
    /// Set by the immersive space as it appears and disappears.
    var immersiveSpaceIsOpen = false
    private(set) var roomAnchors: [UUID: RoomAnchor] = [:]
    private(set) var planes: [UUID: PlaneAnchor] = [:]
    private(set) var meshes: [UUID: MeshAnchor] = [:]
    private(set) var lastExport: Export?
    private(set) var isExporting = false
    /// The latest problem reported by a data provider or an export.
    var notice: String?
    /// Counts every anchor update since `run()`, so an export can tell whether anything arrived after it.
    private(set) var changeCount = 0
    /// `changeCount` as of the last export that was written, or `nil` when nothing has been exported since `run()`.
    private(set) var exportedChangeCount: Int?
    /// Device poses sampled since `run()`, updated about once a second rather than with every sample.
    private(set) var poseCount = 0

    /// How often the headset's pose is sampled while a capture runs.
    static let poseSamplesPerSecond = 30.0
    /// The mesh-update log stops taking geometry past this many bytes of copied meshes, about four times as much in the
    /// meshes file, so a long capture cannot run the app out of memory and lose everything it holds.
    static let meshLogByteLimit = 200 << 20

    /// Every pose sampled since `run()`, oldest first. Only the meshes file holds them.
    @ObservationIgnored private var poses: [PoseSample] = []
    /// The logged mesh updates since `run()`, in the order they were logged. Only the meshes file holds them.
    @ObservationIgnored private var meshLog: [MeshLogEntry] = []
    @ObservationIgnored private var meshLogBytes = 0
    @ObservationIgnored private var meshLogIsFull = false
    @ObservationIgnored private var meshThrottle = MeshUpdateThrottle<UUID, AnchorUpdate<MeshAnchor>>()

    /// Whether the recording in memory holds anything an export has not written; Start would discard it.
    var hasUnexportedCapture: Bool {
        !planes.isEmpty && exportedChangeCount != changeCount
    }

    /// The root of the plane overlays, added to the immersive space.
    @ObservationIgnored let overlayRoot = Entity()
    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var overlays: [UUID: ModelEntity] = [:]
    /// Bumped by every `run()` and `stop()`, so a run that was stopped while it awaited can tell and give up.
    @ObservationIgnored private var generation = 0

    /// The providers this device lacks; empty on Apple Vision Pro, all three in the simulator.
    static var unsupportedProviders: [String] {
        var missing: [String] = []
        if !RoomTrackingProvider.isSupported { missing.append("room tracking") }
        if !PlaneDetectionProvider.isSupported { missing.append("plane detection") }
        if !SceneReconstructionProvider.isSupported { missing.append("scene reconstruction") }
        if !WorldTrackingProvider.isSupported { missing.append("world tracking") }
        return missing
    }

    var isRunning: Bool {
        phase == .starting || phase == .running
    }

    var currentRoom: RoomAnchor? {
        roomAnchors.values.first(where: \.isCurrentRoom)
    }

    /// Wall planes that belong to the current room. ARKit can split one wall into several planes, so this can exceed
    /// the number of walls in the room.
    var currentRoomWallPlanes: Int {
        guard let currentRoom else { return 0 }
        return currentRoom.planeAnchorIDs.filter { planes[$0]?.surfaceClassification == .wall }.count
    }

    /// Wall, door, window, floor and ceiling planes whose mesh vertices could not be read; the extractor falls back to
    /// their extent, whose axis layout is unverified.
    private(set) var planesWithoutVertices: Set<UUID> = []

    /// Plane counts by classification, largest first.
    var planeCounts: [(classification: String, count: Int)] {
        Dictionary(grouping: planes.values, by: \.surfaceClassification.caseName)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.classification < $1.classification }
    }

    /// Asks for world sensing and runs the three providers; call it once the immersive space is open. Returns false
    /// when it did not start (authorization denied, the session failed, or `stop()` was called meanwhile), so the
    /// caller can close the space.
    func run() async -> Bool {
        stopProviders()
        generation += 1
        let current = generation
        roomAnchors = [:]
        planes = [:]
        meshes = [:]
        planesWithoutVertices = []
        changeCount = 0
        exportedChangeCount = nil
        poses = []
        poseCount = 0
        meshLog = []
        meshLogBytes = 0
        meshLogIsFull = false
        meshThrottle = MeshUpdateThrottle()
        for overlay in overlays.values {
            overlay.removeFromParent()
        }
        overlays = [:]
        notice = nil
        phase = .starting

        let session = ARKitSession()
        let authorization = await session.requestAuthorization(for: [.worldSensing])
        guard generation == current else { return false }
        guard authorization[.worldSensing] == .allowed else {
            phase = .failed(
                "World sensing is not allowed. Allow Drawing Room Capture to use your surroundings in Settings > "
                    + "Privacy & Security, then press Start again.")
            return false
        }
        let roomTracking = RoomTrackingProvider()
        let planeDetection = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
        let sceneReconstruction = SceneReconstructionProvider(modes: [.classification])
        // In the same session, so its device anchors share the world frame of the other providers' anchors.
        let worldTracking = WorldTrackingProvider()
        do {
            try await session.run([roomTracking, planeDetection, sceneReconstruction, worldTracking])
        } catch {
            if generation == current {
                phase = .failed("The capture session did not start: \(error.localizedDescription)")
            }
            return false
        }
        guard generation == current else {
            session.stop()
            return false
        }
        self.session = session
        tasks = [
            Task { [weak self] in
                for await update in roomTracking.anchorUpdates { self?.apply(update) }
            },
            Task { [weak self] in
                for await update in planeDetection.anchorUpdates { self?.apply(update) }
            },
            Task { [weak self] in
                for await update in sceneReconstruction.anchorUpdates { self?.apply(update) }
            },
            // Samples the pose on a fixed schedule, skipping ahead rather than bursting when it falls behind, and
            // logs any held mesh update whose window has passed.
            Task { [weak self] in
                let clock = ContinuousClock()
                let interval = Duration.seconds(1 / Self.poseSamplesPerSecond)
                var next = clock.now
                while !Task.isCancelled {
                    guard let self else { return }
                    self.samplePose(from: worldTracking)
                    self.log(self.meshThrottle.due(at: CACurrentMediaTime()))
                    next = max(next + interval, clock.now)
                    try? await Task.sleep(until: next, clock: clock)
                }
            },
            Task { [weak self] in
                for await event in session.events {
                    if case .dataProviderStateChanged(_, let state, let error) = event, let error {
                        self?.notice = "A data provider changed to \(state): \(error.localizedDescription)"
                    }
                }
            },
        ]
        phase = .running
        return true
    }

    /// Stops the providers and keeps every anchor received so far for export, logging every mesh's final state.
    /// Stopping while still starting ends idle.
    func stop() {
        generation += 1
        stopProviders()
        log(meshThrottle.flushAll(at: CACurrentMediaTime()))
        poseCount = poses.count
        switch phase {
        case .running: phase = .stopped
        case .starting: phase = .idle
        default: break
        }
    }

    private func stopProviders() {
        for task in tasks {
            task.cancel()
        }
        tasks = []
        session?.stop()
        session = nil
    }

    private func apply(_ update: AnchorUpdate<RoomAnchor>) {
        changeCount += 1
        switch update.event {
        case .added, .updated: roomAnchors[update.anchor.id] = update.anchor
        case .removed: roomAnchors[update.anchor.id] = nil
        }
    }

    private func apply(_ update: AnchorUpdate<PlaneAnchor>) {
        changeCount += 1
        let anchor = update.anchor
        overlays[anchor.id]?.removeFromParent()
        overlays[anchor.id] = nil
        switch update.event {
        case .added, .updated:
            planes[anchor.id] = anchor
            let shell: Set<SurfaceClassification> = [.wall, .door, .window, .floor, .ceiling]
            if shell.contains(anchor.surfaceClassification) && anchor.geometry.meshVertices.float3Vectors().count < 3 {
                planesWithoutVertices.insert(anchor.id)
            } else {
                planesWithoutVertices.remove(anchor.id)
            }
            if let overlay = PlaneOverlay.entity(for: anchor) {
                overlayRoot.addChild(overlay)
                overlays[anchor.id] = overlay
            }
        case .removed:
            planes[anchor.id] = nil
            planesWithoutVertices.remove(anchor.id)
        }
    }

    private func apply(_ update: AnchorUpdate<MeshAnchor>) {
        changeCount += 1
        switch update.event {
        case .added, .updated:
            meshes[update.anchor.id] = update.anchor
            log(meshThrottle.changed(update, for: update.anchor.id, at: CACurrentMediaTime()))
        case .removed:
            meshes[update.anchor.id] = nil
            log(meshThrottle.removed(update, for: update.anchor.id))
        }
    }

    /// Appends the updates the throttle released to the mesh-update log, copying each mesh out of ARKit's buffers.
    /// Past `meshLogByteLimit` only removals are logged.
    private func log(_ updates: [AnchorUpdate<MeshAnchor>]) {
        for update in updates {
            let event: VisionCaptureBundle.MeshUpdateRecord.Event
            switch update.event {
            case .added: event = .added
            case .updated: event = .updated
            case .removed: event = .removed
            }
            var snapshot: MeshSnapshot?
            if event != .removed {
                guard !meshLogIsFull else { continue }
                let copy = MeshSnapshot(update.anchor)
                guard meshLogBytes + copy.bytes <= Self.meshLogByteLimit else {
                    meshLogIsFull = true
                    notice =
                        "The mesh-update log is full, so later mesh changes are not logged; the capture, the final "
                        + "meshes and the device poses are still recorded."
                    continue
                }
                meshLogBytes += copy.bytes
                snapshot = copy
            }
            meshLog.append(
                MeshLogEntry(anchorID: update.anchor.id, event: event, timestamp: update.timestamp, snapshot: snapshot))
        }
    }

    /// Records the headset's pose now, when world tracking has one.
    private func samplePose(from provider: WorldTrackingProvider) {
        let time = CACurrentMediaTime()
        guard let anchor = provider.queryDeviceAnchor(atTimestamp: time) else { return }
        poses.append(
            PoseSample(timestamp: time, originFromDevice: anchor.originFromAnchorTransform, isTracked: anchor.isTracked)
        )
        if poses.count % Int(Self.poseSamplesPerSecond) == 0 {
            poseCount = poses.count
        }
    }

    /// Writes `vision-<time>.json` (planes and room anchors, readable JSON) first, then, when meshes are asked for,
    /// `vision-<time>-meshes.json` (the same bundle with meshes, compact). The recording stays in memory whatever
    /// happens, so Export can be pressed again after a failure. Values that are not finite, which JSON cannot hold,
    /// are left out and counted rather than failing the export.
    ///
    /// When nothing has been captured since the last export that was written, it writes nothing and says which file
    /// already holds the capture, so repeated presses do not leave identical files.
    func export() async {
        if let saved = CaptureExportGate.alreadySaved(
            changeCount: changeCount, exportedChangeCount: exportedChangeCount, wantsMeshes: includeMeshes,
            lastExportHasMeshes: lastExport?.meshesURL != nil, lastFileName: lastExport?.url.lastPathComponent)
        {
            notice = "The capture is already saved as \(saved); nothing has been captured since it was written."
            return
        }
        isExporting = true
        defer { isExporting = false }
        let snapshot = changeCount
        let rooms = Array(roomAnchors.values)
        let planes = Array(planes.values)
        let meshes = includeMeshes ? Array(meshes.values) : nil
        if includeMeshes {
            // Exporting while the capture runs: log each mesh's latest state as of now.
            log(meshThrottle.flushAll(at: CACurrentMediaTime()))
        }
        let poses = poses
        // Oldest first; entries held by the throttle were logged after later ones.
        let meshLog = meshLog.enumerated()
            .sorted {
                $0.element.timestamp != $1.element.timestamp
                    ? $0.element.timestamp < $1.element.timestamp : $0.offset < $1.offset
            }
            .map(\.element)
        let meshLogIsFull = meshLogIsFull
        let device = "\(UIDevice.current.model) (\(UIDevice.current.systemName) \(UIDevice.current.systemVersion))"
        let capturedAt = Date()

        // The bundle extraction needs, written before anything optional.
        let main = await Task.detached(priority: .userInitiated) { () -> Result<Export, any Error> in
            Result {
                var dropped = DroppedValues()
                let bundle = VisionCaptureBundle(
                    capturedAt: capturedAt, deviceModel: device,
                    roomAnchors: rooms.compactMap { ARKitRecords.room($0, dropped: &dropped) },
                    planes: planes.compactMap { ARKitRecords.plane($0, dropped: &dropped) })
                let data = try ContractCoding.encoder.encode(bundle)
                let url = try CaptureFiles.url(prefix: "vision", date: capturedAt, extension: "json")
                try data.write(to: url, options: .atomic)
                let check = ExtractionCheck.summary { try VisionCaptureExtractor().extract(bundle, name: "Check") }
                return Export(url: url, bytes: data.count, meshesURL: nil, check: check, dropped: dropped.summary)
            }
        }.value
        guard case .success(var export) = main else {
            if case .failure(let error) = main {
                notice = "Export failed, and the capture is still in memory; press Export to try again. \(error)"
            }
            return
        }
        lastExport = export
        exportedChangeCount = snapshot
        notice = nil

        guard let meshes else { return }
        let withMeshes = await Task.detached(priority: .userInitiated) { () -> Result<(URL, Int), any Error> in
            Result {
                // The planes and room anchors drop exactly what they dropped above; the main export reported it.
                var dropped = DroppedValues()
                let bundle = VisionCaptureBundle(
                    capturedAt: capturedAt, deviceModel: device,
                    roomAnchors: rooms.compactMap { ARKitRecords.room($0, dropped: &dropped) },
                    planes: planes.compactMap { ARKitRecords.plane($0, dropped: &dropped) },
                    meshes: meshes.compactMap { ARKitRecords.mesh($0, dropped: &dropped) })
                let url = try CaptureFiles.url(
                    prefix: "vision", date: capturedAt, suffix: "-meshes", extension: "json")
                // The poses and the update log are converted one element at a time as they are written.
                try bundle.writeCompact(
                    to: url,
                    devicePoses: poses.lazy.compactMap { sample in
                        var ignored = DroppedValues()
                        return ARKitRecords.pose(sample, dropped: &ignored)
                    },
                    meshUpdates: meshLog.lazy.compactMap { entry in
                        var ignored = DroppedValues()
                        return ARKitRecords.meshUpdate(entry, dropped: &ignored)
                    })
                let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                return (url, bytes)
            }
        }.value
        switch withMeshes {
        case .success(let (url, bytes)):
            export.meshesURL = url
            export.meshesBytes = bytes
            export.poseCount = poses.count
            if let first = poses.first, let last = poses.last, last.timestamp > first.timestamp {
                export.poseRate = Double(poses.count - 1) / (last.timestamp - first.timestamp)
            }
            export.meshUpdateCount = meshLog.count
            export.meshUpdateLogIsFull = meshLogIsFull
            lastExport = export
        case .failure(let error):
            notice = "The capture was saved without meshes; the mesh file failed: \(error)"
        }
    }
}

/// Translucent overlays for wall, door and window planes, drawn from each plane's own mesh in anchor space.
@MainActor
enum PlaneOverlay {
    static func entity(for anchor: PlaneAnchor) -> ModelEntity? {
        let color: UIColor
        switch anchor.surfaceClassification {
        case .wall: color = .systemBlue
        case .door: color = .systemGreen
        case .window: color = .systemYellow
        default: return nil
        }
        let positions = anchor.geometry.meshVertices.float3Vectors()
        let front = anchor.geometry.meshFaces.triangleIndices()
        guard positions.count >= 3, front.count >= 3 else { return nil }
        // Both windings, so the overlay shows from either side of the plane.
        var indices = front
        for start in stride(from: 0, to: front.count - 2, by: 3) {
            indices += [front[start], front[start + 2], front[start + 1]]
        }
        var descriptor = MeshDescriptor(name: "plane")
        descriptor.positions = MeshBuffers.Positions(positions)
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        var material = UnlitMaterial(color: color)
        material.blending = .transparent(opacity: 0.35)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        entity.transform = Transform(matrix: anchor.originFromAnchorTransform)
        return entity
    }
}
