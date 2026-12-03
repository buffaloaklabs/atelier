import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct PlanViewportTests {
    @Test func fitsAWideSceneCentered() {
        let viewport = PlanViewport(
            sceneSize: PlanScene.Size(width: 1000, height: 500), viewWidth: 500, viewHeight: 500)
        #expect(viewport.scale == 0.5)
        let origin = viewport.viewPoint(PlanScene.Point(x: 0, y: 0))
        #expect(origin.x == 0 && origin.y == 125)
        let corner = viewport.viewPoint(PlanScene.Point(x: 1000, y: 500))
        #expect(corner.x == 500 && corner.y == 375)
    }

    @Test func zoomScalesAboutTheViewsCenter() {
        let viewport = PlanViewport(
            sceneSize: PlanScene.Size(width: 1000, height: 500), viewWidth: 500, viewHeight: 500, zoom: 2)
        #expect(viewport.scale == 1)
        let center = viewport.viewPoint(PlanScene.Point(x: 500, y: 250))
        #expect(center.x == 250 && center.y == 250)
    }

    @Test func scenePointUndoesViewPointWithZoomAndPan() {
        let viewport = PlanViewport(
            sceneSize: PlanScene.Size(width: 812, height: 633), viewWidth: 640, viewHeight: 480, zoom: 2, panX: -37,
            panY: 12.5)
        for point in [PlanScene.Point(x: 0, y: 0), PlanScene.Point(x: 812, y: 633), PlanScene.Point(x: 101.5, y: 377)] {
            let view = viewport.viewPoint(point)
            let back = viewport.scenePoint(x: view.x, y: view.y)
            #expect(abs(back.x - point.x) < 1e-9 && abs(back.y - point.y) < 1e-9, "\(point) came back as \(back)")
        }
    }

    @Test func anEmptySceneOrViewHasNoScale() {
        let empty = PlanViewport(sceneSize: PlanScene.Size(width: 0, height: 0), viewWidth: 500, viewHeight: 500)
        #expect(empty.scale == 0)
        let back = empty.scenePoint(x: 10, y: 10)
        #expect(back.x.isFinite && back.y.isFinite)
    }
}
