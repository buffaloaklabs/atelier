#if os(macOS)
    import AtelierListing
    import AtelierStudio
    import CoreGraphics
    import CoreText
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    /// Whether to run Vision itself: its text model takes about 11 s to load, past the suite's budget, so the checks
    /// on drawn images run only with `ATELIER_VISION_TESTS=1` (decision 544).
    let runsVision = ProcessInfo.processInfo.environment["ATELIER_VISION_TESTS"] == "1"

    /// The live photo checker over made-up images drawn here, never a product's photo (decision 544).
    @Suite(.serialized)
    final class VisionPhotoCheckerTests {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "vision-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        /// A white 800 by 800 image, with `draw` over it, written as PNG.
        private func image(_ name: String, draw: (CGContext) -> Void) throws -> URL {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: 800, height: 800, bitsPerComponent: 8, bytesPerRow: 3200, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
            draw(context)
            let url = folder.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        private func box(_ context: CGContext, _ rect: CGRect) {
            context.setFillColor(CGColor(srgbRed: 0.35, green: 0.3, blue: 0.25, alpha: 1))
            context.fill(rect)
        }

        @Test(.enabled(if: runsVision)) func wordsAreFoundInADrawnPhoto() async throws {
            let url = try image("words.png") { context in
                box(context, CGRect(x: 250, y: 300, width: 300, height: 250))
                let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 56, nil)
                let text = NSAttributedString(
                    string: "MADE-UP 360 SWIVEL",
                    attributes: [
                        NSAttributedString.Key(kCTFontAttributeName as String): font,
                        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                            srgbRed: 0.9, green: 0.6, blue: 0.1, alpha: 1),
                    ])
                context.textPosition = CGPoint(x: 80, y: 120)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            let content = try #require(await VisionPhotoChecker().content(of: url))
            #expect(content.textCharacters > PhotoContent.maximumTextCharacters)
            #expect(content.busyReason == "Shows words")
        }

        @Test(.enabled(if: runsVision)) func aSingleDrawnBoxIsNotBusy() async throws {
            let url = try image("box.png") { box($0, CGRect(x: 220, y: 220, width: 360, height: 360)) }
            let content = try #require(await VisionPhotoChecker().content(of: url))
            #expect(content.textCharacters <= PhotoContent.maximumTextCharacters)
            #expect(!content.isBusy)
        }

        @Test func anUnreadableFileIsUnknown() async throws {
            let url = folder.appending(path: "not-an-image.png")
            try Data("not an image".utf8).write(to: url)
            #expect(await VisionPhotoChecker().content(of: url) == nil)
        }
    }
#endif
