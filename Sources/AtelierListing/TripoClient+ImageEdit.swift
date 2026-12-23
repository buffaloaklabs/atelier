#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Tripo's image edit, `POST /v3/generation/image-to-image` (decision 1338): the photo uploaded, the words sent as
    /// the `prompt`, the task polled until it ends, and its image downloaded at once and written as a PNG whatever
    /// format Tripo sent. The image is larger than the photo as a rule, in the photo's own shape (decision 1340).
    extension TripoClient: PhotoEditing {
        /// The edit models Drawing Room can ask for, each with its price on Tripo's pricing page. A model outside this
        /// table has no known price and size here, so it cannot be asked for.
        public enum EditModel: String, Sendable, CaseIterable {
            case seedreamV5 = "seedream_v5"
            case chatImage2 = "chat_image_2"
            case chatImage25Flare = "chat_image_2.5_flare"
            case chatImage25Sunburst = "chat_image_2.5_sunburst"

            /// What one edit costs at the size and quality sent: up to 2K, and for the `chat_image` models at `low` or
            /// `medium` quality only, since `high` and above cost more.
            public var price: Money {
                Money(amount: Decimal(string: self == .seedreamV5 ? "0.05" : "0.10")!, currency: "USD")
            }

            /// The `quality` sent: `medium` for the `chat_image` models, which costs what their default of `low` does;
            /// `nil` for `seedream_v5`, which refuses the field.
            var quality: String? { self == .seedreamV5 ? nil : "medium" }

            /// The pixels asked of `seedream_v5`, those of its default of 2048 by 2048; it takes 3.69 to 10.40 million.
            static let seedreamPixels = 2048 * 2048
            /// The longest shape `seedream_v5` makes, 16 to 1.
            static let seedreamLongestRatio = 16
            /// The long edge asked of a `chat_image` model: the longest of its 2K presets, so the price is 2K's.
            static let chatImageLongEdge = 2048
            /// The longest shape a `chat_image` model makes, 3 to 1.
            static let chatImageLongestRatio = 3
            /// Both edges of a `chat_image` model's image are multiples of this.
            static let chatImageEdgeStep = 16

            /// The `size` sent for a photo shown at `width` by `height` pixels: the photo's own shape, or the nearest
            /// the model makes, since with no size every edit comes back square.
            func size(forWidth width: Int, height: Int) -> (width: Int, height: Int) {
                let long = max(width, height, 1)
                let short = max(min(width, height), 1)
                let edges: (long: Int, short: Int)
                switch self {
                case .seedreamV5:
                    let ratio = min(Double(long) / Double(short), Double(Self.seedreamLongestRatio))
                    let longEdge = Int((Double(Self.seedreamPixels) * ratio).squareRoot())
                    edges = (longEdge, Self.shortEdge(longEdge, long, short, longestRatio: Self.seedreamLongestRatio))
                case .chatImage2, .chatImage25Flare, .chatImage25Sunburst:
                    let exact = Self.shortEdge(
                        Self.chatImageLongEdge, long, short, longestRatio: Self.chatImageLongestRatio)
                    let step = Self.chatImageEdgeStep
                    edges = (Self.chatImageLongEdge, (exact + step - 1) / step * step)
                }
                return width >= height ? (edges.long, edges.short) : (edges.short, edges.long)
            }

            /// The short edge that keeps a photo's `long` to `short` shape beside `longEdge`, rounded up so the shape is
            /// never longer than `longestRatio`.
            private static func shortEdge(_ longEdge: Int, _ long: Int, _ short: Int, longestRatio: Int) -> Int {
                max((longEdge * short + long - 1) / long, (longEdge + longestRatio - 1) / longestRatio)
            }
        }

        /// The model that edits unless another is chosen: Tripo's own default, which kept the product as it was in the
        /// owner's paid trial, at half the other's price (decision 1340).
        public static let editModel = EditModel.seedreamV5
        /// The largest edited image downloaded, 20 MB: the most Tripo takes back for the generation.
        public static let maximumEditBytes: Int64 = 20 * 1024 * 1024

        /// How often the edited image's download is tried in all, as long between tries as between status checks
        /// (decision 1421).
        static let editDownloadTries = 3

        public var model: String { editModel.rawValue }

        public func estimate() -> Money { editModel.price }

        public func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
            let image = try Self.photo(at: photo)
            guard let shown = VisionSubjectIsolator.uprightSize(photo) else {
                throw .unsuitablePhoto("its size could not be read")
            }
            let key = try await self.key()
            let token = try await upload(image.data, filename: "photo.\(image.ext)", mime: image.mime, key: key)
            let size = editModel.size(forWidth: shown.width, height: shown.height)
            var request: [String: Any] = [
                "input": token, "prompt": instruction, "model": editModel.rawValue,
                "size": "\(size.width)x\(size.height)",
            ]
            if let quality = editModel.quality { request["quality"] = quality }
            return try await createTask("generation/image-to-image", request: request, key: key)
        }

        public func waitForEdit(_ task: SubmittedGeneration, into folder: URL) async throws(GenerationError)
            -> EditedPhoto
        {
            let data = try await poll(task) { _ in }
            guard let link = (data["output"] as? [String: Any])?["generated_image_url"] as? String else {
                throw .downloadFailed("Tripo's finished task has no `output.generated_image_url`.")
            }
            // The address is signed, so no error shows it.
            guard let url = URL(string: link), url.scheme == "https" else {
                throw .downloadFailed("Tripo's `output.generated_image_url` is not an https address.")
            }
            let received = folder.appending(path: "edited.download")
            let file = folder.appending(path: "edited.png")
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw .downloadFailed(error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: received) }
            do throws(TransportError) {
                try await downloadEdit(url, to: received)
            } catch {
                if error == .canceled { throw .canceled }
                if case .tooLarge = error {
                    throw .downloadFailed("The edited image is larger than 20 MB, so it was not downloaded.")
                }
                throw .downloadFailed(error.description.replacingOccurrences(of: link, with: "[address]"))
            }
            guard let image = Self.wholeImage(at: received) else {
                throw .downloadFailed("What Tripo sent is not an image that can be read.")
            }
            guard Self.writePNG(image, to: file) else {
                try? FileManager.default.removeItem(at: file)
                throw .downloadFailed("The edited image could not be written as a PNG.")
            }
            let (cost, source) = editCost(in: data)
            return EditedPhoto(file: file, taskID: task.taskID, cost: cost, costSource: source)
        }

        /// Downloads the edited image, trying again after a failure that may pass, `editDownloadTries` times in all: its
        /// address stays valid for a while, and nothing else could fetch the image later (decision 1421).
        private func downloadEdit(_ url: URL, to file: URL) async throws(TransportError) {
            for _ in 1..<Self.editDownloadTries {
                do throws(TransportError) {
                    // The key is not sent with the image's address.
                    return try await transport.download(url, to: file, maximumBytes: Self.maximumEditBytes) { _ in }
                } catch {
                    guard Self.isTransient(error) else { throw error }
                }
                do {
                    try await Task.sleep(for: pollInterval)
                } catch {
                    throw .canceled
                }
            }
            try await transport.download(url, to: file, maximumBytes: Self.maximumEditBytes) { _ in }
        }

        /// What one of Tripo's credits is worth, by its billing page: $0.01.
        static let dollarsPerCredit = Decimal(string: "0.01")!

        /// What a finished edit cost: its `cost_amount`, else its `credits_consumed` in dollars, else the estimate.
        private func editCost(in data: [String: Any]) -> (Money, EditedPhoto.CostSource) {
            if let charged = Self.chargedCost(in: data) { return (charged, .amount) }
            if let credits = (data["credits_consumed"] as? NSNumber)?.decimalValue, credits >= 0 {
                return (Money(amount: credits * Self.dollarsPerCredit, currency: "USD"), .credits)
            }
            return (estimate(), .estimate)
        }

        /// The first image in the file, when all of it is there.
        private static func wholeImage(at file: URL) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
            else { return nil }
            return image
        }

        private static func writePNG(_ image: CGImage, to file: URL) -> Bool {
            guard
                let destination = CGImageDestinationCreateWithURL(
                    file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
    }
#endif
