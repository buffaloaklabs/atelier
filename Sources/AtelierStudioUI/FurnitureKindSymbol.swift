#if os(macOS)
    import AtelierCore

    /// The SF Symbol a piece's row shows for its kind (decision 606): seats, tables, storage, lamps and the rest each
    /// look like what they are, so the sidebar's PIECES reads at a glance.
    enum FurnitureKindSymbol {
        /// `kinds` in alphabetical order of their names as shown (decision 607), for the kind menus.
        static func alphabetized(_ kinds: [FurnitureKind]) -> [FurnitureKind] {
            kinds.sorted {
                InspectorText.kind($0).localizedStandardCompare(InspectorText.kind($1)) == .orderedAscending
            }
        }

        static func name(for kind: FurnitureKind) -> String {
            switch kind {
            case .sofa, .loveseat: "sofa"
            case .sectional: "sofa.fill"
            case .armchair: "chair.lounge"
            case .deskChair, .diningChair: "chair"
            case .ottoman: "cube"
            case .bench: "rectangle.split.3x1"
            case .coffeeTable, .sideTable, .consoleTable, .diningTable, .desk: "table.furniture"
            case .tvStand, .nightstand, .dresser, .wardrobe, .sideboard: "cabinet"
            case .tv: "tv"
            case .bookshelf: "books.vertical"
            case .shelvingUnit: "square.grid.3x3"
            case .rug: "rectangle.pattern.checkered"
            case .floorLamp: "lamp.floor"
            case .tableLamp: "lamp.table"
            case .wallLamp: "light.beacon.min"
            case .ceilingLight: "lamp.ceiling"
            case .plant: "leaf"
            case .bed: "bed.double"
            case .crib: "teddybear"
            case .wallArt: "photo.artframe"
            case .mirror: "oval.portrait"
            case .other: "shippingbox"
            }
        }
    }
#endif
