#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Observation

    /// Stored images decoded for the window (decision 826): the finish sheet's and the piece sheet's thumbnails and the
    /// canvas's rugs (decision 828). Each file is decoded once, off the main actor, to at most `maximumPixelSize` on its
    /// long side, and kept by its name; a view asks with `image(for:in:)`, which starts the decode and answers `nil`
    /// until it is done, and redraws when it is, since the cache is observed. A file not in `images/` is remembered as
    /// missing until `forgetMissing` lets it be tried again, after iCloud Drive was asked for it.
    @MainActor
    @Observable
    final class SurfaceImageCache {
        nonisolated static let maximumPixelSize = 2048

        private(set) var images: [String: CGImage] = [:]
        private(set) var missing: Set<String> = []
        @ObservationIgnored private var pending: Set<String> = []
        @ObservationIgnored private var decodes: [Task<Void, Never>] = []

        init() {}

        /// The decoded image, or `nil` while it decodes or when its file is missing or unreadable.
        func image(for image: SurfaceImage, in library: SurfaceImageLibrary) -> CGImage? {
            let name = image.fileName
            if let decoded = images[name] { return decoded }
            guard !pending.contains(name), !missing.contains(name) else { return nil }
            pending.insert(name)
            let file = library.fileURL(for: image)
            decodes.append(
                Task { [weak self] in
                    let decoded: CGImage? = await Task.detached(priority: .userInitiated) {
                        guard case .success(let url) = file else { return nil }
                        return SurfaceImageCache.decode(url)
                    }.value
                    guard let self else { return }
                    self.pending.remove(name)
                    if let decoded {
                        self.images[name] = decoded
                    } else {
                        self.missing.insert(name)
                    }
                })
            return nil
        }

        /// Whether `image`'s file was looked for and not found or not read.
        func isMissing(_ image: SurfaceImage) -> Bool { missing.contains(image.fileName) }

        /// Lets a missing image be looked for again.
        func forgetMissing(_ image: SurfaceImage) {
            missing.remove(image.fileName)
        }

        /// Waits for every decode started so far, and any they lead to.
        func waitForDecodes() async {
            while !decodes.isEmpty {
                let started = decodes
                decodes = []
                for decode in started { await decode.value }
            }
        }

        /// The image at `url`, its long side at most `maximumPixelSize`.
        nonisolated static func decode(_ url: URL) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }
#endif
