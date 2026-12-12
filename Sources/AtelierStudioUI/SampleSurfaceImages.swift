#if os(macOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Made-up images for `--wall-image` and `--rug-image` (decision 829): a striped wallpaper and a bordered rug,
    /// drawn with Core Graphics at launch, so no screenshot or test reads an image from disk or carries a photo.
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
