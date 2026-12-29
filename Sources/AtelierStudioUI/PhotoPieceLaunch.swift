#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// `--photo-piece`'s value (decision 2105): how far New Piece from a Photo… is taken over the listing script's
    /// services, with a made-up photo drawn at launch.
    enum PhotoPieceLaunch: String, Sendable, Equatable, CaseIterable {
        /// The sheet that asks for the photos.
        case choose
        /// The offer: with a script's `subjects`, of a made-up busy photo whose parts and reading are the script's.
        case offer
        /// The offer of a photo whose model an earlier import made.
        case made
        /// The offer of a photo another import is making a model from; the script's generator must be `running`.
        case making
        /// The model generated, before its placing step.
        case ready
        /// The piece sheet after the placing step, asking for the name, the kind and the size.
        case piece
        /// The piece sheet of a rug with the photo as its picture.
        case rug
    }

    extension StudioLaunchOptions {
        /// `--photo-piece` needs `--listing-script`, so no launch reaches a service, and what that needs; it excludes each
        /// mode and sheet a room's sheet does.
        func checkPhotoPieceOption() throws(ParseError) {
            guard photoPiece != nil else { return }
            if listingScript == nil { throw .conflicting("--photo-piece", "without --listing-script") }
            try checkRoomSheet("--photo-piece", besides: (closetSheet != nil, "--closet-sheet"))
        }
    }

    extension StudioLaunch {
        @MainActor static func runPhotoPiece(_ stop: PhotoPieceLaunch, model: StudioModel) async {
            model.openPhotoPiece()
            guard stop != .choose else { return }
            let folder = FileManager.default.temporaryDirectory.appending(
                path: StudioModel.listingFolderPrefix + "own-photo-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            do {
                let photo =
                    try StudioLaunch.scriptedListing?.busyPhoto(into: folder)
                    ?? ListingScriptAssets.ownPhoto(into: folder)
                if stop == .made || stop == .making {
                    guard let first = model.startPhotoPiece(files: [photo]) else { return }
                    await model.waitForListing(first)
                    model.confirmGeneration()
                    if stop == .made {
                        await model.waitForListing(first)
                    } else {
                        for _ in 0..<200 {
                            if case .generating(let progress)? = model.listingRow(first)?.phase, progress.fraction > 0 {
                                break
                            }
                            try? await Task.sleep(for: .milliseconds(10))
                        }
                    }
                }
                guard let id = model.startPhotoPiece(files: [photo]) else { return }
                await model.waitForListing(id)
                await model.waitForListingPrompt(id)
                switch stop {
                case .choose, .offer, .made, .making: break
                case .ready, .piece:
                    model.confirmGeneration()
                    await model.waitForListing(id)
                    model.openListingRow(id)
                    guard stop == .piece else { return }
                    model.continueToPlacing()
                    await model.waitForCapture()
                    await model.finishCapture()
                case .rug:
                    model.takeListingAsRug()
                    await model.rugPhotoTask?.value
                }
            } catch {
                model.notice = .init(message: "The made-up photo could not be drawn: \(error)")
            }
        }
    }
#endif
