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
        /// The longest side of a thumbnail in pixels: twice the gallery's 150-point cells, for a Retina display.
        nonisolated static let thumbnailPixels = 320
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
            await load(url, pixels: StylePhotoImages.thumbnailPixels, key: "t:\(url.path)") { image in
                self.thumbnails[url] = image
            }
        }

        /// Decodes `url` at the larger view's size unless it is cached; returns when it is done.
        public func loadLarge(_ url: URL) async {
            await load(url, pixels: StylePhotoImages.largePixels, key: "l:\(url.path)") { image in
                self.larges[url] = image
            }
        }

        private func load(_ url: URL, pixels: Int, key: String, store: @escaping (NSImage) -> Void) async {
            if let running = loading[key] {
                await running.value
                return
            }
            guard !failed.contains(url) else { return }
            if pixels == StylePhotoImages.thumbnailPixels, thumbnails[url] != nil { return }
            if pixels == StylePhotoImages.largePixels, larges[url] != nil { return }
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

        /// The image at `url`, scaled so its longest side is at most `maximumPixels`, turned upright.
        nonisolated static func decode(_ url: URL, maximumPixels: Int) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixels,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }
#endif
