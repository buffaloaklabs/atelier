import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The correction view's geometry (decision 1190): the original fitted into the view, the crop drawn over it, and a
/// corner dragged back into the original's pixels.
struct TileCropGeometryTests {
    /// A 400 × 200 original in a 300 × 300 view: scaled by 0.75 to 300 × 150, centered 75 points down.
    private let geometry = TileCropGeometry(imageSize: (width: 400, height: 200), viewSize: (width: 300, height: 300))
    private let crop = SurfaceTile.PixelRect(x: 100, y: 40, width: 80, height: 60)

    @Test func theCropMapsToTheFittedImage() {
        let rect = geometry.viewRect(of: crop)
        #expect(rect.x == 75 && rect.y == 75 + 30)
        #expect(rect.width == 60 && rect.height == 45)
        let whole = geometry.viewRect(of: SurfaceTile.PixelRect(x: 0, y: 0, width: 400, height: 200))
        #expect(whole.x == 0 && whole.y == 75 && whole.width == 300 && whole.height == 150)
        // A tall original in a wide view is centered across.
        let tall = TileCropGeometry(imageSize: (width: 100, height: 200), viewSize: (width: 400, height: 100))
        let tallWhole = tall.viewRect(of: SurfaceTile.PixelRect(x: 0, y: 0, width: 100, height: 200))
        #expect(tallWhole.x == 175 && tallWhole.y == 0 && tallWhole.width == 50 && tallWhole.height == 100)
    }

    @Test func aCornerDragIsClampedInsideTheImage() {
        let pastTopLeft = geometry.dragging(.topLeft, of: crop, to: (x: -40, y: 10))
        #expect(pastTopLeft == SurfaceTile.PixelRect(x: 0, y: 0, width: 180, height: 100))
        let pastBottomRight = geometry.dragging(.bottomRight, of: crop, to: (x: 900, y: 900))
        #expect(pastBottomRight == SurfaceTile.PixelRect(x: 100, y: 40, width: 300, height: 160))
        let pastTopRight = geometry.dragging(.topRight, of: crop, to: (x: 900, y: -5))
        #expect(pastTopRight == SurfaceTile.PixelRect(x: 100, y: 0, width: 300, height: 100))
        let pastBottomLeft = geometry.dragging(.bottomLeft, of: crop, to: (x: -5, y: 900))
        #expect(pastBottomLeft == SurfaceTile.PixelRect(x: 0, y: 40, width: 180, height: 160))
    }

    @Test func aCropNeverShrinksBelowTheMinimum() {
        // The top-left corner dragged past the bottom-right stops `minimumSide` pixels short of it.
        let crossed = geometry.dragging(.topLeft, of: crop, to: (x: 290, y: 290))
        #expect(crossed.width == TileCropGeometry.minimumSide && crossed.height == TileCropGeometry.minimumSide)
        #expect(crossed.x + crossed.width == 180 && crossed.y + crossed.height == 100)
        let shrunk = geometry.dragging(.bottomRight, of: crop, to: (x: 0, y: 0))
        #expect(shrunk == SurfaceTile.PixelRect(x: 100, y: 40, width: 8, height: 8))
    }

    @Test func draggingTopLeftMovesOnlyThatCorner() {
        // (15, 90) in the view is pixel (20, 20): the bottom-right corner stays at (180, 100).
        let moved = geometry.dragging(.topLeft, of: crop, to: (x: 15, y: 90))
        #expect(moved == SurfaceTile.PixelRect(x: 20, y: 20, width: 160, height: 80))
        let movedRight = geometry.dragging(.topRight, of: crop, to: (x: 225, y: 90))
        #expect(movedRight == SurfaceTile.PixelRect(x: 100, y: 20, width: 200, height: 80))
    }
}
