#if os(macOS)
    import AppKit
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The made-up files `--listing-script` hands out (decision 451): the made-up chair as a USDZ, a photo of a
    /// product alone on white and a room scene, drawn at launch so none is in the repo.
    enum ListingScriptAssets {
        static func write(into folder: URL) throws -> ScriptedListingServices.Assets {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let model = folder.appending(path: "made-up-chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: model)
            // A generation's model faces +x, as Tripo's do.
            let generated = folder.appending(path: "made-up-generated-chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, turnedBy: 90, to: generated)
            let product = folder.appending(path: "product.png")
            try png(width: 900, height: 900, to: product) { size in
                NSColor.white.setFill()
                NSRect(origin: .zero, size: size).fill()
                NSColor(srgbRed: 0.55, green: 0.42, blue: 0.3, alpha: 1).setFill()
                NSBezierPath(roundedRect: NSRect(x: 250, y: 260, width: 400, height: 170), xRadius: 18, yRadius: 18)
                    .fill()
                NSBezierPath(roundedRect: NSRect(x: 270, y: 430, width: 360, height: 230), xRadius: 18, yRadius: 18)
                    .fill()
                NSColor(srgbRed: 0.3, green: 0.22, blue: 0.16, alpha: 1).setFill()
                for x in [275.0, 605.0] { NSRect(x: x, y: 150, width: 20, height: 115).fill() }
            }
            let room = folder.appending(path: "room.png")
            try png(width: 1200, height: 800, to: room) { size in
                let bands: [(CGFloat, CGFloat, CGFloat)] = [(0.85, 0.8, 0.72), (0.62, 0.5, 0.4), (0.4, 0.45, 0.42)]
                for (index, band) in bands.enumerated() {
                    NSColor(srgbRed: band.0, green: band.1, blue: band.2, alpha: 1).setFill()
                    NSRect(x: 0, y: CGFloat(index) * size.height / 3, width: size.width, height: size.height / 3).fill()
                }
            }
            // A made-up swatch: a two-tone oatmeal weave.
            let swatch = folder.appending(path: "swatch.png")
            try png(width: 240, height: 240, to: swatch) { size in
                NSColor(srgbRed: 0.84, green: 0.78, blue: 0.66, alpha: 1).setFill()
                NSRect(origin: .zero, size: size).fill()
                NSColor(srgbRed: 0.74, green: 0.68, blue: 0.56, alpha: 1).setFill()
                for step in stride(from: 0.0, to: size.width, by: 12) {
                    NSRect(x: step, y: 0, width: 4, height: size.height).fill()
                    NSRect(x: 0, y: step + 6, width: size.width, height: 3).fill()
                }
            }
            // A made-up retexture: the chair in a warmer oatmeal and a lighter wood than the Mac's stand-in finish,
            // so the comparison's two pictures differ (decision 568).
            let retextured = folder.appending(path: "made-up-retextured-chair.usdz")
            try SyntheticPieceModel.write(
                SyntheticPieceModel.chair.map { box in
                    var box = box
                    box.color =
                        box.color == SyntheticPieceModel.chairFabric ? SIMD3(0.76, 0.66, 0.52) : SIMD3(0.42, 0.27, 0.15)
                    return box
                }, to: retextured)
            return ScriptedListingServices.Assets(
                model: model, generatedModel: generated, productPhoto: product, roomPhoto: room, swatch: swatch,
                paint: { source, parts, target in
                    try SyntheticPieceModel.tint(
                        modelAt: source, fabric: parts.contains(.upholstery), wood: parts.contains(.legs), to: target)
                }, retexturedModel: retextured)
        }

        private static func png(width: Int, height: Int, to url: URL, draw: (NSSize) -> Void) throws {
            guard
                let bitmap = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: bitmap)
            else { throw CocoaError(.fileWriteUnknown) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            draw(NSSize(width: width, height: height))
            NSGraphicsContext.restoreGraphicsState()
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url)
        }
    }
#endif
