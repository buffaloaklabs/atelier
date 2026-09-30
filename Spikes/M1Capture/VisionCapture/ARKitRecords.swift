import ARKit
import AtelierCore
import Foundation
import simd

// Converts ARKit anchors into the `VisionCaptureBundle` mirror structs. ARKit's geometry lives in Metal buffers, so
// every point and index is copied out here.

extension simd_float4x4 {
    /// Sixteen values, column-major: `columns.0.x, columns.0.y, columns.0.z, columns.0.w, columns.1.x, …`.
    var columnMajor: [Double] {
        [columns.0, columns.1, columns.2, columns.3].flatMap {
            [Double($0.x), Double($0.y), Double($0.z), Double($0.w)]
        }
    }
}

extension GeometrySource {
    /// The source's three-component float vectors, or none when its format is something else.
    func float3Vectors() -> [SIMD3<Float>] {
        guard format == .float3, componentsPerVector == 3 else { return [] }
        let base = UnsafeRawPointer(buffer.contents()).advanced(by: offset)
        return (0..<count).map { index in
            let vector = base.advanced(by: index * stride)
            return SIMD3(
                vector.loadUnaligned(as: Float.self),
                vector.loadUnaligned(fromByteOffset: 4, as: Float.self),
                vector.loadUnaligned(fromByteOffset: 8, as: Float.self))
        }
    }

    /// The source's single-component integer values, such as per-face classifications, or `nil` for other formats.
    func integerValues() -> [Int]? {
        let base = UnsafeRawPointer(buffer.contents()).advanced(by: offset)
        func read<T: BinaryInteger>(_: T.Type) -> [Int] {
            (0..<count).map { Int(base.advanced(by: $0 * stride).loadUnaligned(as: T.self)) }
        }
        switch format {
        case .uchar: return read(UInt8.self)
        case .char: return read(Int8.self)
        case .ushort: return read(UInt16.self)
        case .short: return read(Int16.self)
        case .uint: return read(UInt32.self)
        case .int: return read(Int32.self)
        default: return nil
        }
    }
}

extension GeometryElement {
    /// Every index, three per triangle; empty unless the element holds triangles.
    func triangleIndices() -> [UInt32] {
        guard primitive == .triangle else { return [] }
        let total = count * primitive.indexCount
        let base = UnsafeRawPointer(buffer.contents())
        switch bytesPerIndex {
        case 2: return (0..<total).map { UInt32(base.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self)) }
        case 4: return (0..<total).map { base.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) }
        default: return []
        }
    }
}

extension SurfaceClassification {
    /// The case name, as the bundle records it.
    var caseName: String {
        switch self {
        case .none: "none"
        case .wall: "wall"
        case .floor: "floor"
        case .ceiling: "ceiling"
        case .table: "table"
        case .seat: "seat"
        case .window: "window"
        case .door: "door"
        case .stairs: "stairs"
        case .bed: "bed"
        case .cabinet: "cabinet"
        case .homeAppliance: "homeAppliance"
        case .tv: "tv"
        case .plant: "plant"
        @unknown default: "unknown-\(rawValue)"
        }
    }
}

extension PlaneAnchor.Alignment {
    var caseName: String {
        switch self {
        case .horizontal: "horizontal"
        case .vertical: "vertical"
        case .slanted: "slanted"
        @unknown default: "unknown"
        }
    }
}

/// What the conversion left out because it was not finite: JSON cannot hold NaN or infinity, so one bad value would
/// otherwise fail the whole export.
struct DroppedValues: Sendable, Equatable {
    /// Vertices with a coordinate that is not finite, and the triangles that used them.
    var vertices = 0
    /// Anchors whose transform, or whose plane extent, is not finite.
    var anchors = 0

    var isEmpty: Bool { vertices == 0 && anchors == 0 }

    /// A sentence for the app, or `nil` when nothing was dropped.
    var summary: String? {
        guard !isEmpty else { return nil }
        return "Left out of the export because they were not finite numbers: \(vertices) vertex(es) and "
            + "\(anchors) anchor(s)."
    }
}

/// The finite vectors as `[x, y, z]` points; each one with a non-finite coordinate is counted and left out.
private func finitePoints(_ vectors: [SIMD3<Float>], dropped: inout DroppedValues) -> [[Double]] {
    var result: [[Double]] = []
    result.reserveCapacity(vectors.count)
    for vector in vectors {
        guard vector.x.isFinite, vector.y.isFinite, vector.z.isFinite else {
            dropped.vertices += 1
            continue
        }
        result.append([Double(vector.x), Double(vector.y), Double(vector.z)])
    }
    return result
}

