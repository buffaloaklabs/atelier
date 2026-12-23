#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The room's appearance for designer and critique runs: whether the sheets open considering it, and its notes (decision
    /// 1272).
    extension StudioModel {
        /// Where the owner's choice of "Consider the room's finishes and coverings" is kept, on when absent.
        static let considerAppearanceKey = "considerRoomAppearance"

        /// What the Designer and Critique sheets' Consider box opens as: the choice the last run was started with, on
        /// until the owner turns it off, and on with no defaults.
        var considersAppearance: Bool {
            guard let appearanceDefaults, appearanceDefaults.object(forKey: Self.considerAppearanceKey) != nil else {
                return true
            }
            return appearanceDefaults.bool(forKey: Self.considerAppearanceKey)
        }

        /// Keeps `on` for the next sheet, written only when it changes.
        func rememberConsidersAppearance(_ on: Bool) {
            if on != considersAppearance { appearanceDefaults?.set(on, forKey: Self.considerAppearanceKey) }
        }

        /// The notes for `room` as `layout` would have it, with the finishes of `keptItems`' pieces; an item in a closet
        /// is left out (decision 1317).
        func appearanceNotes(room: Room, layout: Layout?, keptItems: [PlacedItem]) async -> AppearanceNotes {
            await appearanceNotes(room: room, layouts: [layout], keptItems: keptItems)[0]
        }

        /// The notes for `room` as each of `layouts` would have it, in their order. The images on the floor, the
        /// walls and the built-ins are read from the house's folder and decoded off the main actor, one in several
        /// layouts once; an image that cannot be read is described without a color.
        func appearanceNotes(room: Room, layouts: [Layout?], keptItems: [PlacedItem]) async -> [AppearanceNotes] {
            let pieces = AppearanceNotes.keptPieces(for: keptItems, in: room, pieces: pieces)
            let folder = surfaceImageLibrary.url
            let coder = swatchCoder
            return await Task.detached(priority: .userInitiated) {
                let colors = SurfaceImageColors.colors(
                    of: layouts.flatMap { AppearanceNotes.images(room: room, layout: $0) }, in: folder, coder: coder)
                return layouts.map {
                    AppearanceNotes.make(room: room, layout: $0, images: colors, keptPieces: pieces)
                }
            }.value
        }
    }
#endif
