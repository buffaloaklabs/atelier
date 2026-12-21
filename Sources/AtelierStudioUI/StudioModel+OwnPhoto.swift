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

        /// The owner's own photos, chosen, dropped or pasted on the open import's sheet (decision 1280): added after
        /// the offer's photos, which stay, and the first added selected; with no offer yet, offered alone.
        func addOwnListingPhotos(_ urls: [URL]) {
            guard let id = openListingRowID, let job = listingJobs[id], let row = listingRow(id) else { return }
            let hadOffer = if case .offer = row.phase { true } else { false }
            runListing(id) { studio in
                let offer = await job.offer(adding: urls)
                guard studio.listingRow(id) != nil else { return }
                studio.updateListingRow(id) {
                    if let offer {
                        $0.problem = nil
                        $0.phase = .offer(offer, selected: offer.preselected ?? 0)
                    } else {
                        $0.problem = hadOffer ? Self.ownPhotoRefused : Self.droppedPhotosRefused
                    }
                }
            }
        }

        /// Image data pasted on the open import's sheet: written as a PNG into its folder's `dropped-photos/`, then
        /// added as a file is (decision 1280).
        func pasteOwnListingPhoto(_ data: Data) {
            guard let id = openListingRowID, let row = listingRow(id) else { return }
            let folder = row.workFolder.appending(path: "dropped-photos")
            let file = folder.appending(path: "pasted-\(UUID().uuidString).png")
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                Self.writePNG(data, to: file)
            else {
                updateListingRow(id) { $0.problem = Self.ownPhotoRefused }
                return
            }
            addOwnListingPhotos([file])
        }

        /// `data`'s first image written to `file` as a PNG through ImageIO; `false` when it is not an image.
        nonisolated static func writePNG(_ data: Data, to file: URL) -> Bool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
                let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                let destination = CGImageDestinationCreateWithURL(
                    file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
    }
#endif
