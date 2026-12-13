#if os(macOS)
    import AtelierCore
    import AtelierListing
    import AtelierStudio
    import CoreGraphics
    import CoreText
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    /// The live text reader over a made-up Nix reading drawn here: a swatch with its two lines at the lower left and
    /// a made-up mark at the lower right, never a real reading's image (decision 859). Vision runs only with
    /// `ATELIER_VISION_TESTS=1`, as `VisionPhotoCheckerTests` does (decision 544).
    @Suite(.serialized)
    final class VisionScanTextReaderTests {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "nix-scan-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        /// A 1080 by 1080 swatch of #ECE9DF with "#ece9df" and "92.23, -0.10, 4.88" at its lower left and "made-up
        /// sensor" at its lower right, written as PNG.
        private func reading() throws -> URL {
            let side = 1080
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 236 / 255, green: 233 / 255, blue: 223 / 255, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            func draw(_ string: String, at point: CGPoint, size: CGFloat) {
                let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
                let text = NSAttributedString(
                    string: string,
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                            srgbRed: 0.2, green: 0.2, blue: 0.2, alpha: 1),
                    ])
                context.textPosition = point
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            draw("#ece9df", at: CGPoint(x: 60, y: 130), size: 44)
            draw("92.23, -0.10, 4.88", at: CGPoint(x: 60, y: 70), size: 44)
            draw("made-up sensor", at: CGPoint(x: 760, y: 70), size: 30)
            let url = folder.appending(path: "reading.png")
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        @Test(.enabled(if: runsVision)) func readsADrawnReading() async throws {
            let url = try reading()
            let lines = try #require(await VisionScanTextReader().lines(in: .file(url)))
            let reading = try NixScanReader.read(lines).get()
            #expect(reading.hex == "#ECE9DF")
            #expect(reading.lab == LabColor(l: 92.23, a: -0.10, b: 4.88))
            // The same image handed over as data, as a paste does.
            let pasted = try #require(await VisionScanTextReader().lines(in: .data(Data(contentsOf: url), name: nil)))
            #expect(try NixScanReader.read(pasted).get() == reading)
        }

        @Test func anUnreadableFileHasNoLines() async throws {
            let url = folder.appending(path: "not-an-image.png")
            try Data("not an image".utf8).write(to: url)
            #expect(await VisionScanTextReader().lines(in: .file(url)) == nil)
            #expect(await VisionScanTextReader().lines(in: .data(Data("nope".utf8), name: nil)) == nil)
        }
    }
#endif
