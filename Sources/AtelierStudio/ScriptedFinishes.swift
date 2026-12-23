import AtelierCore
import Foundation

/// A design script's made-up proposed finishes (decision 1271), written in the file as a layout's are. It stands
/// outside `Designer/`, a folder whose files name no finish (decision 1266): the scripted designer hands it a layout and
/// gets one back.
public struct ScriptedFinishes: Codable, Sendable, Equatable {
    private var surfaces: RoomSurfaces

    public init(from decoder: any Decoder) throws {
        surfaces = try RoomSurfaces(from: decoder)
    }

    public func encode(to encoder: any Encoder) throws {
        try surfaces.encode(to: encoder)
    }

    /// `layout` with these finishes proposed, validated in `room`. Each is what a real designer's would be
    /// (decision 1267): a kind, a color and a name, its source `designer`, whatever the script says besides.
    public func applied(to layout: Layout, in room: Room) throws(ValidationError) -> Layout {
        func suggested(_ finish: SurfaceFinish) -> SurfaceFinish {
            SurfaceFinish(kind: finish.kind, color: finish.color, name: finish.name, source: .designer)
        }
        var layout = layout
        layout.proposedSurfaces = RoomSurfaces(
            floor: surfaces.floor.map(suggested), walls: surfaces.walls.map(suggested),
            wallFinishes: surfaces.wallFinishes.map { WallFinish(wallID: $0.wallID, finish: suggested($0.finish)) })
        return try layout.validated(in: room)
    }
}
