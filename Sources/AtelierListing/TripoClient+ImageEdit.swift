#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// Tripo's image edit, `POST /v3/generation/image-to-image` (decision 1338): the photo uploaded, the words sent as
    /// the `prompt`, the task polled until it ends, and its image downloaded at once and written as a PNG whatever
    /// format Tripo sent. Documented and not yet run: the owner's paid trial comes first.
    extension TripoClient: PhotoEditing {
        /// Tripo's documented edit models that are not retired, each with its price on Tripo's pricing page. A model
        /// outside this table has no known price, so it cannot be asked for.
        public enum EditModel: String, Sendable, CaseIterable {
            case seedreamV5 = "seedream_v5"
            case banana
            case banana2
            case bananaPro = "banana_pro"
            case chatImage2 = "chat_image_2"
            case chatImage25Flare = "chat_image_2.5_flare"
            case chatImage25Sunburst = "chat_image_2.5_sunburst"

            /// What one edit costs at 1K or less, and at 2K too for every model but `banana`, which has no 2K price.
            public var price: Money {
                let dollars =
                    switch self {
                    case .seedreamV5, .banana: "0.05"
                    case .banana2, .chatImage2, .chatImage25Flare, .chatImage25Sunburst: "0.10"
                    case .bananaPro: "0.15"
                    }
                return Money(amount: Decimal(string: dollars)!, currency: "USD")
            }

            /// The `size` sent: 1K for `banana`, whose default of 2048 by 2048 has no price; `nil` for the rest, whose
            /// default of 2K costs what 1K does.
            var size: String? { self == .banana ? "1024x1024" : nil }
        }

        /// The model that edits unless another is chosen: Tripo's own default.
        public static let editModel = EditModel.seedreamV5
        /// The largest edited image downloaded, 20 MB: the most Tripo takes back for the generation.
        public static let maximumEditBytes: Int64 = 20 * 1024 * 1024

        public var model: String { editModel.rawValue }

        public func estimate() -> Money { editModel.price }

        public func submit(photo: URL, instruction: String) async throws(GenerationError) -> SubmittedGeneration {
            let image = try Self.photo(at: photo)
            let key = try await self.key()
            let token = try await upload(image.data, filename: "photo.\(image.ext)", mime: image.mime, key: key)
            var request: [String: Any] = ["input": token, "prompt": instruction, "model": editModel.rawValue]
            if let size = editModel.size { request["size"] = size }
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
            do {
                // The key is not sent with the image's address.
                try await transport.download(url, to: received, maximumBytes: Self.maximumEditBytes) { _ in }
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
            let charged = Self.chargedCost(in: data)
            return EditedPhoto(
                file: file, taskID: task.taskID, cost: charged ?? estimate(), costIsEstimate: charged == nil)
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
