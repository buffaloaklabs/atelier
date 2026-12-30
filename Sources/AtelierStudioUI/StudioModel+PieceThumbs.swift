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

        /// The real piece `itemID` stands for in the headset, a proposal's too, with the product a proposal shows.
        private func shownPiece(_ itemID: String) -> (piece: Piece, productID: String?)? {
            guard let layout = spoken.composed?.layout ?? spokenLayoutSession?.layout,
                let id = layout.item(itemID)?.pieceID
            else { return nil }
            for product in spoken.session?.changes.compactMap(\.product) ?? [] where product.item.piece.id == id {
                return (product.item.piece, product.item.candidate.product.id)
            }
            return pieces.first { $0.id == id }.map { ($0, nil) }
        }

        /// What the headset may give a thumb, and what has one; nothing where taste is not recorded.
        private var shownThumbs: PieceThumbs {
            guard keepsRatings, let layout = spoken.composed?.layout ?? spokenLayoutSession?.layout else {
                return PieceThumbs()
            }
            var shown = PieceThumbs()
            for item in layout.items.prefix(PieceThumbs.maximumItems) {
                guard let piece = shownPiece(item.id)?.piece else { continue }
                shown.offered.append(item.id)
                switch thumbs.thumbs[TasteThumbs.key(of: piece, house: thumbHouse)]?.isUp {
                case true?: shown.up.append(item.id)
                case false?: shown.down.append(item.id)
                case nil: break
                }
            }
            return shown
        }

        /// Tells the headset of the thumbs when they are not what it was last told, or `always`.
        func sayThumbs(always: Bool = false) {
            guard spoken.session != nil, anchoredSession != nil, let viewer = anchoredViewerIfMade else { return }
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
            guard keepsRatings, let first = thumb.itemIDs.first, let (piece, productID) = shownPiece(first) else {
                return sayThumbs(always: true)
            }
            let key = TasteThumbs.key(of: piece, house: thumbHouse)
            let typical = piece.style?.typicalProfiles(in: pieceStyleProfiles.map(\.id)) ?? []
            let event = thumbEvent(
                TasteEvent.PieceThumb(kind: piece.kind, maker: piece.maker, typicalOf: typical, isUp: thumb.isUp))
            let profileID = spokenLayoutSession.flatMap { profile(for: $0.layout)?.id }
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
