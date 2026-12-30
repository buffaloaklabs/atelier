import ARKit
import AtelierCore
import AtelierVisionKit
import Foundation
import Metal
import QuartzCore
import RealityKit
import simd

/// ARKit while the room is open (decision 528): world tracking for the room's anchor and where the owner faces, planes
/// for the walls and the floor, and the reconstructed mesh, which a pinch lands on. Everything it reads goes to
/// `HeadsetModel.alignment` in Core's terms; nothing here decides.
@Observable @MainActor
final class RoomTracking {
    /// The name every mesh entity carries, so a tap is taken only on the real room.
    static let meshName = "reconstructed-room"

    /// The floor's height in the world: the largest floor plane's.
    private(set) var floorHeight = 0.0
    /// Each world anchor's transform and whether it is tracked now, by ID.
    private(set) var anchors: [UUID: (transform: simd_float4x4, tracked: Bool)] = [:]
    /// What ARKit could not do, said in the room's panel.
    private(set) var problem: String?
    /// Whether the room's immersive space is open, which the window's Show in Room reads; the space sets it, so a room
    /// closed by the system is not shown as open.
    var isOpen = false
    /// The reconstructed mesh's collision entities, added to the room's content.
    let meshRoot = Entity()

    @ObservationIgnored private var session: ARKitSession?
    @ObservationIgnored private var world: WorldTrackingProvider?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var planes = SeenPlanes()
    @ObservationIgnored private var meshes: [UUID: Entity] = [:]
    @ObservationIgnored private var lastWallsSent = Date.distantPast
    @ObservationIgnored private var wallsPending = false

    /// Runs the providers until `stop()`; the walls it sees go to `model.alignment`.
    func run(model: HeadsetModel) async {
        guard session == nil else { return }
        guard WorldTrackingProvider.isSupported, PlaneDetectionProvider.isSupported,
            SceneReconstructionProvider.isSupported
        else {
            problem = "This device cannot track the room."
            return
        }
        let session = ARKitSession()
        let world = WorldTrackingProvider()
        let planes = PlaneDetectionProvider(alignments: [.horizontal, .vertical])
        let reconstruction = SceneReconstructionProvider()
        self.session = session
        self.world = world
        do {
            try await session.run([world, planes, reconstruction])
        } catch {
            // Closed, and perhaps opened again, while it was starting (decision 1637).
            guard self.session === session else { return }
            problem =
                "Drawing Room cannot see the room (\(error.localizedDescription)). Allow world sensing in Settings."
            self.session = nil
            self.world = nil
            return
        }
        guard self.session === session else {
            session.stop()
            return
        }
        problem = nil
        // An update already on its way when the room closes must not bring back a place `stop()` forgot.
        tasks = [
            Task { [weak self] in
                for await update in planes.anchorUpdates {
                    guard !Task.isCancelled else { return }
                    self?.plane(update, model: model)
                }
            },
            Task { [weak self] in
                for await update in reconstruction.anchorUpdates { await self?.mesh(update) }
            },
            Task { [weak self] in
                for await update in world.anchorUpdates {
                    guard !Task.isCancelled else { return }
                    self?.anchor(update, model: model)
                }
            },
        ]
    }

    /// Ends tracking and forgets every place read from it: the next space's origin is elsewhere (decision 1626).
    func stop() {
        for task in tasks { task.cancel() }
        tasks = []
        session?.stop()
        session = nil
        world = nil
        planes = SeenPlanes()
        anchors = [:]
        floorHeight = 0
        for entity in meshes.values { entity.removeFromParent() }
        meshes = [:]
    }

    /// Anchors the room at `matrix` (world from room) and returns the anchor's ID.
    func addAnchor(at matrix: simd_double4x4) async throws -> UUID {
        guard let world else { throw TrackingError.notRunning }
        let anchor = WorldAnchor(originFromAnchorTransform: simd_float4x4(matrix))
        try await world.addAnchor(anchor)
        // Its place is in a space that has closed since.
        guard self.world === world else { throw TrackingError.notRunning }
        anchors[anchor.id] = (anchor.originFromAnchorTransform, true)
        return anchor.id
    }

    func removeAnchor(_ id: UUID) async {
        try? await world?.removeAnchor(forID: id)
        anchors[id] = nil
    }

    /// Where the owner faces on the floor now.
    func facing() -> Vec2? { head()?.facing }

    /// Where the owner's head is and faces now.
    func head() -> HeadPose? {
        guard let world, world.state == .running,
            let device = world.queryDeviceAnchor(atTimestamp: CACurrentMediaTime())
        else { return nil }
        return AnchorPose.head(device: simd_double4x4(device.originFromAnchorTransform))
    }

