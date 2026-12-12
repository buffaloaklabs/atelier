#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// An entered image made ready to store (decision 823): read with the same care as an import (links resolved,
    /// regular files only, at most `SurfaceImageLibrary.maximumSourceBytes`), decoded with ImageIO, turned upright by
    /// its EXIF orientation, reduced so its long side is at most `maximumPixelSize`, drawn into 8-bit sRGB and written
    /// again with no properties but the JPEG quality, so no EXIF, GPS, TIFF or IPTC field survives.
    ///
    /// A PNG stays PNG and a JPEG stays JPEG; any other format (HEIC, TIFF, GIF, WebP…) becomes JPEG, unless a pixel is
    /// not fully opaque, which keeps it PNG. An animated image keeps its first frame. A PDF is refused: it is a page,
    /// not a picture.
    struct SurfaceImagePreparer: SurfaceImagePreparing {
        static let maximumPixelSize = 4096
        static let jpegQuality = 0.9

        func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
            let name = source.displayName
            let data = try Self.read(source)
            guard !data.isEmpty, let imageSource = CGImageSourceCreateWithData(data as CFData, nil),
                let typeIdentifier = CGImageSourceGetType(imageSource) as String?,
                CGImageSourceGetCount(imageSource) > 0
            else { throw .notAnImage(name: name) }
            let type = UTType(typeIdentifier)
            if type?.conforms(to: .pdf) == true { throw .notAnImage(name: name) }

            let properties = (CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]) ?? [:]
            let width = (properties[kCGImagePropertyPixelWidth] as? Int) ?? 0
            let height = (properties[kCGImagePropertyPixelHeight] as? Int) ?? 0
            guard width > 0, height > 0 else { throw .notAnImage(name: name) }
            // Refused from the header, before any decode (the review's finding 4).
            guard width * height <= SurfaceImageLibrary.maximumSourcePixels else {
                throw .tooManyPixels(name: name, width: width, height: height)
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: min(Self.maximumPixelSize, max(width, height)),
            ]
            guard let decoded = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
                throw .notAnImage(name: name)
            }
            guard let (drawn, opaque) = Self.redrawn(decoded) else { throw .notAnImage(name: name) }

            let fileExtension: SurfaceImage.FileExtension =
                if type?.conforms(to: .png) == true {
                    .png
                } else if type?.conforms(to: .jpeg) == true {
                    .jpg
                } else {
                    opaque ? .jpg : .png
                }
            let output = NSMutableData()
            let outputType = fileExtension == .png ? UTType.png : UTType.jpeg
            guard
                let destination = CGImageDestinationCreateWithData(
                    output as CFMutableData, outputType.identifier as CFString, 1, nil)
            else { throw .unreadable(name: name, reason: "it could not be written again as \(outputType)") }
            let written: [CFString: Any] =
                fileExtension == .jpg ? [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality] : [:]
            CGImageDestinationAddImage(destination, drawn, written as CFDictionary)
            guard CGImageDestinationFinalize(destination) else {
                throw .unreadable(name: name, reason: "it could not be written again as \(outputType)")
            }
            return PreparedSurfaceImage(
                bytes: output as Data, fileExtension: fileExtension, pixelWidth: drawn.width, pixelHeight: drawn.height)
        }

        /// The source's bytes: a file's resolved through any links, refused when it is not a regular file or is over
        /// the cap before it is read; pasted bytes as they are, under the same cap.
        private static func read(_ source: SurfaceImageSource) throws(SurfaceImageError) -> Data {
            let maximum = SurfaceImageLibrary.maximumSourceBytes
            switch source {
            case .data(let data, _):
                guard data.count <= maximum else { throw .tooLarge(name: source.displayName, bytes: data.count) }
                return data
            case .file(let url):
                let name = url.lastPathComponent
                let resolved = url.resolvingSymlinksInPath()
                var status = stat()
                guard lstat(resolved.path, &status) == 0 else {
                    throw .unreadable(name: name, reason: "it does not exist")
                }
                switch status.st_mode & S_IFMT {
                case S_IFREG: break
                case S_IFDIR: throw .unreadable(name: name, reason: "it is a folder")
                default: throw .unreadable(name: name, reason: "it is not a regular file")
                }
                guard status.st_size <= maximum else { throw .tooLarge(name: name, bytes: Int(status.st_size)) }
                guard let handle = FileHandle(forReadingAtPath: resolved.path) else {
                    throw .unreadable(name: name, reason: "it could not be opened")
                }
                defer { try? handle.close() }
                // One byte past the cap, so a file that grew after its size was taken is still refused.
                let data = (try? handle.read(upToCount: maximum + 1)) ?? Data()
                guard data.count <= maximum else { throw .tooLarge(name: name, bytes: data.count) }
                return data
            }
        }

        /// `image` drawn into 8-bit sRGB with its alpha premultiplied, and whether every pixel is fully opaque.
        private static func redrawn(_ image: CGImage) -> (CGImage, Bool)? {
            let width = image.width
            let height = image.height
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return nil }
            context.clear(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let pixels = context.data else { return nil }
            let bytes = pixels.bindMemory(to: UInt8.self, capacity: width * height * 4)
            var opaque = true
            var index = 3
            while index < width * height * 4 {
                if bytes[index] != 255 {
                    opaque = false
                    break
                }
                index += 4
            }
            guard let drawn = context.makeImage() else { return nil }
            return (drawn, opaque)
        }
    }
#endif
