#if os(macOS)
    import AppKit
    import Foundation
    import ImageIO
    import Observation

    /// The style gallery's images (decision 289): each photo's thumbnail and its larger view, decoded off the main
    /// actor through ImageIO at the size shown and kept for the window's life, so reopening the gallery or scrolling
    /// it decodes nothing again. A file that cannot be decoded is remembered as failed and drawn as a placeholder.
    @MainActor @Observable
    public final class StylePhotoImages {
        /// The pixels a thumbnail must cover: the gallery's 160 by 110 point cells (`StylePhotoThumbnail.size`) at 2x,
        /// for a Retina display.
        nonisolated static let thumbnailCover = (width: 320, height: 220)
        /// The longest side of the larger view in pixels.
        nonisolated static let largePixels = 1600

        public private(set) var thumbnails: [URL: NSImage] = [:]
        public private(set) var larges: [URL: NSImage] = [:]
        /// The files that could not be decoded.
        public private(set) var failed: Set<URL> = []
        @ObservationIgnored private var loading: [String: Task<Void, Never>] = [:]

        public init() {}

        /// Decodes `url`'s thumbnail unless it is cached, failed or already loading; returns when it is done.
        public func loadThumbnail(_ url: URL) async {
            await load(url, pixels: nil, key: "t:\(url.path)") { image in
                self.thumbnails[url] = image
            }
        }

        /// Decodes `url` at the larger view's size unless it is cached; returns when it is done.
        public func loadLarge(_ url: URL) async {
            await load(url, pixels: StylePhotoImages.largePixels, key: "l:\(url.path)") { image in
                self.larges[url] = image
            }
        }

        /// Decodes `url` with its longest side at most `pixels`, or, for `nil`, at the size that covers a thumbnail.
        private func load(_ url: URL, pixels: Int?, key: String, store: @escaping (NSImage) -> Void) async {
            if let running = loading[key] {
                await running.value
                return
            }
            guard !failed.contains(url) else { return }
            if pixels == nil, thumbnails[url] != nil { return }
            if pixels != nil, larges[url] != nil { return }
            let task = Task {
                let decoded = await Task.detached(priority: .userInitiated) {
                    StylePhotoImages.decode(url, maximumPixels: pixels)
                }.value
                if let decoded {
                    store(NSImage(cgImage: decoded, size: .zero))
                } else {
                    failed.insert(url)
                }
            }
            loading[key] = task
            await task.value
            loading[key] = nil
        }

        /// The image at `url`, turned upright and scaled so its longest side is at most `maximumPixels`, or, for `nil`,
        /// so it covers `thumbnailCover` when drawn to fill it (`coveringLongSide`).
        nonisolated static func decode(_ url: URL, maximumPixels: Int?) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let longSide: Int
            if let maximumPixels {
                longSide = maximumPixels
            } else {
                guard
                    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                    let width = properties[kCGImagePropertyPixelWidth] as? Int,
                    let height = properties[kCGImagePropertyPixelHeight] as? Int
                else { return nil }
                // Orientations 5 to 8 turn the image a quarter, so its upright width is its stored height.
                let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
                let turned = (5...8).contains(orientation)
                longSide = coveringLongSide(width: turned ? height : width, height: turned ? width : height)
            }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longSide,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }

        /// The longest side, in pixels, of an upright image `width` by `height` scaled so it covers `thumbnailCover`
        /// when drawn to fill it: a portrait photo's width and a wide one's height each reach the cell's. Never more
        /// than the image's own longest side.
        nonisolated static func coveringLongSide(width: Int, height: Int) -> Int {
            guard width > 0, height > 0 else { return thumbnailCover.width }
            let scale = max(
                Double(thumbnailCover.width) / Double(width), Double(thumbnailCover.height) / Double(height))
            let longest = max(width, height)
            return min(longest, Int((Double(longest) * scale).rounded(.up)))
        }
    }
#endif
