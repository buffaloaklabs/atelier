#if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing

    @testable import AtelierCore

    struct CGPlanRasterizerTests {
        private func scene() throws -> PlanScene {
            let room = try fixtureCatalog.room("office-small")
            let layout = try fixtureCatalog.layout(room: "office-small", variant: "good")
            return PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        }

        private func image(_ data: Data) throws -> CGImage {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        }

        @Test func pngHasExpectedPixelSize() throws {
            let scene = try scene()
            for scale in [1.0, 2.0] {
                let data = try #require(CGPlanRasterizer.png(scene, scale: scale))
                #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
                let image = try image(data)
                #expect(image.width == Int((scene.bounds.width * scale).rounded(.up)))
                #expect(image.height == Int((scene.bounds.height * scale).rounded(.up)))
            }
        }

        @Test func pngIsNotBlank() throws {
            let data = try #require(CGPlanRasterizer.png(try scene(), scale: 1))
            let image = try image(data)
            let width = image.width
            let height = image.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            #expect(drawn)
            var colors = Set<UInt32>()
            for index in stride(from: 0, to: pixels.count, by: 4) {
                colors.insert(
                    UInt32(pixels[index]) << 24 | UInt32(pixels[index + 1]) << 16 | UInt32(pixels[index + 2]) << 8
                        | UInt32(pixels[index + 3]))
            }
            #expect(colors.count > 2)
        }

        @Test func invalidScaleGivesNoImage() throws {
            #expect(CGPlanRasterizer.png(try scene(), scale: 0) == nil)
            #expect(CGPlanRasterizer.png(try scene(), scale: .nan) == nil)
        }
    }
#endif
