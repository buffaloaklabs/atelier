import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PlanBox: Sendable {
    var label: String
    var rect: Rect
}

/// Renders a plain top-down plan with north at the top: walls, a door gap with its swing arc,
/// and labeled boxes. Deliberately bare (no compass, no wall names) so the case measures reading.
func renderPlan(roomWidth: Double, roomDepth: Double, door: Door, boxes: [PlanBox]) -> CGImage? {
    let scale = 100.0, margin = 50.0
    let width = Int(roomWidth * scale + 2 * margin), height = Int(roomDepth * scale + 2 * margin)
    guard
        let ctx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    // CoreGraphics' origin is bottom-left, so room z maps straight to image y and north is up.
    func point(_ x: Double, _ z: Double) -> CGPoint { CGPoint(x: margin + x * scale, y: margin + z * scale) }

    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
    ctx.setLineCap(.square)

    let corners: [Wall: (CGPoint, CGPoint)] = [
        .south: (point(0, 0), point(roomWidth, 0)),
        .east: (point(roomWidth, 0), point(roomWidth, roomDepth)),
        .north: (point(0, roomDepth), point(roomWidth, roomDepth)),
        .west: (point(0, 0), point(0, roomDepth)),
    ]
    ctx.setLineWidth(8)
    for wall in Wall.allCases {
        let (a, b) = corners[wall]!
        guard wall == door.wall else {
            ctx.strokeLineSegments(between: [a, b])
            continue
        }
        // Split the wall around the door opening.
        let gapStart = door.start, gapEnd = door.start + door.width
        let (p1, p2): (CGPoint, CGPoint) =
            wall.isNorthSouth
            ? (point(gapStart, wall == .south ? 0 : roomDepth), point(gapEnd, wall == .south ? 0 : roomDepth))
            : (point(wall == .west ? 0 : roomWidth, gapStart), point(wall == .west ? 0 : roomWidth, gapEnd))
        ctx.strokeLineSegments(between: [a, p1, p2, b])
    }

    // Door leaf and swing arc, hinged at the opening's start, swinging into the room.
    ctx.setLineWidth(2)
    let hinge: CGPoint, closedAngle: Double, inward: Double
    switch door.wall {
    case .south: (hinge, closedAngle, inward) = (point(door.start, 0), 0, .pi / 2)
    case .north: (hinge, closedAngle, inward) = (point(door.start, roomDepth), 0, -.pi / 2)
    case .west: (hinge, closedAngle, inward) = (point(0, door.start), .pi / 2, 0)
    case .east: (hinge, closedAngle, inward) = (point(roomWidth, door.start), .pi / 2, .pi)
    }
    let radius = door.width * scale
    ctx.strokeLineSegments(between: [hinge, CGPoint(x: hinge.x + radius * cos(inward), y: hinge.y + radius * sin(inward))])
    ctx.addArc(center: hinge, radius: radius, startAngle: closedAngle, endAngle: inward, clockwise: inward < closedAngle)
    ctx.strokePath()

    ctx.setLineWidth(3)
    for box in boxes {
        let origin = point(box.rect.minX, box.rect.minZ)
        let frame = CGRect(
            x: origin.x, y: origin.y, width: (box.rect.maxX - box.rect.minX) * scale,
            height: (box.rect.maxZ - box.rect.minZ) * scale)
        ctx.stroke(frame)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 22, nil)
        let text = NSAttributedString(
            string: box.label, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(text)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        ctx.textPosition = CGPoint(x: frame.midX - bounds.width / 2, y: frame.midY - bounds.height / 2)
        CTLineDraw(line, ctx)
    }
    return ctx.makeImage()
}

func pngData(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}
