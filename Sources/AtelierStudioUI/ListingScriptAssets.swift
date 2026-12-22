#if os(macOS)
    import AppKit
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The made-up files `--listing-script` hands out (decision 451): the made-up chair as a USDZ, a photo of a
    /// product alone on white, a room scene, a framed print on a wall (decision 1200) and a photo of several things
    /// with its cut-out (decision 1336), drawn at launch so none is in the repo.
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
            var assets = ScriptedListingServices.Assets(
                model: model, generatedModel: generated, productPhoto: product, roomPhoto: room, swatch: swatch,
                paint: { source, parts, target in
                    try SyntheticPieceModel.tint(
                        modelAt: source, fabric: parts.contains(.upholstery), wood: parts.contains(.legs), to: target)
                }, retexturedModel: retextured)
            assets.textured = try textured(into: folder, swatch: swatch)
            // A made-up framed print on a wall, for a wall art page's photo (decision 1200).
            let art = folder.appending(path: "framed-print.png")
            try SampleSurfaceImages.artPhoto().write(to: art)
            assets.artPhoto = art
            assets.busy = try busy(into: folder)
            return assets
        }

        /// A made-up photo with a chair, a plant and a side table on white, the chair cut out of it with the margin a
        /// real cut-out has, and the photo edited to the chair alone (decisions 1336 and 1339). The three shapes fill the boxes
        /// `listing-script-offer-busy.json` gives as its parts, which `theBusyPhotoMatchesItsScript` holds.
        private static func busy(into folder: URL) throws -> ScriptedListingServices.Assets.Busy {
            let photo = folder.appending(path: "busy.png")
            try png(width: 1200, height: 1200, to: photo) { size in
                NSColor.white.setFill()
                NSRect(origin: .zero, size: size).fill()
                busyPlant(in: NSRect(x: 84, y: 240, width: 192, height: 540))
                busyChair(in: NSRect(x: 336, y: 240, width: 480, height: 600))
                busyTable(in: NSRect(x: 864, y: 240, width: 240, height: 300))
            }
            let cutOut = folder.appending(path: "busy-cut-out.png")
            try png(width: 576, height: 696, to: cutOut) { size in
                NSColor.white.setFill()
                NSRect(origin: .zero, size: size).fill()
                busyChair(in: NSRect(x: 48, y: 48, width: 480, height: 600))
            }
            // The whole photo drawn again with the chair alone, as an edit returns it (decision 1339).
            let edited = folder.appending(path: "busy-edited.png")
            try png(width: 1200, height: 1200, to: edited) { size in
                NSColor.white.setFill()
                NSRect(origin: .zero, size: size).fill()
                busyChair(in: NSRect(x: 360, y: 300, width: 480, height: 600))
            }
            return .init(photo: photo, cutOut: cutOut, edited: edited)
        }

        /// A rounded shape in the frame's own coordinates, from its bottom left corner.
        private static func block(
            _ frame: NSRect, _ x: Double, _ y: Double, _ width: Double, _ height: Double, radius: Double = 0
        ) {
            NSBezierPath(
                roundedRect: NSRect(x: frame.minX + x, y: frame.minY + y, width: width, height: height),
                xRadius: radius, yRadius: radius
            ).fill()
        }

        /// A lounge chair seen from the front, 480 by 600: four legs' worth of wood, a back, two arms and a cushion.
        private static func busyChair(in frame: NSRect) {
            NSColor(srgbRed: 0.42, green: 0.28, blue: 0.18, alpha: 1).setFill()
            for x in [40.0, 416.0] { block(frame, x, 0, 24, 130) }
            NSColor(srgbRed: 0.24, green: 0.4, blue: 0.44, alpha: 1).setFill()
            block(frame, 50, 200, 380, 400, radius: 48)
            NSColor(srgbRed: 0.19, green: 0.33, blue: 0.37, alpha: 1).setFill()
            block(frame, 0, 120, 480, 110, radius: 24)
            for x in [0.0, 400.0] { block(frame, x, 120, 80, 260, radius: 30) }
            NSColor(srgbRed: 0.33, green: 0.51, blue: 0.55, alpha: 1).setFill()
            block(frame, 80, 210, 320, 90, radius: 24)
        }

        /// A side table, 240 by 300.
        private static func busyTable(in frame: NSRect) {
            NSColor(srgbRed: 0.72, green: 0.53, blue: 0.34, alpha: 1).setFill()
            block(frame, 0, 272, 240, 28, radius: 8)
            for x in [24.0, 198.0] { block(frame, x, 0, 18, 276) }
            block(frame, 30, 90, 180, 14)
        }

        /// A potted plant, 192 by 540.
        private static func busyPlant(in frame: NSRect) {
            NSColor(srgbRed: 0.36, green: 0.55, blue: 0.33, alpha: 1).setFill()
            block(frame, 90, 150, 12, 300)
            for leaf in [
                NSRect(x: 56, y: 340, width: 80, height: 200), NSRect(x: 0, y: 280, width: 92, height: 150),
                NSRect(x: 100, y: 250, width: 92, height: 150),
            ] {
                NSBezierPath(ovalIn: leaf.offsetBy(dx: frame.minX, dy: frame.minY)).fill()
            }
            NSColor(srgbRed: 0.76, green: 0.44, blue: 0.32, alpha: 1).setFill()
            block(frame, 30, 0, 132, 160, radius: 12)
        }

        /// A made-up photo the owner took (decision 1280): the chair on a wood floor against a pale wall, as a phone
        /// photo in a room would show it, so it reads as neither the page's clean photo nor its room scene.
        static func ownPhoto(into folder: URL) throws -> URL {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let photo = folder.appending(path: "my-chair.png")
            try png(width: 900, height: 1200, to: photo) { size in
                NSColor(srgbRed: 0.93, green: 0.9, blue: 0.84, alpha: 1).setFill()
                NSRect(origin: .zero, size: size).fill()
                NSColor(srgbRed: 0.6, green: 0.45, blue: 0.32, alpha: 1).setFill()
                NSRect(x: 0, y: 0, width: size.width, height: 380).fill()
                NSColor(srgbRed: 0.36, green: 0.48, blue: 0.44, alpha: 1).setFill()
                NSBezierPath(roundedRect: NSRect(x: 220, y: 420, width: 460, height: 190), xRadius: 20, yRadius: 20)
                    .fill()
                NSBezierPath(roundedRect: NSRect(x: 240, y: 610, width: 420, height: 270), xRadius: 20, yRadius: 20)
                    .fill()
                NSColor(srgbRed: 0.24, green: 0.17, blue: 0.12, alpha: 1).setFill()
                for x in [250.0, 630.0] { NSRect(x: x, y: 290, width: 22, height: 135).fill() }
            }
            return photo
        }

        /// The chair textured, its materials naming their textures as a generated model's do (decision 680): a bold
        /// blue basket weave and a mid wood grain; finished, the page's oatmeal swatch and a dark grain; retextured, a
        /// rust herringbone and a light grain. The stand-in finisher's paint writes the chair again with the finished
        /// textures, a screenshot's stand-in for a bake.
        private static func textured(into folder: URL, swatch: URL) throws -> ScriptedListingServices.Assets.Textured {
            let weave = folder.appending(path: "texture-weave.png")
            try png(width: 256, height: 256, to: weave) { size in
                basketWeave(
                    size, base: NSColor(srgbRed: 0.32, green: 0.47, blue: 0.56, alpha: 1),
                    line: NSColor(srgbRed: 0.18, green: 0.3, blue: 0.38, alpha: 1))
            }
            let rust = folder.appending(path: "texture-rust.png")
            try png(width: 256, height: 256, to: rust) { size in
                basketWeave(
                    size, base: NSColor(srgbRed: 0.72, green: 0.45, blue: 0.3, alpha: 1),
                    line: NSColor(srgbRed: 0.52, green: 0.3, blue: 0.2, alpha: 1))
            }
            func grain(_ name: String, _ base: NSColor, _ streak: NSColor) throws -> URL {
                let url = folder.appending(path: name)
                try png(width: 128, height: 256, to: url) { size in
                    base.setFill()
                    NSRect(origin: .zero, size: size).fill()
                    streak.setStroke()
                    for x in stride(from: 6.0, to: size.width, by: 14) {
                        let path = NSBezierPath()
                        path.lineWidth = 3
                        path.move(to: NSPoint(x: x, y: 0))
                        path.curve(
                            to: NSPoint(x: x + 4, y: size.height), controlPoint1: NSPoint(x: x + 9, y: size.height / 3),
                            controlPoint2: NSPoint(x: x - 7, y: size.height * 2 / 3))
                        path.stroke()
                    }
                }
                return url
            }
            let wood = try grain(
                "texture-wood.png", NSColor(srgbRed: 0.55, green: 0.38, blue: 0.24, alpha: 1),
                NSColor(srgbRed: 0.4, green: 0.26, blue: 0.15, alpha: 1))
            let walnut = try grain(
                "texture-walnut.png", NSColor(srgbRed: 0.3, green: 0.19, blue: 0.11, alpha: 1),
                NSColor(srgbRed: 0.18, green: 0.11, blue: 0.06, alpha: 1))
            let light = try grain(
                "texture-light-wood.png", NSColor(srgbRed: 0.78, green: 0.62, blue: 0.44, alpha: 1),
                NSColor(srgbRed: 0.64, green: 0.48, blue: 0.32, alpha: 1))
            @Sendable func chair(fabric: URL, wood: URL, turnedBy yaw: Double, to url: URL) throws {
                try SyntheticPieceModel.write(
                    SyntheticPieceModel.chair.map { box in
                        var box = box
                        box.texture = box.color == SyntheticPieceModel.chairFabric ? fabric : wood
                        return box
                    }, turnedBy: yaw, textureOnMaterial: true, to: url)
            }
            let model = folder.appending(path: "made-up-textured-chair.usdz")
            try chair(fabric: weave, wood: wood, turnedBy: 0, to: model)
            // A generation's model faces +x, as Tripo's do.
            let generated = folder.appending(path: "made-up-generated-textured-chair.usdz")
            try chair(fabric: weave, wood: wood, turnedBy: 90, to: generated)
            let retextured = folder.appending(path: "made-up-retextured-textured-chair.usdz")
            try chair(fabric: rust, wood: light, turnedBy: 90, to: retextured)
            return ScriptedListingServices.Assets.Textured(
                model: model, generatedModel: generated, retexturedModel: retextured,
                paint: { source, parts, target in
                    // The source's turn is kept: a page's model faces +z, a generation's +x, and the chair is deeper
                    // (0.65 m) than wide (0.6 m), so a generation's is wider along x.
                    let bounds = try PieceModelCheck.shape(modelAt: source).footprint.bounds(turnedBy: 0)
                    let facesX = bounds.max.x - bounds.min.x > bounds.max.z - bounds.min.z
                    try chair(
                        fabric: parts.contains(.upholstery) ? swatch : weave,
                        wood: parts.contains(.legs) ? walnut : wood,
                        turnedBy: facesX ? 90 : 0, to: target)
                })
        }

        /// A basket weave of 32-pixel blocks, alternately striped across and down, so a face of the model shows it.
        private static func basketWeave(_ size: NSSize, base: NSColor, line: NSColor) {
            base.setFill()
            NSRect(origin: .zero, size: size).fill()
            line.setFill()
            let block = 32.0
            for row in 0..<Int(size.height / block) {
                for column in 0..<Int(size.width / block) {
                    let origin = NSPoint(x: Double(column) * block, y: Double(row) * block)
                    for stripe in 0..<4 {
                        let offset = Double(stripe) * 8 + 2
                        let rect =
                            (row + column).isMultiple(of: 2)
                            ? NSRect(x: origin.x, y: origin.y + offset, width: block, height: 4)
                            : NSRect(x: origin.x + offset, y: origin.y, width: 4, height: block)
                        rect.fill()
                    }
                }
            }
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
