#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    @testable import AtelierListing

    /// `PhotoSampler` over made-up PNGs drawn with CoreGraphics (decision 445).
    struct PhotoSamplerTests {
        private func draw(_ name: String, in folder: URL, _ paint: (CGContext) -> Void) throws -> URL {
            let side = 800
            let context = try #require(
                CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            paint(context)
            let url = folder.appending(path: name)
            let image = try #require(context.makeImage())
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, image, nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        @Test func readsWhitenessAndCoverage() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let product = try draw("product.png", in: folder) { context in
                context.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1))
                context.fill(CGRect(x: 200, y: 200, width: 400, height: 400))
            }
            let room = try draw("room.png", in: folder) { context in
                let colors: [(CGFloat, CGFloat, CGFloat)] = [
                    (0.6, 0.4, 0.3), (0.3, 0.5, 0.4), (0.8, 0.7, 0.5), (0.2, 0.2, 0.3),
                ]
                for (index, color) in colors.enumerated() {
                    context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
                    context.fill(CGRect(x: 0, y: index * 200, width: 800, height: 200))
                }
            }
            let text = try draw("text.png", in: folder) { context in
                context.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
                for line in 0..<3 { context.fill(CGRect(x: 80, y: 106 + line * 200, width: 640, height: 2)) }
            }
            let productStats = try PhotoSampler.stats(of: product)
            #expect(productStats.borderWhiteness > 0.95)
            #expect(abs(productStats.coverage - 0.25) < 0.05)
            #expect(productStats.pixelWidth == 800 && productStats.pixelHeight == 800)
            #expect(try PhotoSampler.stats(of: room).borderWhiteness < 0.5)
            #expect(try PhotoSampler.stats(of: text).coverage < 0.08)
        }

        @Test func unreadableFileThrows() throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appending(path: "photo.png")
            try Data("made-up text".utf8).write(to: url)
            #expect(throws: PhotoSamplingError.unreadable) { try PhotoSampler.stats(of: url) }
        }
    }
#endif
