#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Made-up images for `--wall-image` and `--rug-image` (decision 829), a striped wallpaper and a bordered rug drawn
    /// with Core Graphics, and for `--art-photo`, `--art-image` and the wall art listing script, a framed print drawn
    /// by `MadeUpArtwork` (decision 1200): all drawn at launch, so no screenshot or test reads an image from disk or
    /// carries a photo.
    enum SampleSurfaceImages {
        static let wallpaperSize = (width: 480, height: 480)
        static let rugSize = (width: 620, height: 440)

        /// Soft sage and cream stripes with a small diamond between them.
        static func wallpaper() -> Data {
            png(width: wallpaperSize.width, height: wallpaperSize.height) { context, width, height in
                fill(context, CGRect(x: 0, y: 0, width: width, height: height), 0xEDE6D6)
                let stripe = width / 8
                for index in stride(from: 0, to: 8, by: 2) {
                    fill(context, CGRect(x: index * stripe, y: 0, width: stripe, height: height), 0x9DAF94)
                    fill(context, CGRect(x: index * stripe + stripe / 2 - 3, y: 0, width: 6, height: height), 0x7F9477)
                }
                for column in stride(from: 1, to: 8, by: 2) {
                    for row in 0..<6 {
                        let center = CGPoint(
                            x: Double(column * stripe + stripe / 2), y: Double(row * height / 6 + height / 12))
                        diamond(context, center: center, radius: 9, color: 0xB88A5A)
                    }
                }
            }
        }

        /// A rug with a dark border, a madder field, a cream medallion and a row of small triangles along its top
        /// edge, pointing up, so a turned image shows which way it lies.
        static func rug() -> Data {
            png(width: rugSize.width, height: rugSize.height) { context, width, height in
                let whole = CGRect(x: 0, y: 0, width: width, height: height)
                fill(context, whole, 0x2E3B55)
                fill(context, whole.insetBy(dx: 26, dy: 26), 0xD9C7A3)
                fill(context, whole.insetBy(dx: 40, dy: 40), 0x9E3B2F)
                let center = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
                diamond(context, center: center, radius: 120, color: 0xE9DCC0)
                diamond(context, center: center, radius: 80, color: 0x2E3B55)
                diamond(context, center: center, radius: 36, color: 0xD9A441)
                for corner in [
                    CGPoint(x: 90, y: 90), CGPoint(x: Double(width) - 90, y: 90),
                    CGPoint(x: 90, y: Double(height) - 90), CGPoint(x: Double(width) - 90, y: Double(height) - 90),
                ] {
                    diamond(context, center: corner, radius: 22, color: 0xE9DCC0)
                }
                // The top: in Core Graphics' y-up space the top row is at the greatest y.
                for index in 0..<9 {
                    let x = 70 + Double(index) * Double(width - 140) / 8
                    let base = Double(height) - 66
                    let path = CGMutablePath()
                    path.move(to: CGPoint(x: x - 10, y: base))
                    path.addLine(to: CGPoint(x: x + 10, y: base))
                    path.addLine(to: CGPoint(x: x, y: base + 16))
                    path.closeSubpath()
                    context.addPath(path)
                    context.setFillColor(color(0xE9DCC0))
                    context.fillPath()
                }
            }
        }

        // MARK: Wall art (decision 1200)

        /// The made-up framed photo's size, and where its framed print lies in it.
        static let artPhotoSize = (width: 900, height: 1100)
        /// A portrait print framed at 26 × 38, the made-up framed page's size.
        static let artPhotoArt = SurfaceTile.PixelRect(x: 190, y: 140, width: 520, height: 760)
        static let artFrame = 22
        static let artMat = 56

        /// A made-up photo of a portrait print in a dark frame with a white mat, on a pale wall, with a soft shadow down
        /// and to its right and the light falling off a little toward the bottom right: what a product page shows of
        /// framed art, drawn by `MadeUpArtwork`.
        static func artPhoto() -> Data {
            SwatchImageCoder().png(
                MadeUpArtwork.photo(
                    size: artPhotoSize, art: artPhotoArt, frame: artFrame, mat: artMat,
                    margin: (0.93, 0.92, 0.90), shadow: 24, gradient: 0.05, noise: 0.012, seed: 1200)) ?? Data()
        }

        /// The same framed print alone, frame to frame, as Save stores a crop of `artPhoto()`.
        static func artImage() -> Data {
            SwatchImageCoder().png(
                MadeUpArtwork.photo(
                    size: (width: artPhotoArt.width, height: artPhotoArt.height),
                    art: SurfaceTile.PixelRect(x: 0, y: 0, width: artPhotoArt.width, height: artPhotoArt.height),
                    frame: artFrame, mat: artMat)) ?? Data()
        }

        // MARK: Tiled surfaces (decision 1192)

        /// The made-up swatches of the tiled-surface shots, drawn by `MadeUpSwatches`, never read from disk.
        enum Swatch: String, CaseIterable, Sendable {
            /// A half drop whose cell is 21 by 27, the made-up wallpaper page's repeat.
            case wallpaper
            /// A straight grid whose cell is 1 by 2, the made-up tile page's 12″ by 24″ face.
            case tile
            /// Six planks with the grain across the image, the made-up plank page's 5″ face.
            case planks

            /// The swatch's pixels.
            var image: SwatchImage {
                switch self {
                case .wallpaper: MadeUpSwatches.lattice(cell: (width: 84, height: 108), shear: 2, across: 6, down: 5)
                case .tile: MadeUpSwatches.lattice(cell: (width: 60, height: 120), shear: 1, across: 6, down: 3)
                case .planks:
                    MadeUpSwatches.planks(
                        widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
                        streakStrength: 0.3)
                }
            }

            /// The page's reading `--tiled-finish` proposes from, as the made-up page of the same product reads
            /// (`Fixtures/listings/pages/surface-*.page.json`).
            var reading: SurfacePageReading {
                switch self {
                case .wallpaper:
                    SurfacePageReading(
                        product: .wallpaper, repeatWidth: 21 * Length.metersPerInch,
                        repeatHeight: 27 * Length.metersPerInch, match: .halfDrop,
                        page: "https://www.example.com/wallcoverings/fernhollow-trellis")
                case .tile:
                    SurfacePageReading(
                        product: .tile, tileWidth: 12 * Length.metersPerInch,
                        tileHeight: 24 * Length.metersPerInch, page: "https://www.example.com/tile/quarry-mist-12x24")
                case .planks:
                    SurfacePageReading(
                        product: .plank, plankFaceWidth: 5 * Length.metersPerInch,
                        page: "https://www.example.com/flooring/harbor-oak-engineered")
                }
            }

            /// The finish's kind and name.
            var kind: SurfaceKind {
                switch self {
                case .wallpaper: .paint
                case .tile: .tile
                case .planks: .wood
                }
            }

            var name: String {
                switch self {
                case .wallpaper: "Made-up Fernhollow Trellis"
                case .tile: "Made-up Quarry Mist"
                case .planks: "Made-up Harbor Oak"
                }
            }
        }

        /// The swatch's PNG bytes, through the app's swatch coder.
        static func png(_ swatch: Swatch) -> Data { SwatchImageCoder().png(swatch.image) ?? Data() }

        /// A made-up room photograph for the pages' other images: a wall, a floor and a window, nothing that repeats,
        /// so the swatch is always the best candidate.
        static func roomPhoto() -> Data {
            png(width: 480, height: 320) { context, width, height in
                fill(context, CGRect(x: 0, y: 0, width: width, height: height), 0xE4DCCB)
                fill(context, CGRect(x: 0, y: 0, width: width, height: height / 3), 0xA98B68)
                fill(context, CGRect(x: 300, y: 150, width: 120, height: 140), 0xF6F3EC)
                fill(context, CGRect(x: 357, y: 150, width: 6, height: 140), 0xB8AE9C)
                fill(context, CGRect(x: 60, y: 90, width: 170, height: 70), 0x5F6E64)
            }
        }

        /// Every image the made-up surface pages name, each swatch its made-up swatch and every other image the made-up
        /// room photograph, on `images.example.com` alone. Any other address fails, so no launch reaches one.
        static let swatchAddresses: [String: Swatch?] = [
            "https://images.example.com/wallcoverings/fernhollow-trellis-swatch.jpg": .wallpaper,
            "https://images.example.com/wallcoverings/fernhollow-trellis-roll.jpg?w=1200": nil,
            "https://images.example.com/wallcoverings/fernhollow-trellis-room.jpg": nil,
            "https://images.example.com/tile/quarry-mist-laid.jpg": .tile,
            "https://images.example.com/tile/quarry-mist-face.jpg": nil,
            "https://images.example.com/tile/quarry-mist-room.jpg": nil,
            "https://images.example.com/flooring/harbor-oak-swatch.jpg": .planks,
            "https://images.example.com/flooring/harbor-oak-room.jpg": nil,
        ]

        /// A stand-in transport serving `swatchAddresses`.
        static func swatchTransport() -> StandInTransport {
            let photo = roomPhoto()
            let swatches = Dictionary(uniqueKeysWithValues: Swatch.allCases.map { ($0, png($0)) })
            return StandInTransport(
                swatchAddresses.mapValues { swatch in .body(swatch.flatMap { swatches[$0] } ?? photo) })
        }

        /// PNG bytes of a `width` × `height` sRGB image `draw` paints, in Core Graphics' y-up space.
        private static func png(width: Int, height: Int, draw: (CGContext, Int, Int) -> Void) -> Data {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return Data() }
            draw(context, width, height)
            guard let image = context.makeImage() else { return Data() }
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
            else { return Data() }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return Data() }
            return data as Data
        }

        private static func color(_ hex: Int) -> CGColor {
            CGColor(
                srgbRed: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255, alpha: 1)
        }

        private static func fill(_ context: CGContext, _ rect: CGRect, _ hex: Int) {
            context.setFillColor(color(hex))
            context.fill(rect)
        }

        private static func diamond(_ context: CGContext, center: CGPoint, radius: Double, color hex: Int) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: center.x, y: center.y + radius))
            path.addLine(to: CGPoint(x: center.x + radius, y: center.y))
            path.addLine(to: CGPoint(x: center.x, y: center.y - radius))
            path.addLine(to: CGPoint(x: center.x - radius, y: center.y))
            path.closeSubpath()
            context.addPath(path)
            context.setFillColor(color(hex))
            context.fillPath()
        }
    }
#endif
