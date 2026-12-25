#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierUSD
    import CoreGraphics
    import Foundation
    import Metal
    import Testing

    @testable import AtelierStudioUI

    /// The placing step's preview draws a generated model's texture (decision 680): the made-up stool, whose material
    /// names its texture as a generated model's does, drawn with its wood and fabric rather than a plain white.
    struct ModelPreviewTests {
        /// The pixels of `image` whose color is the stool's wood: red well above blue, and darker than the front arrow.
        private static func woodPixels(_ image: CGImage) -> Int {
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
            guard drawn else { return 0 }
            var count = 0
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let (red, green, blue) = (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
                if red - blue > 25, red > green, red < 170 { count += 1 }
            }
            return count
        }

        /// The sheets' picture holds the whole model at any turn: nothing of it touches the picture's edges (decision
        /// 1556).
        @Test(arguments: [0.0, 45, 90, 200])
        func theWholeModelIsInThePicture(yawDegrees: Double) async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: source)
            guard MTLCreateSystemDefaultDevice() != nil else { return }
            let preview = try #require(ModelPreview.upright(modelAt: source, in: folder))
            let size = CGSize(width: 220, height: 150)
            let image = try #require(await preview.image(turnedBy: yawDegrees, size: size, scale: 2))
            // The top rows hold only the background's even gray.
            let bitmap = NSBitmapImageRep(cgImage: image)
            let corner = try #require(bitmap.colorAt(x: 0, y: 0)?.brightnessComponent)
            for x in 0..<bitmap.pixelsWide {
                let top = try #require(bitmap.colorAt(x: x, y: 0)?.brightnessComponent)
                #expect(abs(top - corner) < 0.02, "column \(x)")
            }
        }

        /// The camera steps back for a tall model, and for a wide one in a narrow picture; a low one's stays at the usual
        /// distance (decision 1556).
        @Test func theCameraStepsBackForATallModel() {
            func distance(_ width: Double, _ depth: Double, _ height: Double, aspect: Double = 1.5) -> Double {
                ModelPreview.sheetDistance(
                    width: width, depth: depth, height: height, yawDegrees: 0, aspect: aspect)
            }
            #expect(distance(0.8, 0.8, 1.2) > 1.2 * 2.6)
            #expect(distance(2, 0.9, 0.8, aspect: 0.6) > 2 * 2.6)
            #expect(distance(1, 0.3, 0.3) == 2.6)
        }

        @Test func aGeneratedModelsTextureIsDrawn() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let source = folder.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: source)
            // No Metal device (a virtual machine without one) draws nothing to compare.
            guard MTLCreateSystemDefaultDevice() != nil else { return }
            let plain = try #require(ModelPreview(modelAt: source))
            let preview = try #require(ModelPreview.upright(modelAt: source, in: folder))
            let size = CGSize(width: 220, height: 150)
            let before = try #require(await plain.image(turnedBy: 0, size: size, scale: 2))
            let after = try #require(await preview.image(turnedBy: 0, size: size, scale: 2))
            // Read as SceneKit reads it, the model has no wood; through the preview's copy, its legs are wood.
            let (woodBefore, woodAfter) = (Self.woodPixels(before), Self.woodPixels(after))
            #expect(woodBefore < 50, "wood pixels before: \(woodBefore)")
            #expect(woodAfter > 500, "wood pixels after: \(woodAfter)")
        }
    }
#endif

#if os(macOS)
    /// The piece sheet draws the piece's model off the main actor, again when it changes, and none once it is removed
    /// (decision 682).
    @MainActor
    struct PieceSheetPreviewTests {
        @Test func theSheetDrawsThePiecesModelAndFollowsItsChanges() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            let id = "reading-lounge-chair"
            model.openPiece(id)
            #expect(model.pieceSheetModelKey == nil)
            model.drawPieceSheetPreview()
            #expect(model.pieceSheetPreview == nil)

            await model.attachMadeUpTexturedModel(to: id)
            let key = try #require(model.pieceSheetModelKey)
            model.drawPieceSheetPreview()
            #expect(model.pieceSheetPreview?.isDrawing == true)
            await model.waitForPieceSheetPreview()
            #expect(model.pieceSheetPreview?.key == key)
            if MTLCreateSystemDefaultDevice() != nil { #expect(model.pieceSheetPreview?.image != nil) }

            try model.detachModel(from: id)
            #expect(model.pieceSheetModelKey == nil)
            model.drawPieceSheetPreview()
            #expect(model.pieceSheetPreview == nil)
        }
    }
#endif
