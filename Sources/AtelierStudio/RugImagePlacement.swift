import AtelierCore
import Foundation

/// Where a rug's image lies on the plan (decision 828). Unturned, the image's top runs along the rug's back (its local
/// −z edge) and its left along the rug's left (local −x), so on a rug at yaw 0 it reads as it would standing at the
/// rug's front looking down; each quarter turn turns it clockwise on the rug, as the export turns it (decision 824).
/// The image is stretched to the rug's rectangle, as it is in the export.
public enum RugImagePlacement {
    /// The scene points where the unturned image's top-left, top-right and bottom-left corners land: three corners
    /// fix the affine map that draws the image over the rug.
    public static func corners(
        of item: PlacedItem, quarterTurns: Int, in frame: PlanFrame
    ) -> (topLeft: PlanScene.Point, topRight: PlanScene.Point, bottomLeft: PlanScene.Point) {
        let halfWidth = item.size.width / 2
        let halfDepth = item.size.depth / 2
        // The rug's corners in clockwise order on the page at yaw 0: back-left, back-right, front-right, front-left.
        let local = [
            Vec2(x: -halfWidth, z: -halfDepth), Vec2(x: halfWidth, z: -halfDepth), Vec2(x: halfWidth, z: halfDepth),
            Vec2(x: -halfWidth, z: halfDepth),
        ]
        let corners = local.map { frame.scenePoint(item.position + $0.rotated(byDegrees: item.yawDegrees)) }
        let turns = ((quarterTurns % 4) + 4) % 4
        return (corners[turns], corners[(turns + 1) % 4], corners[(turns + 3) % 4])
    }
}
