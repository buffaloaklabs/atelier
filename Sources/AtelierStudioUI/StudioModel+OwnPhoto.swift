#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    extension StudioModel {
        /// The words when none of the owner's files could be added to an offer (decision 1280).
        static let ownPhotoRefused = "That file couldn't be used to generate a model."
        /// The words when none of the dropped files could make an offer, with none before them.
        static let droppedPhotosRefused = "None of the dropped files could be used to generate a model."

        /// Whether a row in `phase` takes the owner's photos (decision 1280): an offer, or a row with no offer yet,
        /// whose page had no photos or could not be read. Never while the model is sought, generated or placed.
        nonisolated static func acceptsOwnPhotos(_ phase: ListingRow.Phase) -> Bool {
            switch phase {
            case .offer, .failed: true
            case .review(_, let search?):
                if case .none = search.result { true } else { false }
            default: false
            }
        }

        /// Whether an addition that started in `start` may still land on a row now in `current`: an offer's only on
        /// an offer, and one made with no offer on a row that still takes the owner's photos.
        nonisolated static func ownPhotosMayLand(startedIn start: ListingRow.Phase, now current: ListingRow.Phase)
            -> Bool
        {
            if case .offer = start {
                if case .offer = current { return true }
                return false
            }
            return acceptsOwnPhotos(current)
        }

        /// The owner's own photos, chosen, dropped or pasted on the open import's sheet (decision 1280): added after
        /// the offer's photos, which stay, and the first added selected; with no offer yet, offered alone. `false`, and
        /// nothing done, when the row does not take photos now.
        @discardableResult
        func addOwnListingPhotos(_ urls: [URL]) -> Bool {
            runOwnPhotoAddition { urls }
        }

        /// Image data pasted on the open import's sheet: written as a PNG into its folder's `dropped-photos/` off the
        /// main actor, added as a file is, and that first copy deleted once the import has its own (decision 1280).
        @discardableResult
        func pasteOwnListingPhoto(_ data: Data) -> Bool {
            guard let id = openListingRowID, let row = listingRow(id) else { return false }
            let file = row.workFolder.appending(path: "dropped-photos/pasted-\(UUID().uuidString).png")
            return runOwnPhotoAddition(cleanup: [file]) {
                await Task.detached { Self.writePNG(data, to: file) ? [file] : nil }.value
            }
        }

        /// Runs one addition on the open row: `files` gives the files to add, or `nil` when there is nothing usable;
        /// `cleanup` is deleted once the job has its copies. The row counts the addition while it runs, so Generate
        /// waits, and its result lands only while the row is still where it started.
        private func runOwnPhotoAddition(
            cleanup: [URL] = [], files: @escaping @Sendable () async -> [URL]?
        ) -> Bool {
            guard let id = openListingRowID, let job = listingJobs[id], let row = listingRow(id),
                Self.acceptsOwnPhotos(row.phase)
            else { return false }
            let start = row.phase
            let hadOffer = if case .offer = start { true } else { false }
            updateListingRow(id) { $0.addingOwnPhotos += 1 }
            runListing(id) { studio in
                let offer: GenerationOffer?
                if let urls = await files() {
                    offer = await job.offer(adding: urls)
                } else {
                    offer = nil
                }
                for file in cleanup { try? FileManager.default.removeItem(at: file) }
                guard let current = studio.listingRow(id) else { return }
                let lands = Self.ownPhotosMayLand(startedIn: start, now: current.phase)
                studio.updateListingRow(id) {
                    $0.addingOwnPhotos = max(0, $0.addingOwnPhotos - 1)
                    guard lands else { return }
                    if let offer {
                        $0.problem = nil
                        $0.phase = .offer(offer, selected: offer.preselected ?? 0)
                    } else {
                        $0.problem = hadOffer ? Self.ownPhotoRefused : Self.droppedPhotosRefused
                    }
                }
                studio.listingPhotoChosen(in: id)
            }
            return true
        }

        /// `data`'s first image written to `file` as a PNG through ImageIO, its pixels upright, its folder made;
        /// `false` when it is not an image.
        nonisolated static func writePNG(_ data: Data, to file: URL) -> Bool {
            try? FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
                let image = uprightImage(source),
                let destination = CGImageDestinationCreateWithURL(
                    file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }

        /// The source's first image at its full size, turned as its EXIF orientation says, which a PNG written from it
        /// does not carry.
        private nonisolated static func uprightImage(_ source: CGImageSource) -> CGImage? {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            guard let orientation = properties?[kCGImagePropertyOrientation] as? Int, orientation != 1,
                let width = properties?[kCGImagePropertyPixelWidth] as? Int,
                let height = properties?[kCGImagePropertyPixelHeight] as? Int
            else { return CGImageSourceCreateImageAtIndex(source, 0, nil) }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }
#endif
