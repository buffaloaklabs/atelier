import AtelierCore
import Foundation

/// Where a point of a surface samples its image: stretched over the whole surface, turned clockwise in quarter turns
/// first (decision 824), or tiled, repeated at its tile's real size (decision 1185), which the texture's `repeat` wrap
/// draws from coordinates past 0 to 1. A tile's match and crop are already in its stored unit; none is applied here.
enum SurfaceTexture {
    /// `WallFaces.coordinate`, which the headset shares (decision 840). One turn gives `(1 - v, u)`.
    static func coordinate(u: Double, v: Double, quarterTurns: Int) -> (s: Double, t: Double) {
        WallFaces.coordinate(u: u, v: v, quarterTurns: quarterTurns)
    }

    /// A tiled wall's point, `along` meters from the wall's start and `y` above the floor (decision 1185):
    /// `u = −(before + along) / width`, which grows toward the wall's start as the stretched image's does and carries
    /// on from the walls `before` meters ahead of it, and `v = (y − ceilingHeight) / height`, so a repeat's top edge
    /// sits at the room's ceiling on every wall. A turn swaps which side of the tile divides which axis, then turns
    /// the coordinates as `coordinate(u:v:quarterTurns:)` does.
    static func tiledWall(
        along: Double, y: Double, before: Double, ceilingHeight: Double, tile: SurfaceTile, quarterTurns: Int
    ) -> (s: Double, t: Double) {
        let odd = quarterTurns % 2 != 0
        let u = -(before + along) / (odd ? tile.height : tile.width)
        let v = (y - ceilingHeight) / (odd ? tile.width : tile.height)
        return coordinate(u: u, v: v, quarterTurns: quarterTurns)
    }

    /// An untiled floor's point, the image stretched over the floor's bounding box with its top toward −z, up the
    /// page: `s = (x − minX) / (maxX − minX)`, `t = (maxZ − z) / (maxZ − minZ)`, then turned.
    static func stretchedFloor(
        _ point: Vec2, bounds: (min: Vec2, max: Vec2), quarterTurns: Int
    ) -> (s: Double, t: Double) {
        let width = bounds.max.x - bounds.min.x
        let depth = bounds.max.z - bounds.min.z
        let u = width > 1e-12 ? (point.x - bounds.min.x) / width : 0
        let v = depth > 1e-12 ? (bounds.max.z - point.z) / depth : 0
        return coordinate(u: u, v: v, quarterTurns: quarterTurns)
    }

    /// A tiled floor's point: the room's x and z turned by `−directionDegrees`, so the tile's width lies along the
    /// direction, then `s = x′ / width` and `t = −z′ / height`.
    static func tiledFloor(_ point: Vec2, tile: SurfaceTile, directionDegrees: Double) -> (s: Double, t: Double) {
        let turned = point.rotated(byDegrees: -directionDegrees)
        return (turned.x / tile.width, -turned.z / tile.height)
    }
}
