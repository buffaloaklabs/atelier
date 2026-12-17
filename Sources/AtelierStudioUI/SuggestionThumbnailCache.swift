#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Observation

    /// Suggest…'s thumbnails for the session (decisions 1012 and 1013), held in memory only: no file, no URL cache and
    /// nothing under the data directory, so a source whose terms keep no photos is kept to them.
    ///
    /// A row asks for its thumbnail when it comes on screen (`want`) and lets it go when it leaves (`release`), which
    /// cancels its load or its place in line. At most `maximumInFlight` loads run at once, the rest waiting in the order
    /// asked; the loader paces each source on top of that. The bytes are decoded off the main actor through ImageIO to at
    /// most `maximumPixelSize` on the long side, and only the decoded image is kept, at most `capacity` of them, the least
    /// recently shown let go first. A thumbnail that fails to load or decode is remembered and not asked for again
    /// while the sheet is up; `forgetFailures()`, when a sheet opens, lets it be asked once more. `cancelAll()`, when
    /// the sheet closes, cancels every load and the line.
    @MainActor
    @Observable
    final class SuggestionThumbnailCache {
        nonisolated static let maximumInFlight = 4
        /// A 56-point thumbnail at 2x, with room to spare.
        nonisolated static let maximumPixelSize = 128

        private(set) var images: [SuggestionThumbnailRequest: CGImage] = [:]
        private(set) var failed: Set<SuggestionThumbnailRequest> = []
        let capacity: Int
        @ObservationIgnored private var loader: (any SuggestionThumbnailLoading)?
        @ObservationIgnored private var waiting: [SuggestionThumbnailRequest] = []
        @ObservationIgnored private var running: [SuggestionThumbnailRequest: (token: UUID, task: Task<Void, Never>)] =
            [:]
        /// The kept images, the least recently shown first.
        @ObservationIgnored private var order: [SuggestionThumbnailRequest] = []

        init(capacity: Int = 200) {
            self.capacity = capacity
        }

        /// The loader the next loads go through; `nil` loads nothing and asks for nothing. Setting it leaves the cache's
        /// images as they are.
        func setLoader(_ loader: (any SuggestionThumbnailLoading)?) {
            self.loader = loader
            pump()
        }

        /// The decoded image, or `nil` while it loads, when it failed, or before it is asked for.
        func image(for request: SuggestionThumbnailRequest) -> CGImage? {
            images[request]
        }

        /// How many loads run now, and how many wait.
        var inFlight: Int { running.count }
        var queued: Int { waiting.count }

        /// A row came on screen: its thumbnail joins the line unless it is kept, failed, loading or waiting already, or
        /// no loader is set.
        func want(_ request: SuggestionThumbnailRequest) {
            if images[request] != nil {
                order.removeAll { $0 == request }
                order.append(request)
                return
            }
            guard loader != nil, !failed.contains(request), running[request] == nil, !waiting.contains(request) else {
                return
            }
            waiting.append(request)
            pump()
        }

        /// A row left the screen: its place in line is given up and its load canceled. A canceled load is not a failure,
        /// so the row loads again if it comes back.
        func release(_ request: SuggestionThumbnailRequest) {
            waiting.removeAll { $0 == request }
            if let entry = running.removeValue(forKey: request) {
                entry.task.cancel()
                pump()
            }
        }

        /// A sheet opened: the failures remembered so far may be asked for again (decision 1013).
        func forgetFailures() {
            failed = []
        }

        /// The sheet closed: every load canceled, the line emptied and the loader let go. The images stay for the session.
        func cancelAll() {
            waiting = []
            for entry in running.values { entry.task.cancel() }
            running = [:]
            loader = nil
        }

        /// Waits until no load runs or waits, for tests and screenshots.
        func waitForLoads() async {
            while let entry = running.values.first {
                await entry.task.value
            }
        }

        /// Starts loads from the front of the line while fewer than `maximumInFlight` run.
        private func pump() {
            guard let loader else { return }
            while running.count < Self.maximumInFlight, !waiting.isEmpty {
                let request = waiting.removeFirst()
                let token = UUID()
                let task = Task { [weak self] in
                    let data = await loader.load(request)
                    let canceled = Task.isCancelled
                    var decoded: CGImage?
                    if let data, !canceled {
                        decoded = await Task.detached(priority: .userInitiated) {
                            SuggestionThumbnailCache.decode(data)
                        }.value
                    }
                    self?.finish(request, token: token, image: decoded, canceled: canceled || Task.isCancelled)
                }
                running[request] = (token, task)
            }
        }

        private func finish(_ request: SuggestionThumbnailRequest, token: UUID, image: CGImage?, canceled: Bool) {
            // A load released, or released and asked for again, is no longer this one.
            guard running[request]?.token == token else { return }
            running[request] = nil
            if let image {
                images[request] = image
                order.removeAll { $0 == request }
                order.append(request)
                while order.count > capacity { images[order.removeFirst()] = nil }
            } else if !canceled {
                failed.insert(request)
            }
            pump()
        }

        /// The image in `data`, turned upright, its long side at most `maximumPixelSize`; `nil` when it is not an image.
        nonisolated static func decode(_ data: Data) -> CGImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                CGImageSourceGetCount(source) > 0
            else { return nil }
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
