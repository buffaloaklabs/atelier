#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Observation
    import UniformTypeIdentifiers

    /// One row's thumbnail, observed on its own, so an image arriving redraws only its row (decision 1022).
    @MainActor
    @Observable
    final class SuggestionThumbnailSlot {
        fileprivate(set) var image: CGImage?
        /// The last load ended without an image and nothing more is asked for; the larger photo says so.
        fileprivate(set) var hasFailed = false
        /// A screenshot launch asks for the photo opened larger (`--suggest-photo`), before or after its row shows.
        var opensLarger = false
    }

    /// Suggest…'s thumbnails for the session (decisions 1012, 1013, 1016, 1017 and 1021), held in memory only: no file,
    /// no URL cache and nothing under the data directory, so a source whose terms keep no photos is kept to them.
    ///
    /// A row asks for its thumbnail when it comes on screen (`want`) and lets it go when it leaves (`release`), which
    /// gives up its place in line or cancels its load. A canceled load still counts as in flight until its task ends,
    /// so at most `maximumInFlight` run at once, and bytes it had already received are decoded and kept. The rest wait
    /// in the order asked; the loader paces each source on top of that. A load that sent no request (`notTried`), for a
    /// row still on screen, goes back to the front of the line once.
    ///
    /// The bytes are checked before they are decoded: a type other than JPEG, PNG, HEIC, WebP or AVIF, more than
    /// `maximumSourcePixels` on a side or more than `maximumSourceArea` in all, is refused. They are decoded off the main actor through ImageIO to at most
    /// `maximumPixelSize` on the long side, and only the decoded image is kept, at most `capacity` of them, the least
    /// recently shown let go first. A thumbnail that fails to load or decode is remembered and not asked for again while
    /// the sheet is up; `forgetFailures()`, when a sheet opens, lets it be asked once more. `cancelAll()`, when the sheet
    /// closes, empties the line and cancels every load.
    ///
    /// `enlarged` holds the photos opened larger with a click (decision 1540): a cache of its own over the same loader,
    /// so under the same terms, hosts and pace. It decodes to `enlargedPixelSize` and keeps an image only while it is
    /// open, so each click reads the source's terms again.
    @MainActor
    final class SuggestionThumbnailCache {
        nonisolated static let maximumInFlight = 4
        /// A 56-point thumbnail at 2x, with room to spare.
        nonisolated static let maximumPixelSize = 128
        /// The larger photo's long side: `SuggestionLargerPhoto.side` at 2x.
        nonisolated static let enlargedPixelSize = 720
        /// The most pixels a source image may have on a side before it is decoded at all.
        nonisolated static let maximumSourcePixels = 8_000
        /// The most pixels a source image may have in all: 40 megapixels.
        nonisolated static let maximumSourceArea = 40_000_000
        /// The image types a thumbnail may be: what product photos are.
        nonisolated static let allowedTypes: Set<String> = [
            UTType.jpeg.identifier, UTType.png.identifier, UTType.heic.identifier, UTType.webP.identifier,
            "public.avif",
        ]

        private(set) var failed: Set<SuggestionThumbnailRequest> = []
        let capacity: Int
        /// The long side images are decoded to at most.
        let pixelSize: Int
        /// The larger photos' cache; `nil` in that cache itself.
        let enlarged: SuggestionThumbnailCache?
        private var images: [SuggestionThumbnailRequest: CGImage] = [:]
        private var slots: [SuggestionThumbnailRequest: SuggestionThumbnailSlot] = [:]
        private var loader: (any SuggestionThumbnailLoading)?
        private var waiting: [SuggestionThumbnailRequest] = []
        private var running: [SuggestionThumbnailRequest: Task<Void, Never>] = [:]
        /// Loads under way whose row has left: canceled, counted until their task ends.
        private var releasedRunning: Set<SuggestionThumbnailRequest> = []
        /// Loads that came back `notTried` with their row on screen and were put back in line once.
        private var retried: Set<SuggestionThumbnailRequest> = []
        /// Loads canceled when their row left and wanted again before they ended: put back in line whatever `retried`
        /// says, since the cancel was ours.
        private var wantedAgain: Set<SuggestionThumbnailRequest> = []
        /// The kept images, the least recently shown first.
        private var order: [SuggestionThumbnailRequest] = []

        init(capacity: Int = 200) {
            self.capacity = capacity
            pixelSize = Self.maximumPixelSize
            enlarged = SuggestionThumbnailCache(larger: ())
        }

        /// The larger photos' cache. One is open at a time; a second may open before the first has closed.
        private init(larger: Void) {
            capacity = 2
            pixelSize = Self.enlargedPixelSize
            enlarged = nil
        }

        /// A cache of `pixelSize` images with none larger: an interview's photos (decision 2155).
        init(capacity: Int, pixelSize: Int) {
            self.capacity = capacity
            self.pixelSize = pixelSize
            enlarged = nil
        }

        /// The loader the next loads go through; `nil` loads nothing and asks for nothing. Setting it leaves the cache's
        /// images as they are.
        func setLoader(_ loader: (any SuggestionThumbnailLoading)?) {
            self.loader = loader
            enlarged?.setLoader(loader)
            pump()
        }

        /// Whether a loader is set.
        var hasLoader: Bool { loader != nil }

        /// Keeps `image`, decoded already by another cache, for `request`: a saved suggestion's row starts from the
        /// image Suggest… showed (decision 1032).
        func adopt(_ image: CGImage, for request: SuggestionThumbnailRequest) {
            keep(image, for: request)
        }

        /// The row's slot, which its view observes.
        func slot(for request: SuggestionThumbnailRequest) -> SuggestionThumbnailSlot {
            if let slot = slots[request] { return slot }
            let slot = SuggestionThumbnailSlot()
            slot.image = images[request]
            slots[request] = slot
            return slot
        }

        /// The decoded image, or `nil` while it loads, when it failed, or before it is asked for.
        func image(for request: SuggestionThumbnailRequest) -> CGImage? {
            images[request]
        }

        /// How many loads run now, canceled ones still unwinding included, and how many wait.
        var inFlight: Int { running.count }
        var queued: Int { waiting.count }

        /// A row came on screen: its thumbnail joins the line unless it is kept, failed, loading or waiting already, or
        /// no loader is set. A load still unwinding after its row left is wanted again.
        func want(_ request: SuggestionThumbnailRequest) {
            if images[request] != nil {
                order.removeAll { $0 == request }
                order.append(request)
                return
            }
            guard loader != nil, !failed.contains(request) else { return }
            if running[request] != nil {
                if releasedRunning.remove(request) != nil { wantedAgain.insert(request) }
                return
            }
            guard !waiting.contains(request) else { return }
            waiting.append(request)
            pump()
        }

        /// The larger photo was opened: asked for as `want` does, once more after a failure, since the click asks.
        func open(_ request: SuggestionThumbnailRequest) {
            failed.remove(request)
            retried.remove(request)
            slots[request]?.hasFailed = false
            want(request)
        }

        /// The sources' terms may have changed: every larger photo open is dropped and asked for again.
        func askAgain() {
            for request in Array(images.keys) {
                drop(request)
                open(request)
            }
        }

        private func drop(_ request: SuggestionThumbnailRequest) {
            images[request] = nil
            slots[request]?.image = nil
            order.removeAll { $0 == request }
        }

        /// A row left the screen: its place in line is given up and its load canceled. The load's slot is freed when its
        /// task ends, and a canceled load is not a failure, so the row loads again if it comes back. A larger photo is
        /// let go when it closes.
        func release(_ request: SuggestionThumbnailRequest) {
            if enlarged == nil { drop(request) }
            waiting.removeAll { $0 == request }
            if let task = running[request] {
                releasedRunning.insert(request)
                wantedAgain.remove(request)
                task.cancel()
            }
        }

        /// A sheet opened: the failures remembered so far may be asked for again (decision 1013).
        func forgetFailures() {
            failed = []
            retried = []
            for slot in slots.values { slot.hasFailed = false }
            enlarged?.forgetFailures()
        }

        /// The sheet closed: the line emptied, every load canceled and the loader let go. The images stay for the
        /// session.
        func cancelAll() {
            waiting = []
            for (request, task) in running {
                releasedRunning.insert(request)
                task.cancel()
            }
            wantedAgain = []
            loader = nil
            // The rows' views go with the sheet; the images stay, and a new slot starts from them.
            slots = [:]
            if let enlarged {
                enlarged.cancelAll()
            } else {
                images = [:]
                order = []
            }
        }

        /// Waits until no load runs, for tests and screenshots.
        func waitForLoads() async {
            while let task = running.values.first {
                await task.value
            }
        }

        /// Starts loads from the front of the line while fewer than `maximumInFlight` run.
        private func pump() {
            guard let loader else { return }
            while running.count < Self.maximumInFlight, !waiting.isEmpty {
                let request = waiting.removeFirst()
                let pixelSize = pixelSize
                running[request] = Task { [weak self] in
                    let result = await loader.load(request)
                    var decoded: CGImage?
                    if case .loaded(let data) = result {
                        decoded = await Task.detached(priority: .userInitiated) {
                            SuggestionThumbnailCache.decode(data, pixelSize: pixelSize)
                        }.value
                    }
                    self?.finish(request, result: result, image: decoded)
                }
            }
        }

        private func finish(_ request: SuggestionThumbnailRequest, result: SuggestionThumbnailResult, image: CGImage?) {
            running[request] = nil
            let left = releasedRunning.remove(request) != nil
            let again = wantedAgain.remove(request) != nil
            if let image {
                // Kept even when its row has left: it is in memory already, and asking again would fetch it twice. A
                // larger photo closed meanwhile is not.
                if enlarged != nil || !left { keep(image, for: request) }
            } else {
                switch result {
                case .loaded, .failed:
                    failed.insert(request)
                    slots[request]?.hasFailed = true
                case .notTried:
                    if again, loader != nil {
                        // Our own cancel, and the row is back: not counted against its one retry.
                        waiting.insert(request, at: 0)
                    } else if !left, loader != nil, !retried.contains(request) {
                        retried.insert(request)
                        waiting.insert(request, at: 0)
                    } else if !left {
                        slots[request]?.hasFailed = true
                    }
                }
            }
            pump()
        }

        private func keep(_ image: CGImage, for request: SuggestionThumbnailRequest) {
            images[request] = image
            slots[request]?.image = image
            order.removeAll { $0 == request }
            order.append(request)
            while order.count > capacity {
                let dropped = order.removeFirst()
                images[dropped] = nil
                slots[dropped]?.image = nil
            }
        }

        /// The image in `data`, turned upright, its long side at most `pixelSize`; `nil` when it is not an image,
        /// is not one of `allowedTypes`, or has more than `maximumSourcePixels` on a side, all read from its header
        /// before any pixel is decoded.
        nonisolated static func decode(_ data: Data, pixelSize: Int = maximumPixelSize) -> CGImage? {
            let hints: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithData(data as CFData, hints as CFDictionary),
                CGImageSourceGetCount(source) > 0,
                let type = CGImageSourceGetType(source) as String?, allowedTypes.contains(type),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, hints as CFDictionary)
                    as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int,
                width > 0, height > 0, width <= maximumSourcePixels, height <= maximumSourcePixels,
                width * height <= maximumSourceArea
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixelSize,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }
#endif
