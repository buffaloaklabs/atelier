import Foundation

/// The JSON bundle the visionOS capture app exports: plain mirrors of ARKit's room, plane and mesh anchors.
///
/// Encode and decode it with `ContractCoding`. Every transform is a `simd_float4x4` written as sixteen numbers,
/// column-major (`columns.0.x, columns.0.y, columns.0.z, columns.0.w, columns.1.x, …`). Every point is `[x, y, z]` in
/// meters in the anchor's own space, which the anchor's `worldFromAnchor` maps to the world frame. Classification and
/// alignment strings are the ARKit case names: `wall`, `floor`, `ceiling`, `door`, `window`, `table`, … and
/// `horizontal`, `vertical`, `slanted`.
///
/// The world frame is ARKit's: the origin of the `ARKitSession` that ran the capture, which every anchor in the bundle
/// (room, plane, mesh and device) shares. Timestamps are in seconds on the clock ARKit stamps anchors with, the host
/// clock `CACurrentMediaTime()` reads: seconds since the device started, not counting time asleep. They only order
/// events within one capture and mean nothing across captures.
///
/// The app writes two files. The main one, which extraction reads, holds room anchors and planes. The meshes file,
/// written only when asked for, is the same bundle plus `meshes`, `meshUpdates` and `devicePoses`; each of those three
/// is `nil` in the main file.
public struct VisionCaptureBundle: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var capturedAt: Date
    /// The device that captured it, such as `Apple Vision Pro`, for the record only.
    public var deviceModel: String
    /// From `RoomTrackingProvider`: every room anchor, including rooms other than the current one.
    public var roomAnchors: [RoomAnchorRecord]
    /// From `PlaneDetectionProvider`, with vertical and horizontal alignments.
    public var planes: [PlaneRecord]
    /// From `SceneReconstructionProvider`, when it ran. Recorded for later work; extraction does not read it.
    public var meshes: [MeshRecord]?
    /// The headset's pose through the capture, oldest first, from `WorldTrackingProvider`. Only in the meshes file.
    /// Recorded for later work; extraction does not read it.
    public var devicePoses: [DevicePoseRecord]?
    /// How the scene-reconstruction meshes changed through the capture, oldest first. Only in the meshes file.
    /// Recorded for later work; extraction does not read it.
    public var meshUpdates: [MeshUpdateRecord]?

    public init(
        schemaVersion: Int = VisionCaptureBundle.currentSchemaVersion,
        capturedAt: Date,
        deviceModel: String,
        roomAnchors: [RoomAnchorRecord],
        planes: [PlaneRecord],
        meshes: [MeshRecord]? = nil,
        devicePoses: [DevicePoseRecord]? = nil,
        meshUpdates: [MeshUpdateRecord]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.capturedAt = capturedAt
        self.deviceModel = deviceModel
        self.roomAnchors = roomAnchors
        self.planes = planes
        self.meshes = meshes
        self.devicePoses = devicePoses
        self.meshUpdates = meshUpdates
    }

    /// One `PlaneAnchor`.
    public struct PlaneRecord: Codable, Sendable, Equatable {
        /// `PlaneAnchor.id.uuidString`.
        public var id: String
        /// `originFromAnchorTransform`, sixteen values column-major.
        public var worldFromAnchor: [Double]
        /// `surfaceClassification`'s case name: `wall`, `floor`, `ceiling`, `door`, `window`, `table`, `seat`, ….
        public var classification: String
        /// `alignment`'s case name: `horizontal`, `vertical` or `slanted`.
        public var alignment: String
        /// `geometry.extent.width`: the extent's size along its local x.
        public var extentWidth: Double
        /// `geometry.extent.height`: the extent's size along its other in-plane axis.
        public var extentHeight: Double
        /// `geometry.extent.anchorFromExtentTransform`, sixteen values column-major.
        public var anchorFromExtent: [Double]
        /// `geometry.meshVertices` as `[x, y, z]` points in anchor space, when the app recorded them.
        public var boundaryVertices: [[Double]]?

        public init(
            id: String,
            worldFromAnchor: [Double],
            classification: String,
            alignment: String,
            extentWidth: Double,
            extentHeight: Double,
            anchorFromExtent: [Double],
            boundaryVertices: [[Double]]? = nil
        ) {
            self.id = id
            self.worldFromAnchor = worldFromAnchor
            self.classification = classification
            self.alignment = alignment
            self.extentWidth = extentWidth
            self.extentHeight = extentHeight
            self.anchorFromExtent = anchorFromExtent
            self.boundaryVertices = boundaryVertices
        }
    }

    /// One `RoomAnchor`.
    public struct RoomAnchorRecord: Codable, Sendable, Equatable {
        /// `RoomAnchor.id.uuidString`.
        public var id: String
        /// `originFromAnchorTransform`, sixteen values column-major.
        public var worldFromAnchor: [Double]
        public var isCurrentRoom: Bool
        /// `planeAnchorIDs`, as UUID strings matching `PlaneRecord.id`.
        public var planeAnchorIDs: [String]
        /// `meshAnchorIDs`, as UUID strings matching `MeshRecord.id`.
        public var meshAnchorIDs: [String]
        /// `geometries(classifiedAs:)` for each classification the app asked for, in anchor space.
        public var classifiedGeometries: [ClassifiedGeometry]

        public init(
            id: String,
            worldFromAnchor: [Double],
            isCurrentRoom: Bool,
            planeAnchorIDs: [String],
            meshAnchorIDs: [String],
            classifiedGeometries: [ClassifiedGeometry]
        ) {
            self.id = id
            self.worldFromAnchor = worldFromAnchor
            self.isCurrentRoom = isCurrentRoom
            self.planeAnchorIDs = planeAnchorIDs
            self.meshAnchorIDs = meshAnchorIDs
            self.classifiedGeometries = classifiedGeometries
        }
    }

    /// One `MeshAnchor.Geometry` returned by `RoomAnchor.geometries(classifiedAs:)`.
    public struct ClassifiedGeometry: Codable, Sendable, Equatable {
        /// The `SurfaceClassification` case name the geometry was requested with.
        public var classification: String
        /// `[x, y, z]` points in the room anchor's space.
        public var vertices: [[Double]]
        /// Three indices into `vertices` per triangle.
        public var triangleIndices: [UInt32]

        public init(classification: String, vertices: [[Double]], triangleIndices: [UInt32]) {
            self.classification = classification
            self.vertices = vertices
            self.triangleIndices = triangleIndices
        }
    }

    /// One `MeshAnchor` from scene reconstruction.
    public struct MeshRecord: Codable, Sendable, Equatable {
        public var id: String
        public var worldFromAnchor: [Double]
        /// `[x, y, z]` points in anchor space.
        public var vertices: [[Double]]
        /// Three indices into `vertices` per triangle.
        public var triangleIndices: [UInt32]
        /// One `SurfaceClassification` raw value per triangle, when classification ran.
        public var faceClassifications: [UInt8]?

        public init(
            id: String,
            worldFromAnchor: [Double],
            vertices: [[Double]],
            triangleIndices: [UInt32],
            faceClassifications: [UInt8]? = nil
        ) {
            self.id = id
            self.worldFromAnchor = worldFromAnchor
            self.vertices = vertices
            self.triangleIndices = triangleIndices
            self.faceClassifications = faceClassifications
        }
    }

    /// One sample of `WorldTrackingProvider.queryDeviceAnchor(atTimestamp:)`: where the headset was at `timestamp`.
    ///
    /// The app samples it several times a second while a capture runs (the meshes file's own samples show the rate).
    /// A query that returned no anchor, as it does before world tracking starts, is not recorded.
    public struct DevicePoseRecord: Codable, Sendable, Equatable {
        /// The time queried, in seconds, on ARKit's anchor clock (`CACurrentMediaTime()`), the clock of
        /// `MeshUpdateRecord.timestamp`.
        public var timestamp: Double
        /// The `DeviceAnchor`'s `originFromAnchorTransform`, sixteen values column-major: it maps the device's own
        /// space to the world frame the other anchors use, with translation in meters.
        public var worldFromAnchor: [Double]
        /// The `DeviceAnchor`'s `isTracked`: false when ARKit had lost tracking and the pose is only its best guess.
        public var isTracked: Bool

        public init(timestamp: Double, worldFromAnchor: [Double], isTracked: Bool) {
            self.timestamp = timestamp
            self.worldFromAnchor = worldFromAnchor
            self.isTracked = isTracked
        }
    }

    /// One change to a scene-reconstruction `MeshAnchor`.
    ///
    /// The app logs every `removed` event, but at most one `added` or `updated` entry per anchor every two seconds:
    /// within that window it keeps the latest state, and an anchor's latest state is always logged before its removal
    /// and when the capture stops. So the last entry for an anchor that was not removed is its state in `meshes`,
    /// unless the log reached the app's memory limit, after which the app logs only removals.
    public struct MeshUpdateRecord: Codable, Sendable, Equatable {
        /// `AnchorUpdate.Event`'s case name.
        public enum Event: String, Codable, Sendable, CaseIterable {
            case added
            case updated
            case removed
        }

        /// `MeshAnchor.id.uuidString`, matching `MeshRecord.id`.
        public var anchorID: String
        public var event: Event
        /// `AnchorUpdate.timestamp`, in seconds, on ARKit's anchor clock (`CACurrentMediaTime()`).
        public var timestamp: Double
        /// The anchor as of this update, recorded like `meshes` (points in meters in anchor space, and
        /// `worldFromAnchor` to the world frame). `nil` for `removed`: the anchor's last state is its entry before.
        public var mesh: MeshRecord?

        public init(anchorID: String, event: Event, timestamp: Double, mesh: MeshRecord?) {
            self.anchorID = anchorID
            self.event = event
            self.timestamp = timestamp
            self.mesh = mesh
        }
    }
}