/// An indexed triangle mesh with every non-finite vertex left out, the indices renumbered, and each triangle that used
/// a dropped vertex (or an index out of range) removed; `kept` lists the surviving triangles' original numbers, and
/// is `nil` when every vertex was finite and nothing changed.
private func finiteMesh(
    _ vectors: [SIMD3<Float>],
    triangles indices: [UInt32],
    dropped: inout DroppedValues
) -> (vertices: [[Double]], indices: [UInt32], kept: [Int]?) {
    var newIndex = [Int?](repeating: nil, count: vectors.count)
    var vertices: [[Double]] = []
    vertices.reserveCapacity(vectors.count)
    for (index, vector) in vectors.enumerated() {
        guard vector.x.isFinite, vector.y.isFinite, vector.z.isFinite else {
            dropped.vertices += 1
            continue
        }
        newIndex[index] = vertices.count
        vertices.append([Double(vector.x), Double(vector.y), Double(vector.z)])
    }
    guard vertices.count < vectors.count else {
        return (vertices, indices, nil)
    }
    var remapped: [UInt32] = []
    var kept: [Int] = []
    for triangle in 0..<(indices.count / 3) {
        let corners = indices[(triangle * 3)..<(triangle * 3 + 3)].map { Int($0) }
        let mapped = corners.compactMap { $0 < newIndex.count ? newIndex[$0] : nil }
        guard mapped.count == 3 else { continue }
        remapped += mapped.map { UInt32($0) }
        kept.append(triangle)
    }
    return (vertices, remapped, kept)
}

extension simd_float4x4 {
    var isFinite: Bool {
        [columns.0, columns.1, columns.2, columns.3].allSatisfy { column in
            column.x.isFinite && column.y.isFinite && column.z.isFinite && column.w.isFinite
        }
    }
}

enum ARKitRecords {
    /// The classifications whose room-anchor geometry the bundle keeps: the only two `geometries(classifiedAs:)`
    /// supports (`room_tracking.h`: "Only `ar_surface_classification_wall` and `ar_surface_classification_floor` are
    /// supported"). The extractor reads `wall`.
    static let roomGeometryClassifications: [SurfaceClassification] = [.wall, .floor]

    /// The plane as a record, or `nil` (counted in `dropped`) when its transform or extent is not finite.
    static func plane(_ anchor: PlaneAnchor, dropped: inout DroppedValues) -> VisionCaptureBundle.PlaneRecord? {
        let extent = anchor.geometry.extent
        guard anchor.originFromAnchorTransform.isFinite, extent.anchorFromExtentTransform.isFinite,
            extent.width.isFinite, extent.height.isFinite
        else {
            dropped.anchors += 1
            return nil
        }
        return VisionCaptureBundle.PlaneRecord(
            id: anchor.id.uuidString,
            worldFromAnchor: anchor.originFromAnchorTransform.columnMajor,
            classification: anchor.surfaceClassification.caseName,
            alignment: anchor.alignment.caseName,
            extentWidth: Double(extent.width),
            extentHeight: Double(extent.height),
            anchorFromExtent: extent.anchorFromExtentTransform.columnMajor,
            boundaryVertices: finitePoints(anchor.geometry.meshVertices.float3Vectors(), dropped: &dropped))
    }

    /// The room anchor as a record, or `nil` (counted in `dropped`) when its transform is not finite.
    static func room(_ anchor: RoomAnchor, dropped: inout DroppedValues) -> VisionCaptureBundle.RoomAnchorRecord? {
        guard anchor.originFromAnchorTransform.isFinite else {
            dropped.anchors += 1
            return nil
        }
        var geometries: [VisionCaptureBundle.ClassifiedGeometry] = []
        for classification in roomGeometryClassifications {
            for geometry in anchor.geometries(classifiedAs: classification) {
                let mesh = finiteMesh(
                    geometry.vertices.float3Vectors(), triangles: geometry.faces.triangleIndices(), dropped: &dropped)
                geometries.append(
                    VisionCaptureBundle.ClassifiedGeometry(
                        classification: classification.caseName, vertices: mesh.vertices,
                        triangleIndices: mesh.indices))
            }
        }
        return VisionCaptureBundle.RoomAnchorRecord(
            id: anchor.id.uuidString,
            worldFromAnchor: anchor.originFromAnchorTransform.columnMajor,
            isCurrentRoom: anchor.isCurrentRoom,
            planeAnchorIDs: anchor.planeAnchorIDs.map(\.uuidString),
            meshAnchorIDs: anchor.meshAnchorIDs.map(\.uuidString),
            classifiedGeometries: geometries)
    }

