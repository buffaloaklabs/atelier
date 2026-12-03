import AtelierCore
import Foundation

/// Fits a scene into a view, centered, with zoom (1 = fit) and a pan in view points.
///
/// At zoom 1 the whole scene fits the view with its aspect kept and is centered; a zoom scales about the view's center,
/// and the pan then shifts the drawing by view points. `viewPoint` and `scenePoint` are each other's inverse, so a
/// click maps to scene units and, through `PlanFrame.roomPoint`, to room meters.
public struct PlanViewport: Sendable, Equatable {
    public var sceneSize: PlanScene.Size
    public var viewWidth: Double
    public var viewHeight: Double
    public var zoom: Double
    public var panX: Double
    public var panY: Double

    public init(
        sceneSize: PlanScene.Size, viewWidth: Double, viewHeight: Double, zoom: Double = 1, panX: Double = 0,
        panY: Double = 0
    ) {
        self.sceneSize = sceneSize
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
        self.zoom = zoom
        self.panX = panX
        self.panY = panY
    }

    /// View points per scene unit; 0 when the scene or the view is empty.
    public var scale: Double {
        guard sceneSize.width > 0, sceneSize.height > 0, viewWidth > 0, viewHeight > 0, zoom > 0 else { return 0 }
        return min(viewWidth / sceneSize.width, viewHeight / sceneSize.height) * zoom
    }

    /// Where the scene's (0, 0) is drawn.
    var offsetX: Double { (viewWidth - sceneSize.width * scale) / 2 + panX }
    var offsetY: Double { (viewHeight - sceneSize.height * scale) / 2 + panY }

    public func viewPoint(_ point: PlanScene.Point) -> (x: Double, y: Double) {
        (x: point.x * scale + offsetX, y: point.y * scale + offsetY)
    }

    /// The scene point drawn at a view point; the scene's origin when the viewport has no scale.
    public func scenePoint(x: Double, y: Double) -> PlanScene.Point {
        let scale = scale
        guard scale > 0 else { return PlanScene.Point(x: 0, y: 0) }
        return PlanScene.Point(x: (x - offsetX) / scale, y: (y - offsetY) / scale)
    }
}