    /// Tells the model where the room's remembered anchor is, and the alignment whether it is tracked. The place goes
    /// first, so a room found again is never snapped to the walls under its anchor's old place (decision 1303).
    func syncAnchor(model: HeadsetModel) {
        guard let id = model.rememberedAnchorID, let anchor = anchors[id] else {
            model.roomAnchorPlaced(nil, floorHeight: nil)
            return
        }
        // Where the anchor is, so the paint is snapped to the walls seen while the room stands on it (decision 845),
        // and a pinch is put in the room's frame (decision 1303).
        // An anchor that is not tracked has no place.
        let placed = anchor.tracked ? AnchorPose.transform(of: simd_double4x4(anchor.transform)) : nil
        model.roomAnchorPlaced(placed?.transform, floorHeight: placed?.floorHeight)
        model.alignment.anchorTracked(anchor.tracked)
    }

    /// Adjust, from the panel of either mode: the alignment goes back to confirming from where the room's anchor is in
    /// the world, which ends placing.
    func adjustAlignment(of model: HeadsetModel) {
        let current = model.rememberedAnchorID.flatMap { anchors[$0] }.map {
            AnchorPose.transform(of: simd_double4x4($0.transform)).transform
        }
        model.alignment.adjust(from: current)
    }

    private func plane(_ update: AnchorUpdate<PlaneAnchor>, model: HeadsetModel) {
        let anchor = update.anchor
        switch update.event {
        case .added, .updated:
            switch anchor.surfaceClassification {
            // ARKit does not name it, for now or for good: the plane stays what it was.
            case .none:
                return
            case .wall:
                let points = AnchorPose.floorPoints(
                    Self.vertices(of: anchor.geometry.meshVertices),
                    originFromAnchor: simd_double4x4(anchor.originFromAnchorTransform))
                planes.saw(anchor.id, as: .wall(DetectedWall.fitted(toFloorPoints: points)))
            case .floor:
                let extent = anchor.geometry.extent
                planes.saw(
                    anchor.id,
                    as: .floor(
                        area: Double(extent.width * extent.height),
                        height: Double(anchor.originFromAnchorTransform.columns.3.y)))
            default:
                planes.saw(anchor.id, as: .other)
            }
        case .removed:
            planes.removed(anchor.id)
        }
        // With no floor in sight the last height stands.
        if let height = planes.floorHeight, height != floorHeight { floorHeight = height }
        sendWalls(to: model)
    }

    /// The walls to the alignment, at most twice a second, the last change always sent.
    private func sendWalls(to model: HeadsetModel) {
        let wait = 0.5 - Date().timeIntervalSince(lastWallsSent)
        guard wait <= 0 else {
            guard !wallsPending else { return }
            wallsPending = true
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard let self else { return }
                wallsPending = false
                sendWalls(to: model)
            }
            return
        }
        lastWallsSent = Date()
        model.wallsDetected(planes.walls)
    }

    private func mesh(_ update: AnchorUpdate<MeshAnchor>) async {
        let anchor = update.anchor
        switch update.event {
        case .added, .updated:
            guard let shape = try? await ShapeResource.generateStaticMesh(from: anchor), !Task.isCancelled else {
                return
            }
            let entity = meshes[anchor.id] ?? Entity()
            entity.name = Self.meshName
            entity.components.set(CollisionComponent(shapes: [shape], isStatic: true))
            entity.components.set(InputTargetComponent())
            entity.transform = Transform(matrix: anchor.originFromAnchorTransform)
            if meshes[anchor.id] == nil {
                meshes[anchor.id] = entity
                meshRoot.addChild(entity)
            }
        case .removed:
            meshes.removeValue(forKey: anchor.id)?.removeFromParent()
        }
    }

    private func anchor(_ update: AnchorUpdate<WorldAnchor>, model: HeadsetModel) {
        let anchor = update.anchor
        switch update.event {
        case .added, .updated:
            anchors[anchor.id] = (anchor.originFromAnchorTransform, anchor.isTracked)
        case .removed:
            anchors[anchor.id] = nil
            // The room's own anchor gone: lost, never drawn at the world's origin (decision 533).
            if anchor.id == model.rememberedAnchorID { model.alignment.anchorTracked(false) }
        }
        syncAnchor(model: model)
    }

    /// A plane's mesh points, in its anchor's space.
    private static func vertices(of source: GeometrySource) -> [SIMD3<Double>] {
        guard source.format == .float3 else { return [] }
        let base = source.buffer.contents().advanced(by: source.offset)
        return (0..<source.count).map { index in
            let point = base.advanced(by: index * source.stride).assumingMemoryBound(to: Float.self)
            return SIMD3(Double(point[0]), Double(point[1]), Double(point[2]))
        }
    }

    enum TrackingError: Error {
        case notRunning
    }
}

extension simd_float4x4 {
    init(_ matrix: simd_double4x4) {
        self.init(
            columns: (
                SIMD4<Float>(matrix.columns.0), SIMD4<Float>(matrix.columns.1), SIMD4<Float>(matrix.columns.2),
                SIMD4<Float>(matrix.columns.3)
            ))
    }
}

extension simd_double4x4 {
    init(_ matrix: simd_float4x4) {
        self.init(
            columns: (
                SIMD4<Double>(matrix.columns.0), SIMD4<Double>(matrix.columns.1), SIMD4<Double>(matrix.columns.2),
                SIMD4<Double>(matrix.columns.3)
            ))
    }
}
