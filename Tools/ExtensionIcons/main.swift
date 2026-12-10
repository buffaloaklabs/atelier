// Draws Send to Drawing Room's icons (decision 504): a sofa with an arrow coming down into it. The toolbar sizes are
// black on transparent, which Safari tints to match its toolbar; the extension's own icons are the glyph in white on
// the studio's light accent. Its PNGs are checked in under `Apps/AtelierMac/SendToDrawingRoom/Resources/`.
//
// Usage: swift Tools/ExtensionIcons/main.swift <folder>

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: main.swift <folder>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// The studio's light accent, `StudioPalette`'s 0x0B63E5.
let accent = CGColor(srgbRed: 0x0B / 255, green: 0x63 / 255, blue: 0xE5 / 255, alpha: 1)

/// The glyph's strokes in a 32 by 32 box, y down: a down arrow over a sofa's back, arms and seat.
func glyph(in context: CGContext) {
    let arrow = CGMutablePath()
    arrow.move(to: CGPoint(x: 16, y: 2.5))
    arrow.addLine(to: CGPoint(x: 16, y: 12.5))
    arrow.move(to: CGPoint(x: 11.5, y: 8.5))
    arrow.addLine(to: CGPoint(x: 16, y: 13))
    arrow.addLine(to: CGPoint(x: 20.5, y: 8.5))
    context.addPath(arrow)
    let sofa = CGMutablePath()
    // The back, behind the seat.
    sofa.move(to: CGPoint(x: 7.5, y: 20))
    sofa.addLine(to: CGPoint(x: 7.5, y: 17.5))
    sofa.addQuadCurve(to: CGPoint(x: 9.5, y: 15.5), control: CGPoint(x: 7.5, y: 15.5))
    sofa.addLine(to: CGPoint(x: 12.5, y: 15.5))
    sofa.move(to: CGPoint(x: 19.5, y: 15.5))
    sofa.addLine(to: CGPoint(x: 22.5, y: 15.5))
    sofa.addQuadCurve(to: CGPoint(x: 24.5, y: 17.5), control: CGPoint(x: 24.5, y: 15.5))
    sofa.addLine(to: CGPoint(x: 24.5, y: 20))
    // The arms and the seat, one outline.
    sofa.addRoundedRect(in: CGRect(x: 3.5, y: 19.5, width: 25, height: 7.5), cornerWidth: 2.5, cornerHeight: 2.5)
    sofa.move(to: CGPoint(x: 7.5, y: 23))
    sofa.addLine(to: CGPoint(x: 24.5, y: 23))
    // The legs.
    sofa.move(to: CGPoint(x: 6.5, y: 27))
    sofa.addLine(to: CGPoint(x: 6.5, y: 29.5))
    sofa.move(to: CGPoint(x: 25.5, y: 27))
    sofa.addLine(to: CGPoint(x: 25.5, y: 29.5))
    context.addPath(sofa)
    context.strokePath()
}

func write(_ name: String, size: Int, onAccent: Bool) throws {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let side = CGFloat(size)
    // y down, as the glyph is drawn.
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)
    let scale: CGFloat
    if onAccent {
        let corner = side * 0.225
        context.addPath(
            CGPath(
                roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerWidth: corner, cornerHeight: corner,
                transform: nil))
        context.setFillColor(accent)
        context.fillPath()
        // The glyph in the middle 62 percent.
        scale = side * 0.62 / 32
        context.translateBy(x: side * 0.19, y: side * 0.19)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
    } else {
        scale = side / 32
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
    }
    context.scaleBy(x: scale, y: scale)
    context.setLineWidth(2)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    glyph(in: context)
    let image = context.makeImage()!
    let url = folder.appending(path: name)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    print(url.path)
}

try write("toolbar-16.png", size: 16, onAccent: false)
try write("toolbar-32.png", size: 32, onAccent: false)
for size in [48, 96, 128, 256, 512] {
    try write("icon-\(size).png", size: size, onAccent: true)
}
