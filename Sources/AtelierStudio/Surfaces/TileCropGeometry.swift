import AtelierCore
import Foundation

/// The correction view's geometry (decision 1190): the original swatch fitted into the view whole, its aspect kept and
/// centered, and the crop mapped between view points and the original's pixels, +y down in both. A corner dragged
/// moves only that corner; the crop stays inside the image and at least `minimumSide` pixels on each side.
public struct TileCropGeometry: Sendable, Equatable {
    public let imageWidth: Int
    public let imageHeight: Int
    /// View points per pixel.
    public let scale: Double
    /// Where the image's top-left corner lies in the view.
    public let originX: Double
    public let originY: Double

    /// The smallest crop side, in pixels. Changeable.
    public static let minimumSide = 8

    public enum Corner: Sendable, CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    public init(imageSize: (width: Int, height: Int), viewSize: (width: Double, height: Double)) {
        imageWidth = max(imageSize.width, 1)
        imageHeight = max(imageSize.height, 1)
        let fit = min(viewSize.width / Double(imageWidth), viewSize.height / Double(imageHeight))
        scale = fit.isFinite && fit > 0 ? fit : 1
        originX = (viewSize.width - Double(imageWidth) * scale) / 2
        originY = (viewSize.height - Double(imageHeight) * scale) / 2
    }

    /// The crop in view points.
    public func viewRect(of crop: SurfaceTile.PixelRect) -> (x: Double, y: Double, width: Double, height: Double) {
        (
            originX + Double(crop.x) * scale, originY + Double(crop.y) * scale, Double(crop.width) * scale,
            Double(crop.height) * scale
        )
    }

    /// A corner of the crop in view points.
    public func point(of corner: Corner, of crop: SurfaceTile.PixelRect) -> (x: Double, y: Double) {
        let rect = viewRect(of: crop)
        switch corner {
        case .topLeft: return (rect.x, rect.y)
        case .topRight: return (rect.x + rect.width, rect.y)
        case .bottomLeft: return (rect.x, rect.y + rect.height)
        case .bottomRight: return (rect.x + rect.width, rect.y + rect.height)
        }
    }

    /// A point in the original's pixels, from view points, rounded to the nearest pixel edge and clamped to the image.
    public func pixel(at point: (x: Double, y: Double)) -> (x: Int, y: Int) {
        func clamped(_ value: Double, _ limit: Int) -> Int {
            guard value.isFinite else { return 0 }
            return Int(min(max(value.rounded(), 0), Double(limit)))
        }
        return (clamped((point.x - originX) / scale, imageWidth), clamped((point.y - originY) / scale, imageHeight))
    }

    /// The crop with `corner` dragged to `point` (view points), clamped inside the image, at least `minimumSide`
    /// pixels on each side; the opposite corner stays where it was.
    public func dragging(
        _ corner: Corner, of crop: SurfaceTile.PixelRect, to point: (x: Double, y: Double)
    ) -> SurfaceTile.PixelRect {
        moving(corner, of: crop, to: pixel(at: point))
    }

    /// The crop with `corner` moved by whole pixels, within the same limits: what the keys do (decision 1707).
    public func nudging(
        _ corner: Corner, of crop: SurfaceTile.PixelRect, dx: Int, dy: Int
    ) -> SurfaceTile.PixelRect {
        let from = Self.pixel(of: corner, of: crop)
        return moving(corner, of: crop, to: (from.x + dx, from.y + dy))
    }

    /// Where a corner of the crop lies, in the original's pixels.
    public static func pixel(of corner: Corner, of crop: SurfaceTile.PixelRect) -> (x: Int, y: Int) {
        (
            corner == .topLeft || corner == .bottomLeft ? crop.x : crop.x + crop.width,
            corner == .topLeft || corner == .topRight ? crop.y : crop.y + crop.height
        )
    }

    private func moving(
        _ corner: Corner, of crop: SurfaceTile.PixelRect, to target: (x: Int, y: Int)
    ) -> SurfaceTile.PixelRect {
        let minimum = Self.minimumSide
        var left = crop.x
        var top = crop.y
        var right = crop.x + crop.width
        var bottom = crop.y + crop.height
        switch corner {
        case .topLeft, .bottomLeft: left = max(0, min(target.x, right - minimum))
        case .topRight, .bottomRight: right = min(imageWidth, max(target.x, left + minimum))
        }
        switch corner {
        case .topLeft, .topRight: top = max(0, min(target.y, bottom - minimum))
        case .bottomLeft, .bottomRight: bottom = min(imageHeight, max(target.y, top + minimum))
        }
        return SurfaceTile.PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// A plank seam drawn over the original (decision 1190): the seam at `position` across the grain, measured where it
    /// crosses the swatch's middle, as a line from one edge of the original to the other in its pixels, tilted by the
    /// plank's slope as `TileBuilder` straightens it.
    public static func seamLine(
        _ position: Double, plank: SurfaceTile.Plank, imageSize: (width: Int, height: Int)
    ) -> (start: (x: Double, y: Double), end: (x: Double, y: Double)) {
        let slope = plank.slope ?? 0
        if plank.grainVertical {
            // The grain runs down the original: the seam is nearly vertical, turned back from the quarter turn.
            let length = Double(imageSize.height)
            let drift = length / 2 * slope
            return ((position + drift, 0), (position - drift, length))
        }
        let length = Double(imageSize.width)
        let drift = length / 2 * slope
        return ((0, position - drift), (length, position + drift))
    }
}
