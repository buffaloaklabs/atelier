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
    /// until it is done, and redraws when it is, since the cache is observed. At most `capacity` images are kept, the
    /// least recently asked for let go first.
    ///
    /// A file not in `images/` yet is remembered as missing, and while any is, the folder is looked at again every
    /// `recheckInterval`: another Mac's catalog or room can arrive before its image, and once the image is here the view
    /// redraws and decodes it. A file that is here but cannot be read is not looked for again.
    @MainActor
    @Observable
    final class SurfaceImageCache {
        nonisolated static let maximumPixelSize = 2048

        private(set) var images: [String: CGImage] = [:]
        private(set) var missing: Set<String> = []
        let capacity: Int
        let recheckInterval: Duration
        /// The kept images' names, the least recently asked for first.
        @ObservationIgnored private var order: [String] = []
        @ObservationIgnored private var decodes: [String: Task<Void, Never>] = [:]
        /// Files here that did not decode: not looked for again.
        @ObservationIgnored private var unreadable: Set<String> = []
        /// What each missing image is, and where it is looked for.
        @ObservationIgnored private var lookFor: [String: (image: SurfaceImage, library: SurfaceImageLibrary)] = [:]
        @ObservationIgnored private var recheck: Task<Void, Never>?

        init(capacity: Int = 24, recheckInterval: Duration = .seconds(5)) {
            self.capacity = capacity
            self.recheckInterval = recheckInterval
        }

        /// The decoded image, or `nil` while it decodes or when its file is missing or unreadable.
        func image(for image: SurfaceImage, in library: SurfaceImageLibrary) -> CGImage? {
            let name = image.fileName
            if let decoded = images[name] {
                order.removeAll { $0 == name }
                order.append(name)
                return decoded
            }
            guard decodes[name] == nil, !missing.contains(name), !unreadable.contains(name) else { return nil }
            let file = library.fileURL(for: image)
            decodes[name] = Task { [weak self] in
                let decoded: CGImage? = await Task.detached(priority: .userInitiated) {
                    guard case .success(let url) = file else { return nil }
                    return SurfaceImageCache.decode(url)
                }.value
                guard let self else { return }
                self.decodes[name] = nil
                if let decoded {
                    self.keep(decoded, as: name)
                } else if case .success = file {
                    self.unreadable.insert(name)
                } else {
                    self.missing.insert(name)
                    self.lookFor[name] = (image, library)
                    self.startRecheck()
                }
            }
            return nil
        }

        /// Whether `image`'s file was looked for and not found.
        func isMissing(_ image: SurfaceImage) -> Bool { missing.contains(image.fileName) }

        /// Lets a missing image be looked for again now.
        func forgetMissing(_ image: SurfaceImage) {
            missing.remove(image.fileName)
            lookFor[image.fileName] = nil
        }

        /// How many decodes are under way.
        var pendingDecodes: Int { decodes.count }

        /// Waits for every decode started so far, and any they lead to.
        func waitForDecodes() async {
            while let decode = decodes.values.first { await decode.value }
        }

        private func keep(_ image: CGImage, as name: String) {
            images[name] = image
            order.removeAll { $0 == name }
            order.append(name)
            while order.count > capacity {
                images[order.removeFirst()] = nil
            }
        }

        /// Looks for the missing files every `recheckInterval` until none is missing; one found is no longer missing,
        /// so the view that asked for it asks again and decodes it.
        private func startRecheck() {
            guard recheck == nil else { return }
            let interval = recheckInterval
            recheck = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: interval)
                    guard let self else { return }
                    for (name, entry) in self.lookFor {
                        guard case .success = entry.library.fileURL(for: entry.image) else { continue }
                        self.lookFor[name] = nil
                        self.missing.remove(name)
                    }
                    if self.lookFor.isEmpty {
                        self.recheck = nil
                        return
                    }
                }
            }
        }

        /// The image at `url`, its long side at most `maximumPixelSize`.
        nonisolated static func decode(_ url: URL, maximumPixelSize: Int = maximumPixelSize) -> CGImage? {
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
