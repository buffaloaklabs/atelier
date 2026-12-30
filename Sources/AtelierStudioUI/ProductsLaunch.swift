#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What the command line asks of Products (decision 1235), over `--suggestion-script`'s made-up index: the flags,
    /// what each needs, and what the launch does with them.
    struct ProductsLaunch: Sendable, Equatable {
        /// `--pin-product <item-id>=<product-id>`.
        struct Pin: Sendable, Equatable {
            var itemID: String
            var productID: String
        }

        enum Flag: String, CaseIterable, Sendable {
            /// Opens Products over `--layout`.
            case products = "--products"
            /// `<item-id>`: selects the row that holds the item and scrolls to it.
            case select = "--products-select"
            /// `<item-id>=<product-id>`: pins the product before Products opens; may be given again for another item.
            case pin = "--pin-product"
            /// `<usd>`: the layout's room budget, set before Products opens.
            case roomBudget = "--room-budget"
            /// Reads unknown sizes on their own over `--listing-script`'s made-up page, and opens the list being read.
            case autoRead = "--products-auto-read"
            /// Asks Import All…'s question, over `--listing-script`'s services.
            case importAll = "--products-import-all"
            /// `<ask|room>`: See the Room with These over `--listing-script`'s services: its question, or the question
            /// answered and the room in 3D (decision 1891).
            case preview = "--products-preview"
            /// Writes the shopping list under `ATELIER_DATA_DIR`, with no save panel.
            case export = "--export-shopping-list"

            var takesValue: Bool {
                switch self {
                case .select, .pin, .roomBudget, .preview: true
                case .products, .autoRead, .importAll, .export: false
                }
            }
        }

        var flags: Set<Flag> = []
        var selectedItem: String?
        var pins: [Pin] = []
        /// US dollars, above 0.
        var roomBudget: Decimal?

        var preview: Preview?

        enum Preview: String, Sendable {
            case ask
            case room
            /// The room over a script whose products each go their own way, once each has got as far as it will
            /// (decision 1906).
            case states
        }

        var opens: Bool { flags.contains(.products) }
        var autoReads: Bool { flags.contains(.autoRead) }
        var asksToImportAll: Bool { flags.contains(.importAll) }
        var exportsShoppingList: Bool { flags.contains(.export) }

        mutating func read(_ flag: Flag, value: String?) throws(StudioLaunchOptions.ParseError) {
            let text = value ?? ""
            switch flag {
            case .products, .autoRead, .importAll, .export: break
            case .select: selectedItem = text
            case .pin:
                let parts = text.split(separator: "=", maxSplits: 1).map(String.init)
                guard parts.count == 2, !text.hasPrefix("=") else { throw .invalidValue(flag.rawValue, text) }
                pins.append(Pin(itemID: parts[0], productID: parts[1]))
            case .roomBudget:
                guard let dollars = SuggestionSheetText.dollars(text) else {
                    throw .invalidValue(flag.rawValue, text)
                }
                roomBudget = dollars
            case .preview:
                guard let value = Preview(rawValue: text) else { throw .invalidValue(flag.rawValue, text) }
                preview = value
            }
            flags.insert(flag)
        }
    }

    extension StudioLaunchOptions {
        /// The Products options (decision 1235): each needs `--suggestion-script`, and so `--fixture-house`, never
        /// `--house`, so its pins and budget sit in the script's temporary folder; `--products` needs `--room` and
        /// `--layout` and excludes everything that holds the window; the others need `--products`; and
        /// `--products-auto-read`, `--products-import-all` and `--products-preview` need `--listing-script`, so none
        /// reaches a real page.
        func checkProductsOptions() throws(ParseError) {
            let flags = ProductsLaunch.Flag.allCases.filter(products.flags.contains)
            guard !flags.isEmpty else { return }
            for flag in flags {
                if house != nil { throw .conflicting(flag.rawValue, "--house") }
                if suggestionScript == nil { throw .conflicting(flag.rawValue, "without --suggestion-script") }
                if !products.opens { throw .conflicting(flag.rawValue, "without --products") }
                if [.autoRead, .importAll, .preview].contains(flag), listingScript == nil {
                    throw .conflicting(flag.rawValue, "without --listing-script")
                }
            }
            if room == nil { throw .conflicting("--products", "without --room") }
            if layout == nil { throw .conflicting("--products", "without --layout") }
            let others: [(Bool, String)] = [
                (compareAll, "--compare-all"), (improve, "--improve"), (styleGallery, "--style-gallery"),
                (drag != nil, "--drag"), (editPiece != nil, "--edit-piece"), (deletePiece != nil, "--delete-piece"),
                (deleteRoom != nil, "--delete-room"), (attachRoom != nil, "--attach-room"),
                (pieceProposal != nil, "--piece-proposal"),
                (piecePicker != nil, "--piece-picker"), (importPath != nil, "--import"),
                (annotate != nil, "--annotate"), (designerSheet, "--designer-sheet"), (design, "--design"),
                (critique != nil, "--critique"), (sendToVisionPro, "--send-to-vision-pro"),
                (renameHouse, "--rename-house"), (importCapture != nil, "--import-capture"),
                (listingURL != nil, "--listing-url"), (openWaiting != nil, "--open-waiting"),
                (showsRoom3D, "--show-3d"), (suggest != nil, "--suggest"), (catalogsPane, "--catalogs-pane"),
                (finishSheet != nil, "--finish-sheet"), (coveringSheet != nil, "--covering-sheet"),
                (judgeAllStyles != nil, "--judge-all-styles"), (generationSettings, "--generation-settings"),
                (accountSettings, "--account-settings"), (useSentPage != nil, "--use-sent-page"),
                (artPhoto != nil, "--art-photo"),
            ]
            if let other = others.first(where: \.0) { throw .conflicting("--products", other.1) }
        }
    }

    extension StudioModel {
        /// Opens Products as `launch` asks: the pins and the room budget written into the script's store first, then
        /// the plan built and its row, reads, list and question shown, with a notice for a pin that does not hold. The
        /// shopping list is written under `ATELIER_DATA_DIR` alone, and not at all without it, so no launch writes into
        /// the owner's data directory.
        func openProducts(
            for launch: ProductsLaunch, environment: [String: String] = ProcessInfo.processInfo.environment
        ) async {
            guard let room = openRoom?.slug, let variant = activeVariant, let layout = session?.layout,
                let store = suggestionStore, canShowProducts
            else {
                notice = Notice(message: "Products could not be opened over this layout.")
                return
            }
            do throws(SuggestionStoreError) {
                for pin in launch.pins {
                    try store.setPin(
                        pin.productID, for: productsItemKey(room: room, variant: variant, itemID: pin.itemID),
                        keepingItems: Set(layout.items.map(\.id)))
                }
                if let dollars = launch.roomBudget {
                    try store.setRoomBudget(
                        Money(amount: dollars, currency: "USD"), for: productsLayoutKey(room: room, variant: variant))
                }
            } catch {
                notice = Notice(message: error.description)
                return
            }
            if launch.autoReads { setAutoReadsSizes(true) }
            enterProducts()
            await waitForProductPlan()
            // Without a plan the view says why in its place.
            guard let plan = products?.plan else { return }
            // A pin the build deleted is said by the build's own notice.
            if let pin = launch.pins.first(where: { !StudioModel.holds($0, in: plan) }),
                plan.stalePins[pin.itemID] != pin.productID
            {
                notice = Notice(message: "The pin of \(pin.productID) on \(pin.itemID) does not hold.")
            }
            if launch.autoReads {
                // Over a made-up page that never loads: the read is waited for until it starts, never until it ends.
                await waitForAutoSizeReadToStart()
                if let reading = autoSizeRead.current,
                    let row = SuggestionAutoSizeRead.readOrder(of: plan).first(where: { row in
                        row.sizeUnknown.contains { $0.product.id == reading }
                    })
                {
                    products?.shownSizeUnknown.insert(row.id)
                    products?.revealedRowID = row.id
                }
            }
            if let itemID = launch.selectedItem {
                if let row = plan.rows.first(where: { $0.itemIDs.contains(itemID) }) {
                    selectProductRow(row.id)
                    products?.revealedRowID = row.id
                } else {
                    notice = Notice(message: "Products has no row for \(itemID).")
                }
            }
            if launch.exportsShoppingList {
                if let path = environment["ATELIER_DATA_DIR"], !path.isEmpty {
                    await exportShoppingList(to: nil, dataDirectory: DataDirectory.url(environment: environment))
                } else {
                    notice = Notice(message: "The shopping list is written only with ATELIER_DATA_DIR set.")
                }
            }
            if launch.asksToImportAll { askToImportAll() }
            if let preview = launch.preview {
                startProductPreview()
                // A product another job makes is waited for without end, so only the search is waited for.
                await previewFindTask?.value
                if preview != .ask { await showProductPreview() }
                if preview == .room { await waitForProductPreview() }
                if preview == .states {
                    while productPreview?.items.contains(where: { !$0.isSettled }) == true {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    if let row = productPreview?.items.first(where: { $0.retry != nil })?.rowID {
                        selectPreviewProduct(row: row)
                    }
                }
            }
        }

        /// Whether `plan` proposes the pin's product, pinned, for the row that holds its item.
        private static func holds(_ pin: ProductsLaunch.Pin, in plan: ProductPlan) -> Bool {
            plan.rows.contains { row in
                guard row.itemIDs.contains(pin.itemID), case .proposal(let proposal) = row.content else { return false }
                return proposal.isPinned && proposal.chosen.product.id == pin.productID
            }
        }

        /// Asks for the thumbnails of the products a Products screenshot may show, and waits for them: each row's
        /// proposal or nearest product, and the first of an open Size unknown list.
        func prepareProductThumbnails(unsized: Int = 8) async {
            guard let state = products, let plan = state.plan else { return }
            for row in plan.rows {
                var shown = state.shownSizeUnknown.contains(row.id) ? Array(row.sizeUnknown.prefix(unsized)) : []
                switch row.content {
                case .proposal(let proposal): shown.append(proposal.chosen)
                case .gap(.noneWithinTolerance(let nearest)): shown.append(nearest)
                case .gap, .piece: break
                }
                for candidate in shown {
                    if let request = state.thumbnails[candidate.product.id] { suggestionThumbnails.want(request) }
                }
            }
            if state.showsDismissed {
                for candidate in plan.dismissed {
                    if let request = state.thumbnails[candidate.product.id] { suggestionThumbnails.want(request) }
                }
            }
            await suggestionThumbnails.waitForLoads()
        }
    }
#endif
