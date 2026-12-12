#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing
    import UniformTypeIdentifiers

    @testable import AtelierStudioUI

    /// Images people paste, reduced, turned upright and stripped before they are stored (decision 823). Every image is
    /// drawn here with CoreGraphics and written with ImageIO; none is read from anywhere else.
    final class SurfaceImagePreparerTests {
        private let directory: URL
        private let preparer = SurfaceImagePreparer()

        init() throws {
            directory = FileManager.default.temporaryDirectory.appending(path: "surface-images-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        // MARK: Drawing

        /// An image `width` by `height`, its left half `left` and its right half `right` (RGBA, 0 to 1).
        private static func image(
            width: Int, height: Int, left: [CGFloat] = [1, 0, 0, 1], right: [CGFloat] = [0, 0, 1, 1],
            alpha: Bool = false, gray: Bool = false, bitsPerComponent: Int = 8
        ) -> CGImage {
            let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)!
            let info: UInt32 =
                gray
                ? CGImageAlphaInfo.none.rawValue
                : (alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
            let bytesPerPixel = (gray ? 1 : 4) * bitsPerComponent / 8
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: bitsPerComponent,
                bytesPerRow: width * bytesPerPixel, space: space,
                bitmapInfo: info | (bitsPerComponent == 16 ? CGBitmapInfo.byteOrder16Little.rawValue : 0))!
            if alpha { context.clear(CGRect(x: 0, y: 0, width: width, height: height)) }
            context.setFillColor(
                gray
                    ? CGColor(gray: left[0], alpha: 1)
                    : CGColor(srgbRed: left[0], green: left[1], blue: left[2], alpha: left[3]))
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            context.setFillColor(
                gray
                    ? CGColor(gray: right[0], alpha: 1)
                    : CGColor(srgbRed: right[0], green: right[1], blue: right[2], alpha: right[3]))
            context.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
            return context.makeImage()!
        }

        /// `images` written as `type` into a file named `name`, with `properties` on the first.
        @discardableResult
        private func write(
            _ images: [CGImage], as type: UTType, named name: String, properties: [CFString: Any] = [:]
        ) throws -> URL {
            let url = directory.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil))
            for (index, image) in images.enumerated() {
                CGImageDestinationAddImage(destination, image, (index == 0 ? properties : [:]) as CFDictionary)
            }
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        private func decoded(_ prepared: PreparedSurfaceImage) throws -> (CGImage, [CFString: Any]) {
            let source = try #require(CGImageSourceCreateWithData(prepared.bytes as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
            return (image, properties)
        }

        /// The RGBA of `image` at (x, y), y counted from the top.
        private func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
            var data = [UInt8](repeating: 0, count: 4)
            let context = CGContext(
                data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
            return data
        }

        private func isRed(_ rgba: [UInt8]) -> Bool { rgba[0] > 200 && rgba[2] < 60 }

        // MARK: Size

        /// A real PNG of `width` × `height` black pixels, one bit each, written by hand: a few kilobytes that would
        /// decode to `width × height` pixels.
        private static func hugePNG(width: Int, height: Int) throws -> Data {
            func crc32(_ bytes: Data) -> UInt32 {
                var crc: UInt32 = 0xFFFF_FFFF
                for byte in bytes {
                    crc ^= UInt32(byte)
                    for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
                }
                return ~crc
            }
            func bigEndian(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
            func chunk(_ type: String, _ body: Data) -> Data {
                let typed = Data(type.utf8) + body
                return bigEndian(UInt32(body.count)) + typed + bigEndian(crc32(typed))
            }
            // Each row: a filter byte and the row's bits, all zero.
            let raw = Data(count: height * (1 + (width + 7) / 8))
            let deflated = try (raw as NSData).compressed(using: .zlib) as Data
            // A zlib stream around the raw deflate data: its header, then the Adler-32 of all-zero bytes.
            let adler = (UInt32(raw.count % 65521) << 16) | 1
            let zlib = Data([0x78, 0x01]) + deflated + bigEndian(adler)
            let header =
                bigEndian(UInt32(width)) + bigEndian(UInt32(height)) + Data([1, 0, 0, 0, 0])
            return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + chunk("IHDR", header)
                + chunk("IDAT", zlib) + chunk("IEND", Data())
        }

        /// Refused from its header, before any decode (the review's finding 4).
        @Test func anImageOfTooManyPixelsIsRefusedBeforeDecoding() throws {
            let data = try Self.hugePNG(width: 12_000, height: 12_000)
            #expect(data.count < 200_000)
            #expect(throws: SurfaceImageError.tooManyPixels(name: "huge.png", width: 12_000, height: 12_000)) {
                try preparer.prepare(.data(data, name: "huge.png"))
            }
            // The same kind of file within the bound is read.
            let small = try preparer.prepare(.data(try Self.hugePNG(width: 300, height: 200), name: "small.png"))
            #expect(small.pixelWidth == 300 && small.pixelHeight == 200)
        }

        @Test func aLargeImageIsReducedTo4096() throws {
            let url = try write([Self.image(width: 6000, height: 3000)], as: .png, named: "large.png")
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.pixelWidth == 4096)
            #expect(prepared.pixelHeight == 2048)
            #expect(prepared.fileExtension == .png)
        }

        @Test func aPanoramaKeepsItsShape() throws {
            let url = try write([Self.image(width: 12000, height: 300)], as: .jpeg, named: "panorama.jpg")
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.pixelWidth == 4096)
            #expect((102...103).contains(prepared.pixelHeight))
            #expect(prepared.fileExtension == .jpg)
        }

        @Test func aSmallImageKeepsItsSize() throws {
            let url = try write([Self.image(width: 800, height: 600)], as: .png, named: "small.png")
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.pixelWidth == 800)
            #expect(prepared.pixelHeight == 600)
            let (image, _) = try decoded(prepared)
            #expect(image.width == 800 && image.height == 600)
        }

        // MARK: Orientation and metadata

        @Test(arguments: [(6, true), (8, false)])
        func exifOrientationIsApplied(orientation: Int, redOnTop: Bool) throws {
            let url = try write(
                [Self.image(width: 200, height: 100)], as: .jpeg, named: "phone-\(orientation).jpg",
                properties: [kCGImagePropertyOrientation: orientation])
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.pixelWidth == 100)
            #expect(prepared.pixelHeight == 200)
            let (image, properties) = try decoded(prepared)
            #expect(image.width == 100 && image.height == 200)
            #expect(isRed(pixel(image, x: 50, y: 30)) == redOnTop)
            #expect(isRed(pixel(image, x: 50, y: 170)) == !redOnTop)
            #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        }

        @Test func metadataIsStripped() throws {
            let url = try write(
                [Self.image(width: 300, height: 200)], as: .jpeg, named: "located.jpg",
                properties: [
                    kCGImagePropertyGPSDictionary: [
                        kCGImagePropertyGPSLatitude: 12.5, kCGImagePropertyGPSLatitudeRef: "N",
                        kCGImagePropertyGPSLongitude: 45.25, kCGImagePropertyGPSLongitudeRef: "E",
                    ],
                    kCGImagePropertyExifDictionary: [
                        kCGImagePropertyExifUserComment: "Made-up comment",
                        kCGImagePropertyExifLensModel: "Made-up lens",
                    ],
                    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Made-up maker"],
                    kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "Made-up caption"],
                ])
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let written = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(written[kCGImagePropertyGPSDictionary] != nil)
            let (_, properties) = try decoded(try preparer.prepare(.file(url)))
            #expect(properties[kCGImagePropertyGPSDictionary] == nil)
            #expect(properties[kCGImagePropertyIPTCDictionary] == nil)
            #expect((properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFMake] == nil)
            let exif = (properties[kCGImagePropertyExifDictionary] as? [CFString: Any]) ?? [:]
            #expect(exif[kCGImagePropertyExifUserComment] == nil)
            #expect(exif[kCGImagePropertyExifLensModel] == nil)
            #expect((properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
        }

        // MARK: Formats

        @Test func aPNGWithAlphaStaysPNG() throws {
            let url = try write(
                [Self.image(width: 64, height: 32, right: [0, 0, 1, 0], alpha: true)], as: .png, named: "cutout.png")
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.fileExtension == .png)
            let (image, _) = try decoded(prepared)
            #expect(pixel(image, x: 48, y: 16)[3] == 0)
            #expect(pixel(image, x: 10, y: 16)[3] == 255)
        }

        @Test func aTIFFWithoutAlphaBecomesJPEG() throws {
            let url = try write([Self.image(width: 64, height: 32)], as: .tiff, named: "scan.tiff")
            #expect(try preparer.prepare(.file(url)).fileExtension == .jpg)
        }

        @Test func aTIFFWithAlphaBecomesPNG() throws {
            let url = try write(
                [Self.image(width: 64, height: 32, right: [0, 0, 1, 0], alpha: true)], as: .tiff, named: "clip.tiff")
            let prepared = try preparer.prepare(.data(try Data(contentsOf: url), name: nil))
            #expect(prepared.fileExtension == .png)
            let (image, _) = try decoded(prepared)
            #expect(pixel(image, x: 48, y: 16)[3] == 0)
        }

        @Test func aHEICBecomesJPEG() throws {
            let types = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
            guard types.contains(UTType.heic.identifier) else { return }
            let url = try write([Self.image(width: 64, height: 32)], as: .heic, named: "photo.heic")
            #expect(try preparer.prepare(.file(url)).fileExtension == .jpg)
        }

        @Test func grayscaleAndCMYKAreStoredAsSRGB() throws {
            let gray = try write(
                [Self.image(width: 64, height: 32, left: [0.2, 0, 0, 1], right: [0.8, 0, 0, 1], gray: true)],
                as: .jpeg, named: "gray.jpg")
            let grayImage = try decoded(try preparer.prepare(.file(gray))).0
            #expect(grayImage.colorSpace?.model == .rgb)

            let cmykSpace = CGColorSpaceCreateDeviceCMYK()
            let context = try #require(
                CGContext(
                    data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 64 * 4, space: cmykSpace,
                    bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(CGColor(colorSpace: cmykSpace, components: [0, 1, 1, 0, 1])!)
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            let cmyk = try write([try #require(context.makeImage())], as: .jpeg, named: "cmyk.jpg")
            let cmykImage = try decoded(try preparer.prepare(.file(cmyk))).0
            #expect(cmykImage.colorSpace?.model == .rgb)
            #expect(isRed(pixel(cmykImage, x: 32, y: 16)))
        }

        @Test func aSixteenBitPNGIsStored() throws {
            let url = try write(
                [Self.image(width: 64, height: 32, alpha: true, bitsPerComponent: 16)], as: .png, named: "deep.png")
            let prepared = try preparer.prepare(.file(url))
            let (image, _) = try decoded(prepared)
            #expect(image.bitsPerComponent == 8)
            #expect(isRed(pixel(image, x: 10, y: 16)))
        }

        @Test func anAnimatedGIFStoresItsFirstFrame() throws {
            let url = try write(
                [
                    Self.image(width: 40, height: 20, left: [1, 0, 0, 1], right: [1, 0, 0, 1]),
                    Self.image(width: 40, height: 20, left: [0, 0, 1, 1], right: [0, 0, 1, 1]),
                ], as: .gif, named: "spin.gif")
            let prepared = try preparer.prepare(.file(url))
            #expect(prepared.fileExtension == .jpg)
            #expect(isRed(pixel(try decoded(prepared).0, x: 20, y: 10)))
        }

        @Test func theSamePhotoTwiceGivesTheSameBytes() throws {
            let url = try write([Self.image(width: 500, height: 400)], as: .jpeg, named: "twice.jpg")
            #expect(try preparer.prepare(.file(url)) == preparer.prepare(.file(url)))
        }

        // MARK: Refusals

        @Test func refusals() throws {
            let empty = directory.appending(path: "empty.png")
            try Data().write(to: empty)
            #expect(throws: SurfaceImageError.notAnImage(name: "empty.png")) { try self.preparer.prepare(.file(empty)) }

            let pdfURL = directory.appending(path: "plan.pdf")
            var box = CGRect(x: 0, y: 0, width: 100, height: 100)
            let pdf = try #require(CGContext(pdfURL as CFURL, mediaBox: &box, nil))
            pdf.beginPDFPage(nil)
            pdf.fill(CGRect(x: 10, y: 10, width: 50, height: 50))
            pdf.endPDFPage()
            pdf.closePDF()
            #expect(throws: SurfaceImageError.notAnImage(name: "plan.pdf")) { try self.preparer.prepare(.file(pdfURL)) }

            let text = directory.appending(path: "notes.jpg")
            try Data("Made-up notes, not a photo.".utf8).write(to: text)
            #expect(throws: SurfaceImageError.notAnImage(name: "notes.jpg")) { try self.preparer.prepare(.file(text)) }
            #expect(throws: SurfaceImageError.notAnImage(name: "pasted.png")) {
                try self.preparer.prepare(.data(Data("text".utf8), name: "pasted.png"))
            }

            let huge = directory.appending(path: "huge.tif")
            let handle = try #require(
                FileManager.default.createFile(atPath: huge.path, contents: nil) ? FileHandle(forWritingTo: huge) : nil)
            try handle.truncate(atOffset: UInt64(SurfaceImageLibrary.maximumSourceBytes + 1))
            try handle.close()
            #expect(
                throws: SurfaceImageError.tooLarge(name: "huge.tif", bytes: SurfaceImageLibrary.maximumSourceBytes + 1)
            ) { try self.preparer.prepare(.file(huge)) }

            let folder = directory.appending(path: "Folder.png")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #expect {
                try self.preparer.prepare(.file(folder))
            } throws: { error in
                guard case .unreadable(let name, _) = error as? SurfaceImageError else { return false }
                return name == "Folder.png"
            }
        }

        @Test func aLinkIsFollowedToItsFile() throws {
            let url = try write([Self.image(width: 40, height: 20)], as: .png, named: "real.png")
            let link = directory.appending(path: "link.png")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
            #expect(try preparer.prepare(.file(link)).pixelWidth == 40)
        }
    }
#endif
