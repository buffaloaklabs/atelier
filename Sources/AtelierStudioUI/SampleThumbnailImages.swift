#if os(macOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Made-up product photos for Suggest…'s thumbnails under `--suggestion-script` (decision 1014): a sofa on a pale
    /// studio backdrop, drawn with Core Graphics for any address on an `example.com` host, its fabric, legs, arms and
    /// back chosen from the address, so each made-up product has its own and no launch reads an image or reaches the
    /// network. Any other host gets no image, the failure a row shows as its placeholder.
    enum SampleThumbnailImages {
        static let size = (width: 240, height: 180)

        static let fabrics = [0xC9B79C, 0x8A5A44, 0x5E6B5A, 0x3F4A5C, 0xB4553E, 0xD8CFC0, 0x6E5A7A, 0x9A8F7C]
        static let woods = [0x3B2A1E, 0x8C6A48, 0x1F1F1F]

        /// The photo for `url`, or `nil` when its host is not under `example.com`.
        static func photo(for url: URL) -> Data? {
            guard let host = url.host?.lowercased(), host == "example.com" || host.hasSuffix(".example.com")
            else { return nil }
            return sofa(seed: fnv1a(url.absoluteString))
        }

        /// A stable hash of `text`, the same on every launch, unlike `hashValue`.
        static func fnv1a(_ text: String) -> UInt64 {
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 0x100_0000_01b3
            }
            return hash
        }

        /// A sofa seen from the front, its parts picked from `seed`.
        static func sofa(seed: UInt64) -> Data? {
            let fabric = fabrics[Int(seed % UInt64(fabrics.count))]
            let wood = woods[Int((seed >> 8) % UInt64(woods.count))]
            let rolled = (seed >> 16) & 1 == 1
            let tall = (seed >> 17) & 1 == 1
            let skirted = (seed >> 18) % 4 == 0
            return png(width: size.width, height: size.height) { context, width, height in
                let w = Double(width)
                let h = Double(height)
                fill(context, CGRect(x: 0, y: 0, width: w, height: h), 0xF2EFE9)
                // A soft floor shadow under the sofa.
                context.setFillColor(color(0xDDD8CF))
                context.fillEllipse(in: CGRect(x: w * 0.12, y: h * 0.14, width: w * 0.76, height: h * 0.1))
                let left = w * 0.14
                let right = w * 0.86
                let floor = h * 0.2
                let seatBottom = skirted ? floor : floor + h * 0.08
                if !skirted {
                    for x in [left + 10, right - 16] {
                        fill(context, CGRect(x: x, y: floor, width: 6, height: seatBottom - floor + 2), wood)
                    }
                }
                let shade = darker(fabric)
                // The back, behind the seat.
                let backTop = h * (tall ? 0.78 : 0.68)
                rounded(
                    context, CGRect(x: left + 8, y: seatBottom, width: right - left - 16, height: backTop - seatBottom),
                    radius: 10, hex: shade)
                // The seat base and its cushions.
                let seatTop = seatBottom + h * 0.2
                rounded(
                    context, CGRect(x: left, y: seatBottom, width: right - left, height: h * 0.12), radius: 6,
                    hex: fabric)
                let cushionWidth = (right - left - 56) / 2
                for index in 0..<2 {
                    let x = left + 28 + Double(index) * (cushionWidth + 0)
                    rounded(
                        context,
                        CGRect(
                            x: x + 1, y: seatBottom + h * 0.1, width: cushionWidth - 2,
                            height: seatTop - seatBottom - h * 0.1 + 4),
                        radius: 6, hex: fabric)
                    rounded(
                        context,
                        CGRect(x: x + 4, y: seatTop, width: cushionWidth - 8, height: (backTop - seatTop) * 0.8),
                        radius: 8, hex: lighter(fabric))
                }
                // The arms, rolled or square.
                let armTop = seatTop + h * (rolled ? 0.1 : 0.06)
                for x in [left, right - 28] {
                    rounded(
                        context, CGRect(x: x, y: seatBottom, width: 28, height: armTop - seatBottom),
                        radius: rolled ? 13 : 4, hex: shade)
                }
            }
        }

        // MARK: Drawing

        private static func png(width: Int, height: Int, draw: (CGContext, Int, Int) -> Void) -> Data? {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            draw(context, width, height)
            guard let image = context.makeImage() else { return nil }
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    data as CFMutableData, UTType.png.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return data as Data
        }

        private static func color(_ hex: Int) -> CGColor {
            CGColor(
                srgbRed: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255, alpha: 1)
        }

        private static func scaled(_ hex: Int, by factor: Double) -> Int {
            func channel(_ shift: Int) -> Int { min(255, Int(Double((hex >> shift) & 0xFF) * factor)) }
            return (channel(16) << 16) | (channel(8) << 8) | channel(0)
        }

        private static func darker(_ hex: Int) -> Int { scaled(hex, by: 0.82) }
        private static func lighter(_ hex: Int) -> Int { scaled(hex, by: 1.08) }

        private static func fill(_ context: CGContext, _ rect: CGRect, _ hex: Int) {
            context.setFillColor(color(hex))
            context.fill(rect)
        }

        private static func rounded(_ context: CGContext, _ rect: CGRect, radius: Double, hex: Int) {
            let corner = min(radius, rect.width / 2, rect.height / 2)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil))
            context.setFillColor(color(hex))
            context.fillPath()
        }
    }
#endif
