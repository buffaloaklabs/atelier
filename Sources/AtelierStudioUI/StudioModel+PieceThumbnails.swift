#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// Where the sidebar's thumbnails are looked for (decision 1395): the house's pieces and images, and the product
        /// catalog the listing services hold.
        var pieceThumbnailSources: PieceThumbnailSources {
            PieceThumbnailSources(pieces: pieceCatalog, images: surfaceImageLibrary, catalog: listingServices?.catalog)
        }

        /// Loads one piece's thumbnail, for its row while the row is on screen.
        func loadPieceThumbnail(_ piece: Piece) async {
            await pieceThumbnails.load(piece, from: pieceThumbnailSources)
        }

        /// Loads the thumbnail of every piece in an open kind group and waits for them, for `--screenshot`.
        func preparePieceThumbnails() async {
            let shown = pieceGroups.filter { isKindGroupExpanded($0.kind) }.flatMap(\.pieces)
            let sources = pieceThumbnailSources
            let thumbnails = pieceThumbnails
            await withTaskGroup(of: Void.self) { group in
                for piece in shown {
                    group.addTask { await thumbnails.load(piece, from: sources) }
                }
            }
            await thumbnails.waitForLoads()
        }
    }

    extension StudioLaunch {
        /// Where a launch keeps drawn model thumbnails (decision 1395): `cache/piece-thumbnails/` in the data
        /// directory, never in the house, which iCloud would carry to the other Mac; none for `--fixture-house`, so
        /// no screenshot's made-up models are kept among the owner's.
        static func pieceThumbnailFolder(
            for options: StudioLaunchOptions, environment: [String: String] = ProcessInfo.processInfo.environment
        ) -> URL? {
            guard options.fixtureHouse == nil else { return nil }
            return DataDirectory.url(environment: environment).appending(
                path: "cache/piece-thumbnails", directoryHint: .isDirectory)
        }
    }
#endif
