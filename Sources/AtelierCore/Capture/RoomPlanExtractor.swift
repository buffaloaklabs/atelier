import Foundation

/// Extracts a room from a RoomPlan `CapturedRoom` export.
///
/// Walls give segments directly: the center from `transform`, the direction from its local x, the length and height
/// from `dimensions`. Doors, windows and openings attach to their `parentIdentifier` wall when it has one, and to the
/// nearest wall by projection otherwise. RoomPlan's `door(isOpen:)` category says nothing about the hinge, so every
/// door's `swing` stays `nil`; an `opening` becomes a passage.
///
/// RoomPlan has no ceiling surface. Its walls run floor to ceiling, so the ceiling height is the median wall top above
/// the floor. The floor is the floor surface when there is one (iOS 17 and later) and the lowest wall bottom otherwise.
public struct RoomPlanExtractor: CaptureSource {
    public typealias Raw = RoomPlanCapture

    public static let sourceKind = CaptureProvenance.Source.roomPlan

    /// When the capture was made. `CapturedRoom` does not record it, so the caller supplies it, such as the export
    /// file's modification date.
    public var capturedAt: Date
    public var tolerances: WallLoopBuilder.Tolerances

    /// A wall whose unit local y has a smaller y component than this is warned about: RoomPlan's walls are assumed
    /// upright, with their height along local y.
    static let minimumUpness = 0.99
    /// A wall whose third dimension exceeds this is warned about: RoomPlan's wall surfaces are assumed flat.
    static let maximumThickness = 0.05

    public init(capturedAt: Date, tolerances: WallLoopBuilder.Tolerances = .standard) {
        self.capturedAt = capturedAt
        self.tolerances = tolerances
    }

    public func extract(_ capture: RoomPlanCapture, name: String) throws(CaptureError) -> ExtractedRoom {
        var log: [ExtractionLog.Entry] = []

        var walls: [(id: String, surface: SurfaceGeometry)] = []
        for (index, surface) in capture.walls.enumerated() {
            let id = surface.identifier ?? "wall-surface-\(index + 1)"
            guard let geometry = SurfaceGeometry(surface) else {
                log.append(.warning(id, "wall has a malformed transform or dimensions; discarded"))
                continue
            }
            if surface.curve != nil {
                log.append(.warning(id, "curved wall; treated as its straight chord"))
            }
            if abs(geometry.upness) < Self.minimumUpness {
                log.append(
                    .warning(
                        id,
                        String(
                            format: "wall's local y axis is not vertical (its y component is %.3f); the transform may "
                                + "not be laid out as assumed", geometry.upness), value: geometry.upness))
            }
            if geometry.thickness > Self.maximumThickness {
                log.append(
                    .warning(
                        id,
                        String(
                            format: "wall's third dimension is %.3f m, more than %.2f m; a wall surface is expected to "
                                + "be flat, so its dimensions may not be laid out as assumed", geometry.thickness,
                            Self.maximumThickness), value: geometry.thickness))
            }
            walls.append((id, geometry))
        }

        let (floorY, floorConsistent, floorSource) = chooseFloor(
            capture.floors, walls: walls.map(\.surface), log: &log)
        let wallObservations = walls.map { wall in
            WallObservation(segment: wall.surface.segment, height: wall.surface.top - floorY, sourceIDs: [wall.id])
        }

        let tops = wallObservations.map(\.height).sorted()
        let ceilingHeight = tops.isEmpty ? 0 : (tops[(tops.count - 1) / 2] + tops[tops.count / 2]) / 2
        log.append(
            .info(
                "ceiling",
                String(format: "RoomPlan has no ceiling surface; took %.3f m, the median wall height", ceilingHeight),
                value: ceilingHeight))

        var openings: [OpeningObservation] = []
        let groups: [(surfaces: [RoomPlanCapture.Surface], kind: Opening.Kind, label: String)] = [
            (capture.doors, .door, "door"), (capture.windows, .window, "window"),
            (capture.openings, .passage, "opening"),
        ]
        for group in groups {
            for (index, surface) in group.surfaces.enumerated() {
                let id = surface.identifier ?? "\(group.label)-surface-\(index + 1)"
                guard let geometry = SurfaceGeometry(surface) else {
                    log.append(.warning(id, "\(group.label) has a malformed transform or dimensions; discarded"))
                    continue
                }
                if let parent = surface.parentIdentifier, !walls.contains(where: { $0.id == parent }) {
                    log.append(
                        .warning(id, "\(group.label)'s parent wall \(parent) is not in the capture; projected instead"))
                }
                openings.append(
                    OpeningObservation(
                        kind: group.kind, center: geometry.center, width: geometry.width,
                        height: geometry.top - geometry.bottom, normal: geometry.normal, sourceID: id,
                        parentWallSourceID: surface.parentIdentifier))
            }
        }

        return try CaptureAssembly(
            name: name, source: Self.sourceKind, capturedAt: capturedAt, floorY: floorY, ceilingHeight: ceilingHeight,
            ceilingObserved: true, walls: wallObservations, openings: openings, log: log, tolerances: tolerances,
            floorConsistent: floorConsistent, floorSource: floorSource
        ).assemble()
    }

    private func chooseFloor(
        _ floors: [RoomPlanCapture.Surface],
        walls: [SurfaceGeometry],
        log: inout [ExtractionLog.Entry]
    ) -> (y: Double, consistent: Bool, source: String) {
        let geometries = floors.compactMap(SurfaceGeometry.init)
        guard let largest = geometries.max(by: { $0.area < $1.area }) else {
            let bottom = walls.map(\.bottom).min() ?? 0
            log.append(.info("floor", "no floor surface; took the floor from the lowest wall", value: bottom))
            return (bottom, true, "the bottom of the lowest wall (no floor surface was found)")
        }
        let check = CaptureAssembly.checkFloors(
            geometries.map(\.center.y), kind: "floor surfaces", chosen: "the largest")
        if let entry = check.entry { log.append(entry) }
        return (largest.center.y, check.consistent, "the largest floor surface")
    }
}

/// A RoomPlan surface's position and size in world coordinates.
private struct SurfaceGeometry {
    var center: Point3
    /// Unit horizontal direction of the surface's local x.
    var axis: Vec2
    /// Unit horizontal direction of the surface's local z.
    var normal: Vec2
    var width: Double
    var bottom: Double
    var top: Double
    var area: Double
    /// The y component of the unit local y axis: 1 for an upright surface.
    var upness: Double
    /// `dimensions[2]`, zero when absent.
    var thickness: Double

    var segment: Segment {
        let middle = Vec2(x: center.x, z: center.z)
        return Segment(a: middle - axis * (width / 2), b: middle + axis * (width / 2))
    }

    init?(_ surface: RoomPlanCapture.Surface) {
        guard let transform = Transform4(surface.transform), surface.dimensions.count >= 2,
            surface.dimensions.allSatisfy(\.isFinite)
        else { return nil }
        center = transform.translation
        axis = planPoint(transform.column(0)).normalized
        normal = planPoint(transform.column(2)).normalized
        width = surface.dimensions[0]
        let height = surface.dimensions[1]
        bottom = center.y - height / 2
        top = center.y + height / 2
        area = width * height
        let up = transform.column(1)
        upness = up.y / max(norm3(up), 1e-12)
        thickness = surface.dimensions.count >= 3 ? abs(surface.dimensions[2]) : 0
    }
}
