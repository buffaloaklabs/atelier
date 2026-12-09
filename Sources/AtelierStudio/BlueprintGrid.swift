import AtelierCore
import Foundation

/// The blueprint grid at one scale (decision 411): whether dots and pluses are drawn, the 4 ft tile in points, and
/// where a tile's corner falls, from the room's origin. Marks keep their size on screen; the canvas fills the pane
/// with the tile as a tiled image, so a frame costs one fill.
public struct BlueprintGrid: Sendable, Equatable {
    public static let foot = 0.3048
    /// Points between dots, else no dots.
    public static let minimumDotSpacing = 12.0
    /// Points between pluses, else no grid at all.
    public static let minimumPlusSpacing = 24.0
    public static let dotDiameter = 1.8
    public static let plusArm = 5.0
    public static let plusLineWidth = 1.2

    public enum Marks: String, Sendable, Equatable {
        case dotsAndPluses
        case plusesOnly
        case none
    }

    /// What is drawn at this scale.
    public let marks: Marks
    /// 4 ft in points.
    public let tileSize: Double
    /// The origin modulo the tile: a tile corner falls here, in view points.
    public let phase: PlanScene.Point
    /// Within one tile, a dot every foot: 16, or none without dots.
    public let dotCenters: [PlanScene.Point]
    /// Within one tile, the plus: (0, 0), the tile's corner.
    public let plusCenter = PlanScene.Point(x: 0, y: 0)

    /// `origin`: the view point of the room's (0, 0); `pointsPerMeter`: the viewport's scale times the frame's.
    public init(origin: PlanScene.Point, pointsPerMeter: Double) {
        let foot = BlueprintGrid.foot * pointsPerMeter
        tileSize = 4 * foot
        if foot >= BlueprintGrid.minimumDotSpacing {
            marks = .dotsAndPluses
        } else if tileSize >= BlueprintGrid.minimumPlusSpacing {
            marks = .plusesOnly
        } else {
            marks = .none
        }
        let size = tileSize
        let wrap = { (value: Double) -> Double in
            guard size > 0 else { return 0 }
            let remainder = value.truncatingRemainder(dividingBy: size)
            return remainder < 0 ? remainder + size : remainder
        }
        phase = PlanScene.Point(x: wrap(origin.x), y: wrap(origin.y))
        if marks == .dotsAndPluses {
            dotCenters = (0..<4).flatMap { row in
                (0..<4).map { column in PlanScene.Point(x: Double(column) * foot, y: Double(row) * foot) }
            }
        } else {
            dotCenters = []
        }
    }

    /// The key the canvas caches the tile image under, with the theme's colors and the backing scale: the tile size
    /// to 0.25 pt and the marks. A pan changes only the phase, so it keeps the key.
    public var tileKey: String {
        let quarter = (tileSize * 4).rounded() / 4
        return "\(quarter)|\(marks.rawValue)"
    }
}
