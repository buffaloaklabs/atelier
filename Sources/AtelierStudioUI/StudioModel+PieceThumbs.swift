#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Thumbs given to pieces in the headset (decision 2121). They change no layout: they are kept with the owner's
    /// taste, and suggestions lean on them.
    extension StudioModel {
        /// The pieces suggestions lean toward, the thumbs considered.
        var tastePieces: [Piece] { thumbs.tastePieces(pieces, house: thumbHouse) }

        private var thumbHouse: String { TasteHouseKey.of(houseName: houseName) }

        /// Remembers every product the changes have shown, since the headset may show one a moment longer than the Mac.
        private func rememberShownProducts() {
            for change in spoken.session?.changes ?? [] {
                for case .product(let product) in change.trail.results {
                    spoken.shownProducts[product.item.piece.id] = SpokenChanges.ShownProduct(
                        piece: product.item.piece, productID: product.item.candidate.product.id)
                }
            }
        }

        /// What the headset may give a thumb, and what has one; nothing where taste is not recorded. By piece, so it
        /// holds whichever scene the headset shows.
        private var shownThumbs: PieceThumbs {
            guard keepsRatings, let layout = spokenLayoutSession?.layout else { return PieceThumbs() }
            let placed = Set(layout.items.compactMap(\.pieceID))
            let shown = spoken.shownProducts.values.map(\.piece) + pieces.filter { placed.contains($0.id) }
            var said = PieceThumbs()
            for piece in Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
                .sorted(by: { $0.id < $1.id }).prefix(PieceThumbs.maximumPieces)
            {
                said.offered.append(piece.id)
                switch thumbs.thumbs[TasteThumbs.key(of: piece, house: thumbHouse)]?.isUp {
                case true?: said.up.append(piece.id)
                case false?: said.down.append(piece.id)
                case nil: break
                }
            }
            return said
        }

        /// Tells the headset of the thumbs when they are not what it was last told, or `always`.
        func sayThumbs(always: Bool = false) {
            guard spoken.session != nil, anchoredSession != nil, let viewer = anchoredViewerIfMade else { return }
            rememberShownProducts()
            let shown = shownThumbs
            guard always || shown != spoken.saidThumbs else { return }
            spoken.saidThumbs = shown
            let before = spokenSaying
            spokenSaying = Task {
                await before?.value
                await viewer.say(.thumbs(shown))
            }
        }

        func takeThumb(_ thumb: PieceThumb) {
            let product = spoken.shownProducts[thumb.pieceID]
            guard keepsRatings, let piece = product?.piece ?? pieces.first(where: { $0.id == thumb.pieceID }) else {
                return sayThumbs(always: true)
            }
            let productID = product?.productID
            let key = TasteThumbs.key(of: piece, house: thumbHouse)
            let typical = piece.style?.typicalProfiles(in: pieceStyleProfiles.map(\.id)) ?? []
            let event = thumbEvent(
                TasteEvent.PieceThumb(kind: piece.kind, maker: piece.maker, typicalOf: typical, isUp: thumb.isUp))
            let profileID = spokenLayoutSession.flatMap { productsProfile(for: $0.layout)?.id }
            let store = suggestionStore
            thumbs.thumbs[key] = thumb.isUp.map {
                TasteThumbs.Entry(isUp: $0, kind: piece.kind, maker: piece.maker, givenAt: event.date)
            }
            changeThumb { taste in
                try TasteThumbs.give(
                    thumb.isUp, to: piece, productID: productID, profileID: profileID, key: key, event: event,
                    in: taste, suggestions: store)
            }
            sayThumbs(always: true)
        }
    }
#endif