    /// The mesh anchor as a record, or `nil` (counted in `dropped`) when its transform is not finite.
    static func mesh(_ anchor: MeshAnchor, dropped: inout DroppedValues) -> VisionCaptureBundle.MeshRecord? {
        mesh(MeshSnapshot(anchor), dropped: &dropped)
    }

    /// The copied mesh as a record, or `nil` (counted in `dropped`) when its transform is not finite.
    static func mesh(_ snapshot: MeshSnapshot, dropped: inout DroppedValues) -> VisionCaptureBundle.MeshRecord? {
        guard snapshot.originFromAnchor.isFinite else {
            dropped.anchors += 1
            return nil
        }
        let mesh = finiteMesh(snapshot.vertices, triangles: snapshot.triangleIndices, dropped: &dropped)
        return VisionCaptureBundle.MeshRecord(
            id: snapshot.id.uuidString,
            worldFromAnchor: snapshot.originFromAnchor.columnMajor,
            vertices: mesh.vertices,
            triangleIndices: mesh.indices,
            faceClassifications: snapshot.classifications.map { values in
                mesh.kept.map { kept in kept.compactMap { $0 < values.count ? values[$0] : nil } } ?? values
            })
    }

    /// The logged mesh update as a record, or `nil` (counted in `dropped`) when its mesh's transform is not finite.
    static func meshUpdate(_ entry: MeshLogEntry, dropped: inout DroppedValues) -> VisionCaptureBundle.MeshUpdateRecord?
    {
        var mesh: VisionCaptureBundle.MeshRecord?
        if let snapshot = entry.snapshot {
            guard let record = self.mesh(snapshot, dropped: &dropped) else { return nil }
            mesh = record
        }
        return VisionCaptureBundle.MeshUpdateRecord(
            anchorID: entry.anchorID.uuidString, event: entry.event, timestamp: entry.timestamp, mesh: mesh)
    }

    /// The pose sample as a record, or `nil` (counted in `dropped`) when its transform is not finite.
    static func pose(_ sample: PoseSample, dropped: inout DroppedValues) -> VisionCaptureBundle.DevicePoseRecord? {
        guard sample.originFromDevice.isFinite else {
            dropped.anchors += 1
            return nil
        }
        return VisionCaptureBundle.DevicePoseRecord(
            timestamp: sample.timestamp, worldFromAnchor: sample.originFromDevice.columnMajor,
            isTracked: sample.isTracked)
    }
}

/// A mesh anchor's geometry copied out of ARKit's Metal buffers, compactly, so the update log holds plain memory rather
/// than keeping ARKit's buffers alive.
struct MeshSnapshot: Sendable {
    var id: UUID
    var originFromAnchor: simd_float4x4
    var vertices: [SIMD3<Float>]
    var triangleIndices: [UInt32]
    /// One `SurfaceClassification` raw value per triangle, when classification ran.
    var classifications: [UInt8]?

    init(_ anchor: MeshAnchor) {
        id = anchor.id
        originFromAnchor = anchor.originFromAnchorTransform
        vertices = anchor.geometry.vertices.float3Vectors()
        triangleIndices = anchor.geometry.faces.triangleIndices()
        classifications = anchor.geometry.classifications?.integerValues()?.map { UInt8(clamping: $0) }
    }

    /// The memory its arrays hold, roughly.
    var bytes: Int {
        vertices.count * MemoryLayout<SIMD3<Float>>.stride + triangleIndices.count * 4 + (classifications?.count ?? 0)
    }
}

/// One entry of the capture's mesh-update log: `snapshot` is `nil` for a removal.
struct MeshLogEntry: Sendable {
    var anchorID: UUID
    var event: VisionCaptureBundle.MeshUpdateRecord.Event
    /// `AnchorUpdate.timestamp`.
    var timestamp: TimeInterval
    var snapshot: MeshSnapshot?
}

/// One `queryDeviceAnchor(atTimestamp:)` result, kept as ARKit gave it until export.
struct PoseSample: Sendable {
    /// The time queried, from `CACurrentMediaTime()`.
    var timestamp: TimeInterval
    var originFromDevice: simd_float4x4
    var isTracked: Bool
}
