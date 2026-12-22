#if os(macOS)
    import AtelierListing
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    /// The live subject finder over made-up scenes drawn here, never a product's photo (decision 1332). Every test that
    /// runs Vision needs `ATELIER_VISION_TESTS=1`, as `VisionPhotoCheckerTests` does.
    @Suite(.serialized)
    final class VisionSubjectIsolatorTests {
        private let folder: URL

        init() throws {
            folder = FileManager.default.temporaryDirectory.appending(path: "isolate-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: folder)
        }

        /// The made-up scene, `width` by `height` in the proportions 3 to 2: a pale wall over a floor, a shaded
        /// cabinet on legs on the left and a potted plant on the right, each with a soft shadow, scaled with the image.
        static func drawScene(width: Int, height: Int) throws -> CGImage {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let unit = Double(min(width, height)) / 800
            func color(_ red: Double, _ green: Double, _ blue: Double) -> CGColor {
                CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
            }
            func gradient(_ from: CGColor, _ to: CGColor) throws -> CGGradient {
                try #require(CGGradient(colorsSpace: space, colors: [from, to] as CFArray, locations: [0, 1]))
            }
            func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
                CGRect(x: x * unit, y: y * unit, width: width * unit, height: height * unit)
            }
            // The wall and the floor.
            context.setFillColor(color(0.93, 0.91, 0.87))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.setFillColor(color(0.80, 0.74, 0.66))
            context.fill(rect(0, 0, 1200, 250))
            // The shadows.
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.18))
            context.fillEllipse(in: rect(80, 120, 400, 50))
            context.fillEllipse(in: rect(820, 120, 220, 40))
            // The cabinet: a shaded body with two door frames, on two legs.
            let cabinet = rect(100, 200, 360, 380)
            context.saveGState()
            context.clip(to: cabinet)
            context.drawLinearGradient(
                try gradient(color(0.55, 0.33, 0.17), color(0.30, 0.16, 0.07)),
                start: CGPoint(x: cabinet.minX, y: 0), end: CGPoint(x: cabinet.maxX, y: 0), options: [])
            context.restoreGState()
            context.setFillColor(color(0.2, 0.1, 0.05))
            context.fill(rect(120, 140, 18, 60))
            context.fill(rect(422, 140, 18, 60))
            context.setStrokeColor(color(0.22, 0.12, 0.05))
            context.setLineWidth(4 * unit)
            context.stroke(rect(120, 220, 150, 340))
            context.stroke(rect(290, 220, 150, 340))
            // The plant: a shaded pot under a round crown.
            let pot = rect(860, 140, 140, 140)
            context.saveGState()
            context.clip(to: pot)
            context.drawLinearGradient(
                try gradient(color(0.85, 0.45, 0.3), color(0.55, 0.25, 0.15)),
                start: CGPoint(x: pot.minX, y: 0), end: CGPoint(x: pot.maxX, y: 0), options: [])
            context.restoreGState()
            let crown = rect(830, 270, 200, 200)
            context.saveGState()
            context.addEllipse(in: crown)
            context.clip()
            context.drawRadialGradient(
                try gradient(color(0.4, 0.75, 0.35), color(0.08, 0.3, 0.1)),
                startCenter: CGPoint(x: crown.midX - 30 * unit, y: crown.midY + 30 * unit), startRadius: 0,
                endCenter: CGPoint(x: crown.midX, y: crown.midY), endRadius: crown.width / 2, options: [])
            context.restoreGState()
            return try #require(context.makeImage())
        }

        /// The image turned a quarter counterclockwise, as a camera held on its side stores it for orientation 6.
        private static func storedForOrientationSix(_ image: CGImage) throws -> CGImage {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: image.height, height: image.width, bitsPerComponent: 8,
                    bytesPerRow: image.height * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Orientation 6 shows the stored image turned a quarter clockwise, so it is stored a quarter the other way.
            context.translateBy(x: Double(image.height), y: 0)
            context.rotate(by: .pi / 2)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return try #require(context.makeImage())
        }

        private func write(_ image: CGImage, _ name: String, type: UTType = .png, orientation: Int? = nil) throws -> URL
        {
            let url = folder.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
            var properties: [CFString: Any] = [:]
            if let orientation { properties[kCGImagePropertyOrientation] = orientation }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        private func scene(_ name: String = "scene.png") throws -> URL {
            try write(Self.drawScene(width: 2400, height: 1600), name)
        }

        private func size(of url: URL) throws -> (width: Int, height: Int) {
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let width = try #require((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue)
            let height = try #require((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue)
            return (width, height)
        }

        @Test(.enabled(if: runsVision)) func twoDrawnObjectsAreTwoSubjects() async throws {
            let found = try #require(await VisionSubjectIsolator().subjects(in: try scene()))
            #expect(found.subjects.count == 2)
            // The cabinet is the larger and lies on the left; the plant on the right.
            let largest = try #require(found.subjects.first)
            #expect(largest.x + largest.width / 2 < 0.5)
            let other = try #require(found.subjects.last)
            #expect(other.x + other.width / 2 > 0.5)
            #expect(largest.share > other.share)
        }

        @Test(.enabled(if: runsVision)) func keepingOneCutsTheOtherOut() async throws {
            let photo = try scene()
            let isolator = VisionSubjectIsolator()
            let found = try #require(await isolator.subjects(in: photo))
            let largest = try #require(found.largest)
            let output = folder.appending(path: "cut.png")
            let shortSide = try await isolator.cutOut(photo, keeping: [largest], into: output)
            #expect(shortSide >= PhotoInstructionText.warningShortSide)
            let original = try PhotoSampler.stats(of: photo)
            let cut = try PhotoSampler.stats(of: output)
            #expect(cut.borderWhiteness >= 0.98)
            #expect(cut.coverage < original.coverage)
            // Cropped to the cabinet with its margin: taller than wide, as the cabinet is.
            let (width, height) = try size(of: output)
            #expect(height > width)
            #expect(min(width, height) == shortSide)
        }

        @Test(.enabled(if: runsVision)) func aTurnedPhotoIsCutOutUpright() async throws {
            let upright = try Self.drawScene(width: 2400, height: 1600)
            let straight = try write(upright, "upright.jpg", type: .jpeg)
            let turned = try write(try Self.storedForOrientationSix(upright), "turned.jpg", type: .jpeg, orientation: 6)
            let isolator = VisionSubjectIsolator()
            let straightFound = try #require(await isolator.subjects(in: straight))
            let turnedFound = try #require(await isolator.subjects(in: turned))
            #expect(straightFound.subjects.count == turnedFound.subjects.count)
            for (left, right) in zip(straightFound.subjects, turnedFound.subjects) {
                #expect(abs(left.x - right.x) <= 0.02)
                #expect(abs(left.y - right.y) <= 0.02)
                #expect(abs(left.width - right.width) <= 0.02)
                #expect(abs(left.height - right.height) <= 0.02)
            }
            let straightCut = folder.appending(path: "straight-cut.png")
            let turnedCut = folder.appending(path: "turned-cut.png")
            _ = try await isolator.cutOut(straight, keeping: [try #require(straightFound.largest)], into: straightCut)
            _ = try await isolator.cutOut(turned, keeping: [try #require(turnedFound.largest)], into: turnedCut)
            let (straightWidth, straightHeight) = try size(of: straightCut)
            let (turnedWidth, turnedHeight) = try size(of: turnedCut)
            #expect(abs(Double(straightWidth - turnedWidth)) <= 0.02 * Double(straightWidth))
            #expect(abs(Double(straightHeight - turnedHeight)) <= 0.02 * Double(straightHeight))
            let straightStats = try PhotoSampler.stats(of: straightCut)
            let turnedStats = try PhotoSampler.stats(of: turnedCut)
            #expect(abs(straightStats.coverage - turnedStats.coverage) <= 0.02)
        }

        @Test(.enabled(if: runsVision)) func aHugePhotoIsPreparedUnderTheUploadCap() async throws {
            let photo = try write(try Self.drawScene(width: 9000, height: 6000), "huge.jpg", type: .jpeg)
            let isolator = VisionSubjectIsolator()
            let found = try #require(await isolator.subjects(in: photo))
            let output = folder.appending(path: "huge-cut.png")
            // Both parts, so the cut-out is as wide as the scene allows.
            _ = try await isolator.cutOut(photo, keeping: Set(found.numbers), into: output)
            let (width, height) = try size(of: output)
            #expect(max(width, height) <= VisionSubjectIsolator.maximumSide)
            let bytes = try #require(try output.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect(bytes < 20_000_000)
        }

        /// The plant in a 6000 by 4000 photo is cut out from the photo itself, not the 4096-pixel image Vision reads:
        /// about 1000 pixels wide with its margin, where the reduction would give about 690.
        @Test(.enabled(if: runsVision)) func aSmallPartOfALargePhotoKeepsItsFullResolution() async throws {
            let photo = try write(try Self.drawScene(width: 6000, height: 4000), "large.jpg", type: .jpeg)
            let isolator = VisionSubjectIsolator()
            let found = try #require(await isolator.subjects(in: photo))
            let plant = try #require(found.subjects.first { $0.x > 0.5 })
            let output = folder.appending(path: "plant.png")
            let shortSide = try await isolator.cutOut(photo, keeping: [plant.number], into: output)
            let (width, height) = try size(of: output)
            #expect(min(width, height) == shortSide)
            #expect(max(width, height) <= VisionSubjectIsolator.maximumSide)
            // The plant's box at full size, with 8% of its longer side around it.
            let boxWidth = plant.width * 6000
            let boxHeight = plant.height * 4000
            let expected = boxWidth + 2 * VisionSubjectIsolator.margin * max(boxWidth, boxHeight)
            #expect(abs(Double(width) - expected) <= 0.03 * expected)
            #expect(Double(width) > expected * Double(VisionSubjectIsolator.requestSide) / 6000 * 1.2)
        }

        @Test(.enabled(if: runsVision)) func aBlankPhotoHasNoSubjects() async throws {
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let context = try #require(
                CGContext(
                    data: nil, width: 800, height: 600, bitsPerComponent: 8, bytesPerRow: 3200, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            let photo = try write(try #require(context.makeImage()), "blank.png")
            let isolator = VisionSubjectIsolator()
            #expect(await isolator.subjects(in: photo)?.subjects.isEmpty == true)
            await #expect(throws: PhotoPreparationError.noSubjects) {
                try await isolator.cutOut(photo, keeping: [1], into: self.folder.appending(path: "blank-cut.png"))
            }
        }

        @Test(.enabled(if: runsVision)) func theCutOutUsesTheListedNumbers() async throws {
            let photo = try scene()
            let isolator = VisionSubjectIsolator()
            let found = try #require(await isolator.subjects(in: photo))
            let second = try #require(found.numbers.dropFirst().first)
            let first = folder.appending(path: "first.png")
            let again = folder.appending(path: "again.png")
            let largest = folder.appending(path: "largest.png")
            _ = try await isolator.cutOut(photo, keeping: [second], into: first)
            _ = try await isolator.cutOut(photo, keeping: [second], into: again)
            _ = try await isolator.cutOut(photo, keeping: [try #require(found.largest)], into: largest)
            #expect(try Data(contentsOf: first) == Data(contentsOf: again))
            #expect(try Data(contentsOf: first) != Data(contentsOf: largest))
            // The plant is taller than wide, and on the right.
            let (width, height) = try size(of: first)
            #expect(height > width)
            #expect(try #require(found.subjects.first { $0.number == second }).x > 0.5)
            // The marked photo draws the same numbers over the upright photo.
            let marked = folder.appending(path: "marked.jpg")
            #expect(await isolator.markedPhoto(of: photo, subjects: found, into: marked))
            let (markedWidth, markedHeight) = try size(of: marked)
            #expect(max(markedWidth, markedHeight) <= VisionSubjectIsolator.markedSide)
            #expect(markedWidth > markedHeight)
        }

        @Test func anUnreadableFileIsNil() async throws {
            let url = folder.appending(path: "not-an-image.png")
            try Data("not an image".utf8).write(to: url)
            let isolator = VisionSubjectIsolator()
            #expect(await isolator.subjects(in: url) == nil)
            #expect(
                await !isolator.markedPhoto(of: url, subjects: PhotoSubjects([]), into: folder.appending(path: "m.jpg"))
            )
            await #expect(throws: PhotoPreparationError.unreadable) {
                try await isolator.cutOut(url, keeping: [1], into: self.folder.appending(path: "cut.png"))
            }
        }
    }
#endif
