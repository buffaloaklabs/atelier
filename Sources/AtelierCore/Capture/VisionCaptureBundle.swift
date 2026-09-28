import Foundation

/// The JSON bundle the visionOS capture app exports: plain mirrors of ARKit's room, plane and mesh anchors.
///
/// Encode and decode it with `ContractCoding`. Every transform is a `simd_float4x4` written as sixteen numbers,
/// column-major (`columns.0.x, columns.0.y, columns.0.z, columns.0.w, columns.1.x, …`). Every point is `[x, y, z]` in
/// meters in the anchor's own space, which the anchor's `worldFromAnchor` maps to the world frame. Classification and
/// alignment strings are the ARKit case names: `wall`, `floor`, `ceiling`, `door`, `window`, `table`, … and
/// `horizontal`, `vertical`, `slanted`.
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

    public init(
        schemaVersion: Int = VisionCaptureBundle.currentSchemaVersion,
        capturedAt: Date,
        deviceModel: String,
        roomAnchors: [RoomAnchorRecord],
        planes: [PlaneRecord],
        meshes: [MeshRecord]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.capturedAt = capturedAt
        self.deviceModel = deviceModel
        self.roomAnchors = roomAnchors
        self.planes = planes
        self.meshes = meshes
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
}
