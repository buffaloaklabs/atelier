#if canImport(ImageIO)
    import Foundation
    import ImageIO

    /// Rewrites a GLB's WebP images as PNG (decision 598). Apple's USD tools cannot read a texture named only through
    /// `EXT_texture_webp`, as IKEA's models' are, and refuse a file that requires it. ImageIO reads WebP but cannot
    /// write it, so each WebP image in the binary chunk is decoded and written back as a PNG, lossless and with its
    /// alpha: its bytes appended to the binary chunk under a new buffer view, the image's view and type changed, and
    /// the old view's bytes left in place, unused. Each texture that names a WebP image through the extension then names
    /// it as its own `source`, and the extension is removed from the textures and from `extensionsUsed` and
    /// `extensionsRequired`. Each image's size is read from its header first, and one over `maximumSide` pixels on a
    /// side, or images over `maximumTotalPixels` together, are refused before anything is decoded.
    public enum WebPGLB {
        public static let extensionName = "EXT_texture_webp"

        /// Whether `url` is a GLB that declares `EXT_texture_webp` as used or required.
        public static func declaresWebP(_ url: URL) -> Bool {
            DracoGLB.declares(extensionName, url)
        }

        /// Rewrites the GLB at `source` with PNG images at `destination`, which is replaced, and returns how many
        /// images were re-encoded. A failure writes nothing.
        @discardableResult
        public static func rewrite(_ source: URL, to destination: URL) throws(DracoGLBError) -> Int {
            let data: Data
            do {
                let values = try source.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let size = values.fileSize else {
                    throw DracoGLBError.unreadable("it is not a regular file")
                }
                guard size <= DracoGLB.maximumInputBytes else { throw DracoGLBError.tooLarge }
                data = try Data(contentsOf: source, options: .mappedIfSafe)
            } catch let error as DracoGLBError {
                throw error
            } catch {
                throw .unreadable(error.localizedDescription)
            }
            let (output, count) = try rewrite(data)
            do {
                try? FileManager.default.removeItem(at: destination)
                try output.write(to: destination, options: .atomic)
            } catch {
                throw .writeFailed(error.localizedDescription)
            }
            return count
        }

        /// `data`, a GLB, with its WebP images as PNG, and how many were re-encoded.
        static func rewrite(_ data: Data) throws(DracoGLBError) -> (Data, Int) {
            var file = try GLBFile(data)
            var images = file.json["images"] as? [[String: Any]] ?? []
            var views = file.json["bufferViews"] as? [[String: Any]] ?? []
            var count = 0
            var totalPixels = 0
            for index in images.indices {
                let image = images[index]
                guard let viewIndex = Rewriter.integer(image["bufferView"]), views.indices.contains(viewIndex) else {
                    let uri = (image["uri"] as? String ?? "").lowercased()
                    if (image["mimeType"] as? String) == "image/webp" || uri.hasPrefix("data:image/webp")
                        || uri.hasSuffix(".webp")
                    {
                        throw .unsupported("a WebP image outside the GLB's binary chunk")
                    }
                    continue
                }
                let view = views[viewIndex]
                guard Rewriter.integer(view["buffer"]) == 0 else {
                    throw .unsupported("an image in a buffer other than the binary chunk")
                }
                let offset = Rewriter.integer(view["byteOffset"]) ?? 0
                guard let length = Rewriter.integer(view["byteLength"]), offset >= 0, length > 0,
                    offset + length <= file.binary.count
                else { throw .malformed("image \(index)'s buffer view runs past the binary chunk") }
                let bytes = file.binary.subdata(in: offset..<(offset + length))
                let isWebP =
                    (image["mimeType"] as? String) == "image/webp"
                    || (bytes.count >= 12 && bytes.prefix(4) == Data("RIFF".utf8)
                        && bytes.subdata(in: 8..<12) == Data("WEBP".utf8))
                guard isWebP else { continue }
                let pixels = try checkedPixels(of: bytes, label: "image \(index)")
                totalPixels += pixels
                guard totalPixels <= maximumTotalPixels else {
                    throw .unsupported("WebP images larger than \(maximumTotalPixels / 1_000_000) megapixels in all")
                }
                let png = try pngData(fromWebP: bytes, label: "image \(index)")
                while file.binary.count % 4 != 0 { file.binary.append(0) }
                views.append(["buffer": 0, "byteOffset": file.binary.count, "byteLength": png.count])
                file.binary.append(png)
                images[index]["bufferView"] = views.count - 1
                images[index]["mimeType"] = "image/png"
                count += 1
            }
            var textures = file.json["textures"] as? [[String: Any]] ?? []
            for index in textures.indices {
                guard var extensions = textures[index]["extensions"] as? [String: Any],
                    let webp = extensions[extensionName] as? [String: Any]
                else { continue }
                guard let source = Rewriter.integer(webp["source"]), images.indices.contains(source) else {
                    throw .malformed("texture \(index)'s WebP source names no image")
                }
                textures[index]["source"] = source
                extensions[extensionName] = nil
                textures[index]["extensions"] = extensions.isEmpty ? nil : extensions
            }
            if !images.isEmpty { file.json["images"] = images }
            if !textures.isEmpty { file.json["textures"] = textures }
            file.json["bufferViews"] = views
            while file.binary.count % 4 != 0 { file.binary.append(0) }
            if var buffers = file.json["buffers"] as? [[String: Any]], !buffers.isEmpty {
                buffers[0]["byteLength"] = file.binary.count
                file.json["buffers"] = buffers
            }
            Rewriter.removeExtension(extensionName, from: &file.json)
            return (try file.encoded(), count)
        }

        /// The longest side a WebP image may have: 8192 pixels, a large texture's size.
        public static let maximumSide = 8192
        /// The most pixels all of a GLB's WebP images may hold together: 128 megapixels, about 512 MB decoded.
        public static let maximumTotalPixels = 128 * 1_000_000

        /// The image's pixels, read from its header before anything is decoded: a side over `maximumSide`, or a size
        /// ImageIO cannot read, is refused, since this runs on every page's GLB.
        static func checkedPixels(of bytes: Data, label: String) throws(DracoGLBError) -> Int {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0
            else { throw .unsupported("\(label), a WebP image whose size ImageIO could not read") }
            guard width <= maximumSide, height <= maximumSide else {
                throw .unsupported(
                    "\(label), a WebP image \(width) by \(height) pixels, over \(maximumSide) pixels on a side")
            }
            return width * height
        }

        /// The WebP image `bytes` decoded by ImageIO and written as a PNG.
        static func pngData(fromWebP bytes: Data, label: String) throws(DracoGLBError) -> Data {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { throw .unsupported("\(label), a WebP image ImageIO could not read") }
            let output = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    output as CFMutableData, "public.png" as CFString, 1, nil)
            else { throw .writeFailed("\(label) could not be written as a PNG") }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw .writeFailed("\(label) could not be written as a PNG")
            }
            return output as Data
        }
    }
#endif
