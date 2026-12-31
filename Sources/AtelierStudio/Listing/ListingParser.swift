import AtelierCore
import Foundation

/// Reads a loaded `ProductPage` into a `ProductListing`: the page's own product record (JSON-LD or microdata), its
/// identifiers, its dimensions and price read by Core, its model links and its photos (decision 434). No model is
/// asked; anything the page does not say plainly is left for the extraction call to propose (decision 435).
public enum ListingParser {
    /// The smallest short side, in pixels, of a page image kept as a photo: 600.
    public static let minimumPhotoSide = 600

    public static func parse(_ page: ProductPage) -> ProductListing { read(page).listing }

    /// The listing, and whether its size is plainly the product's: written in the page's own record, or for the variant
    /// the address names (decision 2140).
    static func read(_ page: ProductPage) -> (listing: ProductListing, isSizeSettled: Bool) {
        var notes: [String] = []
        var nodes: [[String: Any]] = []
        for text in page.jsonLD {
            guard let data = text.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            else {
                notes.append("A JSON-LD block on the page did not parse and was skipped.")
                continue
            }
            nodes.append(contentsOf: flatten(object))
        }
        let canonical = page.canonicalURL.flatMap(ProductIdentifier.canonicalURL)
        // A ProductGroup (variants of one product, as West Elm's and Pottery Barn's pages give) is read as the product
        // when the page has no Product of its own (decision 450).
        let productNodes = nodes.filter { types(of: $0).contains("Product") }
        // One product may be written as several records, or with several offers, one for each size or color it is sold
        // in; they are read as a group's variants are (decision 2021).
        var product = chooseProductNode(nodes: nodes, canonical: canonical, address: page.finalURL)
        let records = variantRecords(productNodes, canonical: canonical, address: page.finalURL)
        let isSoldInRecords = product.map { !isGroup($0) } == true && !records.isEmpty
        var choices = product
        if isSoldInRecords {
            choices?["hasVariant"] = records
        } else if let offered = product.map(offerVariants), !offered.isEmpty {
            product?["hasVariant"] = offered
            choices = product
        }
        // The variant the person chose: its own price and sizes in place of the group's (decision 542).
        let (selection, variant, conflicting) = SelectionReader.read(
            page: page, product: choices, name: product.flatMap { text($0["name"]) }.map(clean) ?? microdataName(page))
        if isSoldInRecords {
            product = variant ?? sharedRecord(records)
            product?["hasVariant"] = records
        }
        if productNodes.count > max(1, isSoldInRecords ? records.count : 1) {
            notes.append("The page has \(productNodes.count) product records; Drawing Room read the page's own.")
        }
        let microdata = page.microdata.first { $0.type.hasSuffix("/Product") || $0.type == "Product" }
        if product == nil && microdata == nil {
            notes.append("No product record was found on the page.")
        }

        var name: String?
        var maker: String?
        var gtinTexts: [String] = []
        var mpn: String?
        var dimensions = StructuredDimensions()
        var price: ReadValue<Money>?
        var makerIsBrand = true
        var variantCount = 0
        var variantSizes: [ListedVariantSize] = []
        var pricesGiven = 0
        if let product {
            name = text(product["name"])
            // A slug is no maker's name; a group read in place of a bare `Product` may take that product's brand when
            // it is a name (decision 1092).
            let brands = ([product] + productNodes).flatMap { [brandName($0["brand"]), brandName($0["manufacturer"])] }
            maker = brands.lazy.compactMap { $0 }.first { !isSlug($0) }
            gtinTexts = ["gtin14", "gtin13", "gtin12", "gtin8", "gtin"].compactMap { text(product[$0]) }
            mpn = text(product["mpn"])
            dimensions.width = length(product["width"])
            dimensions.depth = length(product["depth"])
            dimensions.height = length(product["height"])
            let variants = flatten(product["hasVariant"] ?? [Any]())
            let offered = lowestOffer(product["offers"])
            price = offered?.price ?? lowestPrice(variants.map { $0["offers"] })
            pricesGiven = offered?.count ?? 0
            if isSoldInRecords, offered == nil {
                pricesGiven = Set(variants.compactMap { offerPrice($0["offers"])?.value.amount }).count
            }
            variantCount = variants.count
            variantSizes = variants.compactMap { listedVariantSize($0, base: page.finalURL) }
            // A retailer selling its own designs often names no brand: the seller, else the site's organization.
            if maker == nil,
                let seller = sellerName(product["offers"]) ?? variants.lazy.compactMap({ sellerName($0["offers"]) })
                    .first
                    ?? nodes.first(where: { types(of: $0).contains("Organization") }).flatMap({ text($0["name"]) })
            {
                maker = seller
                makerIsBrand = false
            }
        } else if let microdata {
            let properties = microdata.properties
            name = properties["name"]?.first
            maker = properties["brand"]?.first ?? properties["manufacturer"]?.first
            gtinTexts = ["gtin14", "gtin13", "gtin12", "gtin8", "gtin"].compactMap { properties[$0]?.first }
            mpn = properties["mpn"]?.first
            for (key, path) in [("width", \StructuredDimensions.width), ("depth", \.depth), ("height", \.height)] {
                if let quote = properties[key]?.first, let meters = ProductDimensions.length(quote) {
                    dimensions[keyPath: path] = ReadValue(value: meters, quote: quote)
                }
            }
            if let amount = properties["price"]?.first {
                let currency = properties["priceCurrency"]?.first
                if let money = ProductPrice.read(amount, defaultCurrency: currency) {
                    price = ReadValue(value: money, quote: [amount, currency].compactMap { $0 }.joined(separator: " "))
                }
            }
        }
        name = name.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        maker = maker.map(clean).flatMap { $0.isEmpty ? nil : $0 }
        if let code = maker, makerIsBrand {
            let sites = nodes.filter { node in
                types(of: node).contains { ["Organization", "Corporation", "OnlineStore", "WebSite"].contains($0) }
            }
            let names = [page.siteName].compactMap { $0 } + sites.compactMap { text($0["name"]) }
            maker = spelledOut(code, by: names.map(clean))
        }

        if conflicting {
            notes.append(
                "The page's address names a variant unlike the options checked on it, so Drawing Room read the options "
                    + "and not the variant.")
        }
        if let variant {
            price = offerPrice(variant["offers"]) ?? price
            dimensions.width = length(variant["width"]) ?? dimensions.width
            dimensions.depth = length(variant["depth"]) ?? dimensions.depth
            dimensions.height = length(variant["height"]) ?? dimensions.height
        } else if pricesGiven > 1, let price {
            notes.append(
                "The page gives \(pricesGiven) prices and does not say which is the one chosen, so Drawing Room read the "
                    + "lowest, \(price.value.words).")
        }
        if variantCount > 0 {
            // "The one selected" only when the address's variant was found in the record (decision 560).
            if let selection, variant != nil {
                notes.append(
                    "The page offers \(variantCount) variants; Drawing Room read the one selected"
                        + (selection.options.isEmpty ? "." : ", \(selection.summary)."))
            } else if let selection, selection.sources.contains(.selectionLine) {
                notes.append(
                    "The page offers \(variantCount) variants; Drawing Room read the options shown, "
                        + "\(selection.summary), and the price and sizes they share, which may differ.")
            } else {
                notes.append(
                    "The page offers \(variantCount) variants; Drawing Room read the product they share, and their "
                        + "sizes may differ.")
            }
        }
        if let maker, !makerIsBrand {
            notes.append("The page names no brand; the maker proposed is its seller, \(maker).")
        }

        var isSizeSettled = dimensions.width != nil && dimensions.depth != nil
        // The dimensions sections first, read even while collapsed, then the visible text without the sections that
        // show other products (decision 450).
        var sources = [page.detailsText ?? "", ListingParser.ownText(page.visibleText)]
        switch chosenSize(in: sources, selection: selection) {
        case .listed(let found):
            // The chosen size's own line, over a record that gives one size for them all (decision 2022).
            let agrees = zip(
                [dimensions.width, dimensions.depth, dimensions.height], [found.width, found.depth, found.height]
            ).allSatisfy { record, line in
                guard let record, let line else { return true }
                return abs(record.value - line.value) < 0.001
            }
            let shared = agrees ? dimensions : StructuredDimensions()
            dimensions.width = length(variant?["width"]) ?? found.width ?? shared.width
            dimensions.depth = length(variant?["depth"]) ?? found.depth ?? shared.depth
            dimensions.height = length(variant?["height"]) ?? found.height ?? shared.height
            // Without a variant the choice is only the page's own words, which may show another product's option.
            if variant != nil, dimensions.width != nil, dimensions.depth != nil { isSizeSettled = true }
            sources = []
        case .notListed(let name):
            notes.append(
                "The page lists several sizes and none of them is the one chosen on it, \(name), so Drawing Room read "
                    + "none of them.")
            sources = []
        case .unsaid: break
        }
        for source in sources {
            guard dimensions.width == nil || dimensions.depth == nil || dimensions.height == nil,
                let found = visibleDimensions(source)
            else { continue }
            dimensions.width = dimensions.width ?? found.width
            dimensions.depth = dimensions.depth ?? found.depth
            dimensions.height = dimensions.height ?? found.height
        }

        // An unlettered plan size, as a rug's or mat's variant lines give it: kept apart from the lettered dimensions,
        // which it never fills, since which length is the width cannot be told (decisions 432 and 1091).
        var footprints = listedFootprints(page.detailsText ?? "")
        if footprints.isEmpty { footprints = listedFootprints(ListingParser.ownText(page.visibleText)) }
        let footprint = chosenFootprint(footprints, selection: selection)
        if footprints.count > 1 && footprint == nil {
            notes.append(
                "The page lists \(footprints.count) sizes and no option chosen on it names one, so Drawing Room read "
                    + "none of them.")
        }

        var identifiers: Set<ProductIdentifier> = []
        for text in gtinTexts {
            if let gtin = ProductIdentifier.gtin(text) {
                identifiers.insert(gtin)
            } else {
                notes.append("The GTIN '\(text)' is not a valid one and was skipped.")
            }
        }
        if makerIsBrand, let maker, let mpn, let identifier = ProductIdentifier.makerPart(maker: maker, mpn: mpn) {
            identifiers.insert(identifier)
        }
        if let url = URL(string: page.finalURL), let asin = ProductIdentifier.amazonASIN(from: url) {
            identifiers.insert(asin)
        }
        let productURL = page.canonicalURL.flatMap { Piece.isWebAddress($0) ? $0 : nil } ?? page.finalURL
        if let canonical {
            identifiers.insert(canonical)
        } else if let final = ProductIdentifier.canonicalURL(page.finalURL) {
            identifiers.insert(final)
        }

        let models = pageModels(page: page, nodes: nodes, product: product)
        if let control = page.viewerControl {
            notes.append(
                models.contains { $0.source == .loadedByPage }
                    ? "The page showed its model only once its \"\(control)\" button was clicked; Drawing Room clicked it."
                    : ListingNotes.viewerGaveNoModel(control))
        }
        if models.isEmpty { notes.append(ListingNotes.noPageModel) }
        func photos(of record: [String]) -> (photos: [URL], texts: [String: String], swatches: [URL]) {
            collectPhotos(
                product: record, openGraph: page.openGraphImages, images: page.images, base: page.finalURL,
                selection: selection, productName: name)
        }
        var collected = photos(of: productImageURLs(page))
        // The chosen variant's own photo, only when the page gives no other (decision 1860).
        if collected.photos.isEmpty, let variant { collected = photos(of: imageURLs(variant["image"])) }

        let detailLines = detailLines(details: page.detailsText, product: product)
        let listing = ProductListing(
            name: name, maker: maker, identifiers: identifiers.sorted(), dimensions: dimensions, price: price,
            pageModels: models, photos: collected.photos, productURL: productURL, visibleText: page.visibleText,
            notes: notes, selection: selection, photoTexts: collected.photos.isEmpty ? nil : collected.texts,
            swatches: selection == nil ? nil : collected.swatches,
            swatchMeters: selection == nil ? nil : swatchMeters(page.visibleText),
            footprints: footprints.isEmpty ? nil : footprints, footprint: footprint,
            variantSizes: variantSizes.isEmpty ? nil : variantSizes,
            detailLines: detailLines.isEmpty ? nil : detailLines)
        return (listing, isSizeSettled)
    }

    /// The details text's lines, then one `name: value` line for each `additionalProperty` of the product record, its
    /// value with its unit as `SurfacePageReader` writes it; each trimmed, empty lines dropped (decision 1197).
    static func detailLines(details: String?, product: [String: Any]?) -> [String] {
        var lines = (details ?? "").components(separatedBy: .newlines)
        for property in flatten(product?["additionalProperty"] ?? [Any]()) {
            guard let name = text(property["name"]), let value = SurfacePageReader.propertyValue(property) else {
                continue
            }
            lines.append("\(name): \(value)")
        }
        return lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// A `ProductGroup` variant's size (decision 1143): its lettered width and depth, else a plan size in its name;
    /// `nil` when it gives neither.
    static func listedVariantSize(_ variant: [String: Any], base: String) -> ListedVariantSize? {
        let name = text(variant["name"])
        var size = ListedVariantSize(
            name: name, price: offerPrice(variant["offers"])?.value,
            url: text(variant["url"]).flatMap { absolute($0, base: base) })
        if let width = length(variant["width"])?.value, let depth = length(variant["depth"])?.value {
            size.width = width
            size.depth = depth
            size.height = length(variant["height"])?.value
            return size
        }
        guard let name, let plan = ProductDimensions.planSize(inName: name) else { return nil }
        size.plan = ListedFootprint(first: plan.first, second: plan.second, quote: String(name.prefix(200)))
        size.isRound = plan.isRound ? true : nil
        return size
    }

    /// The width of the page's fabric swatch, from the first line naming a swatch's size or measure ("Swatch size: 4\"
    /// x 4\"", "Swatches measure 10 x 10 cm"): its first length, at most 1 m (decision 547).
    static func swatchMeters(_ text: String) -> Double? {
        for line in text.split(whereSeparator: \.isNewline) where line.count <= 200 {
            let lower = line.lowercased()
            guard let found = lower.range(of: "swatch") else { continue }
            let rest = lower[found.upperBound...]
            guard rest.contains("size") || rest.contains("measure") || rest.contains(":") else { continue }
            let run = rest.drop { !$0.isNumber }
            guard !run.isEmpty else { continue }
            // "4\" x 4\"" and "10 x 10 cm": the first side, with the run's unit when the side has none.
            let sides = run.split(whereSeparator: { $0 == "x" || $0 == "×" }).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let first = sides.first else { continue }
            let unit = sides.last.map { String($0.drop { $0.isNumber || $0 == "." || $0 == " " }) } ?? ""
            for candidate in [first, first + " " + unit] {
                if let meters = ProductDimensions.length(candidate), meters <= 1 { return meters }
            }
        }
        return nil
    }

    // MARK: JSON-LD

    /// The nodes of a JSON-LD document: an object, an array of them, or an object with `@graph`.
    static func flatten(_ object: Any) -> [[String: Any]] {
        if let array = object as? [Any] { return array.flatMap(flatten) }
        guard let dictionary = object as? [String: Any] else { return [] }
        if let graph = dictionary["@graph"] { return flatten(graph) }
        return [dictionary]
    }

    static func types(of node: [String: Any]) -> [String] {
        if let type = node["@type"] as? String { return [type] }
        return (node["@type"] as? [Any])?.compactMap { $0 as? String } ?? []
    }

    /// The page's own product: the one whose `url` or `@id` is the canonical URL, else the first with offers, else the
    /// first.
    static func chooseProduct(_ products: [[String: Any]], canonical: ProductIdentifier?) -> [String: Any]? {
        if let canonical,
            let own = products.first(where: { node in
                [node["url"], node["@id"]].contains { value in
                    (value as? String).flatMap(ProductIdentifier.canonicalURL) == canonical
                }
            })
        {
            return own
        }
        return products.first { $0["offers"] != nil } ?? products.first
    }

    /// The product of a page's JSON-LD nodes: the page's own `Product`, else a `ProductGroup` (decision 450), and the
    /// group over a `Product` that carries no offers when the group or its variants do (decision 1092). The catalog
    /// plugins' page reader chooses the same way (decision 943).
    ///
    /// Of several `Product` records of the page's own product, one for each variant, the one that `address`'s `variant`
    /// names is taken (decision 2021).
    static func chooseProductNode(nodes: [[String: Any]], canonical: ProductIdentifier?, address: String)
        -> [String: Any]?
    {
        let productNodes = nodes.filter { types(of: $0).contains("Product") }
        let groups = nodes.filter { types(of: $0).contains("ProductGroup") }
        let named = SelectionReader.queryValue("variant", in: address).flatMap { wanted in
            variantRecords(productNodes, canonical: canonical, address: address).first {
                variantNumbers(of: $0, base: address) == [wanted]
            }
        }
        let product = named ?? chooseProduct(productNodes, canonical: canonical)
        let group = chooseProduct(groups, canonical: canonical)
        if let product, let group, !hasOffers(product), hasOffers(group) { return group }
        return product ?? group
    }

    static func isGroup(_ node: [String: Any]) -> Bool {
        types(of: node).contains("ProductGroup") || node["hasVariant"] != nil
    }

    /// The name a page's microdata product gives.
    private static func microdataName(_ page: ProductPage) -> String? {
        page.microdata.first { $0.type.hasSuffix("/Product") || $0.type == "Product" }?.properties["name"]?.first
            .map(clean)
    }

    /// The distinct `variant` values in the addresses a record and its offers carry.
    static func variantNumbers(of node: [String: Any], base: String) -> Set<String> {
        Set(
            SelectionReader.addresses(of: node).compactMap { SelectionReader.queryValue("variant", in: $0, base: base) }
        )
    }

    /// The `Product` records that are one variant each of the page's own product: those at the page's address, or its
    /// canonical one, queries aside, that each name one `variant`; none unless they name at least two (decision 2021).
    static func variantRecords(_ products: [[String: Any]], canonical: ProductIdentifier?, address: String)
        -> [[String: Any]]
    {
        let own = Set([canonical, ProductIdentifier.canonicalURL(address)].compactMap { $0 })
        let records = products.filter { node in
            variantNumbers(of: node, base: address).count == 1
                && SelectionReader.addresses(of: node).contains { raw in
                    absolute(raw, base: address).flatMap(ProductIdentifier.canonicalURL).map(own.contains) == true
                }
        }
        let named = Set(records.flatMap { variantNumbers(of: $0, base: address) })
        return named.count > 1 ? records : []
    }

    /// What several variants' records agree on, for a page that does not say which is chosen: an identifier, a size or a
    /// price only one of them gives is none of the product's. The name is what stands before " - " when they share it,
    /// and the photos are the first record's (decision 2021).
    static func sharedRecord(_ records: [[String: Any]]) -> [String: Any]? {
        guard let first = records.first else { return nil }
        var shared = first.filter { key, value in
            records.allSatisfy { record in
                guard let value = value as? NSObject, let other = record[key] as? NSObject else { return false }
                return value.isEqual(other)
            }
        }
        shared["image"] = first["image"]
        let names = records.compactMap { text($0["name"]) }.map(clean)
        let bases = Set(names.map { $0.components(separatedBy: " - ")[0] })
        if shared["name"] == nil { shared["name"] = bases.count == 1 ? bases.first : names.first }
        return shared
    }

    /// An offer node's own offers: the list, one alone, or an `AggregateOffer`'s inner ones.
    static func offerNodes(_ value: Any?) -> [[String: Any]] {
        let offers: [[String: Any]] =
            (value as? [[String: Any]]) ?? (value as? [String: Any]).map { [$0] } ?? []
        return offers.flatMap { offer in
            let inner = offerNodes(offer["offers"])
            return inner.isEmpty ? [offer] : inner
        }
    }

    /// A product's offers as variants, when each of several is for another size or color: one that its address's
    /// `variant` or a name of its own tells from the rest. An offer's name is written after the product's, as a
    /// group's variants are named; offers that name nothing, such as several sellers', are none (decision 2021).
    static func offerVariants(_ product: [String: Any]) -> [[String: Any]] {
        guard !isGroup(product) else { return [] }
        let name = text(product["name"]).map(clean) ?? ""
        var keys: Set<String> = []
        let variants = offerNodes(product["offers"]).compactMap { offer -> [String: Any]? in
            var label = text(offer["name"]).map(clean) ?? ""
            if label.hasPrefix(name) {
                label = label.dropFirst(name.count).trimmingCharacters(in: CharacterSet(charactersIn: " -–—/,:|"))
            }
            let number = text(offer["url"]).flatMap { SelectionReader.queryValue("variant", in: $0) }
            guard let key = number ?? (label.isEmpty ? nil : label) else { return nil }
            keys.insert(key)
            var variant: [String: Any] = ["@type": "Product", "offers": offer]
            for field in ["url", "sku", "mpn", "gtin", "gtin8", "gtin12", "gtin13", "gtin14"] {
                if let value = offer[field] { variant[field] = value }
            }
            variant["name"] = label.isEmpty ? name : name.isEmpty ? label : "\(name) - \(label)"
            return variant
        }
        return keys.count > 1 ? variants : []
    }

    /// The price of a product record: its named variant's when `address` names one of its offers, else the lowest it
    /// offers. The catalog plugins' page reader reads it (decision 2021).
    static func recordPrice(_ product: [String: Any], address: String) -> ReadValue<Money>? {
        if let named = SelectionReader.selectedVariant(address: address, variants: offerVariants(product)),
            let price = offerPrice(named["offers"])
        {
            return price
        }
        return lowestOffer(product["offers"])?.price
    }

    /// The lowest price of a record's offers in the first one's currency, and how many different prices they give. An
    /// offer of a used or refurbished one counts only when there is no other (decision 2021).
    static func lowestOffer(_ value: Any?) -> (price: ReadValue<Money>, count: Int)? {
        let offers: [[String: Any]] =
            (value as? [[String: Any]]) ?? (value as? [String: Any]).map { [$0] } ?? []
        let new = offers.filter { offer in
            text(offer["itemCondition"])?.firstMatch(of: #/(?i)used|refurbished|damaged/#) == nil
        }
        let prices = (new.isEmpty ? offers : new).compactMap { offerPrice($0) }
        guard let currency = prices.first?.value.currency else { return nil }
        let same = prices.filter { $0.value.currency == currency }
        guard let lowest = same.min(by: { $0.value.amount < $1.value.amount }) else { return nil }
        return (lowest, Set(same.map(\.value.amount)).count)
    }

    /// Whether a node, or any of its variants, carries an offer.
    static func hasOffers(_ node: [String: Any]) -> Bool {
        node["offers"] != nil || flatten(node["hasVariant"] ?? [Any]()).contains { $0["offers"] != nil }
    }

    /// Whether a brand is a site's slug rather than a name: lowercase letters and digits in at least two runs joined by
    /// hyphens, such as `brands-made-up-maker` (decision 1092).
    static func isSlug(_ brand: String) -> Bool {
        brand.wholeMatch(of: #/[a-z0-9]+(-[a-z0-9]+)+/#) != nil
    }

    static func text(_ value: Any?) -> String? {
        switch value {
        case let string as String: string
        case let number as NSNumber: number.stringValue
        case let array as [Any]: array.lazy.compactMap { text($0) }.first
        default: nil
        }
    }

    static func brandName(_ value: Any?) -> String? {
        if let dictionary = value as? [String: Any] { return text(dictionary["name"]) }
        if let array = value as? [Any] { return array.lazy.compactMap { brandName($0) }.first }
        return text(value)
    }

    /// `maker` in words when the page gives its brand as a short code and the site's own name spells it out (decision
    /// 801): a code of 2 to 6 letters or digits in one case, and a name among `names` whose words' initials are the
    /// code ("ls" for "Larkspur Supply", "&" read as "and") or whose letters are the code ("mupc" for "MuPC"). Nothing is
    /// invented: with no such name, the code stays.
    static func spelledOut(_ maker: String, by names: [String]) -> String {
        let isCode =
            (2...6).contains(maker.count) && maker.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            && (maker == maker.lowercased() || maker == maker.uppercased())
        guard isCode else { return maker }
        let code = maker.lowercased()
        for name in names where name != maker {
            let words = name.replacing("&", with: " and ").lowercased()
                .split { !($0.isLetter || $0.isNumber) }
            let initials = String(words.compactMap(\.first))
            if (words.count >= 2 && initials == code) || words.joined() == code { return name }
        }
        return maker
    }

    static func length(_ value: Any?) -> ReadValue<Double>? {
        if let quote = text(value), let meters = ProductDimensions.length(quote) {
            return ReadValue(value: meters, quote: quote)
        }
        guard let quantity = value as? [String: Any], let unit = quantity["unitCode"] as? String else { return nil }
        let number: Double? =
            (quantity["value"] as? NSNumber)?.doubleValue ?? (quantity["value"] as? String).flatMap(Double.init)
        guard let number, let meters = ProductDimensions.length(value: number, unitCode: unit) else { return nil }
        return ReadValue(value: meters, quote: "\(text(quantity["value"]) ?? String(number)) \(unit)")
    }

    static func offerPrice(_ value: Any?) -> ReadValue<Money>? {
        let offers: [[String: Any]] =
            (value as? [[String: Any]]) ?? (value as? [String: Any]).map { [$0] } ?? []
        for offer in offers {
            let currency = text(offer["priceCurrency"])
            if let amount = text(offer["price"]) ?? text(offer["lowPrice"]),
                let money = ProductPrice.read(amount, defaultCurrency: currency)
            {
                return ReadValue(value: money, quote: [amount, currency].compactMap { $0 }.joined(separator: " "))
            }
            if let specification = offer["priceSpecification"], let nested = offerPrice(specification) {
                return nested
            }
        }
        return nil
    }

    /// The lowest of several offers' prices in one currency, for a product group's variants.
    static func lowestPrice(_ offers: [Any?]) -> ReadValue<Money>? {
        let prices = offers.compactMap { offerPrice($0) }
        guard let currency = prices.first?.value.currency else { return nil }
        return prices.filter { $0.value.currency == currency }.min { $0.value.amount < $1.value.amount }
    }

    /// The name of the seller of an offer, or of the first of several.
    static func sellerName(_ value: Any?) -> String? {
        let offers: [[String: Any]] =
            (value as? [[String: Any]]) ?? (value as? [String: Any]).map { [$0] } ?? []
        for offer in offers {
            if let seller = brandName(offer["seller"]) { return seller }
            if let nested = sellerName(offer["offers"]) { return nested }
        }
        return nil
    }

    static func imageURLs(_ value: Any?) -> [String] {
        switch value {
        case let string as String: [string]
        case let array as [Any]: array.flatMap(imageURLs)
        case let object as [String: Any]: [text(object["url"]) ?? text(object["contentUrl"])].compactMap { $0 }
        default: []
        }
    }

    // MARK: Visible text

    /// Headings of sections that show other products: a collection's other pieces, recommendations, recently viewed.
    static var otherProductsHeading: some RegexComponent {
        #/^(shop the (collection|look|room)|complete (your|the) (space|look|room|set)|you (may|might) also (like|love)|(you(['’]ll| will) also (like|love)|recommended (for you|products|items))(?=\W*$|\s+these\b)|customers (also|who) (viewed|bought)|more (styles|from|like this|to consider)|similar (items|products|styles)|view similar|related (items|products)|frequently bought together|recently viewed|pairs (well )?with|goes well with|style it with|bought together)\b/#
            .ignoresCase()
    }
    /// Headings of the product's own sections, which end a section of other products.
    static var ownSectionHeading: some RegexComponent {
        #/^(product )?(details|dimensions|description|overview|specifications|measurements|features|materials|care|reviews|shipping)\b/#
            .ignoresCase()
    }

    /// `text` without the sections that show other products: each runs from its heading to the next heading of the
    /// product's own, or for at most 40 lines.
    static func ownText(_ text: String) -> String {
        var kept: [Substring] = []
        var skipping = 0
        // Built once, not for every line of the page.
        let otherProducts = otherProductsHeading
        let ownSection = ownSectionHeading
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.firstMatch(of: otherProducts) != nil {
                skipping = 40
                continue
            }
            if skipping > 0, trimmed.firstMatch(of: ownSection) == nil {
                skipping -= 1
                continue
            }
            skipping = 0
            kept.append(line)
        }
        return kept.joined(separator: "\n")
    }

    /// The first run of the text holding the most lengths named by letter or word, as Core reads an overall dimensions
    /// run (`ProductDimensions.overall`), stopping at one with all three. A run is a line, with the next line's unit
    /// when that line is a unit alone (`W: 19.69 x H: 21.65 x D: 15.75` then `in`), or a block of consecutive lines
    /// that each give one length by its axis (`Height (in): 28½`, then `Width (in): 110¼`); a line naming a part's
    /// length (`Seat Height (in): 18½`) or another measure (`Weight (lbs): 80`) stays in the block and is not read
    /// (decision 1090). A run labeled as a part's or the package's is never read, and one labeled as the product's own is
    /// taken over a longer one that does not say, unless that one agrees with it (decision 1611).
    static func visibleDimensions(_ text: String) -> StructuredDimensions? {
        dimensions(of: sizeRuns(text))
    }

    /// One run of the product's own that gives at least two lengths, with the words that say which size it is.
    struct SizeRun {
        var axes: [Double?]
        var quote: String
        /// Whether it is labeled as the product's own size.
        var isOwn: Bool
        /// The words before its first length ("Queen: ").
        var label: String
        /// The short line above it, when it has no words of its own: "Queen" over `65"W x 85"D`.
        var heading: String?

        /// Whether both give the same lengths where both give one.
        func agrees(with other: SizeRun) -> Bool {
            zip(axes, other.axes).allSatisfy { a, b in
                guard let a, let b else { return true }
                return abs(a - b) < 0.001
            }
        }
    }

    static func sizeRuns(_ text: String) -> [SizeRun] {
        dimensionRuns(text).compactMap { run in
            let owner = ProductDimensions.owner(of: run.text)
            guard owner != .part else { return nil }
            let found = ProductDimensions.overall(run.text)
            let axes = [found.width, found.depth, found.height]
            guard axes.compactMap({ $0 }).count >= 2 else { return nil }
            return SizeRun(
                axes: axes, quote: String(run.quote.prefix(200)), isOwn: owner == .product,
                label: ProductDimensions.runLabel(run.text), heading: run.heading)
        }
    }

    /// What a page that lists several sizes says of the chosen one.
    enum ChosenSize {
        /// The one line of the chosen size.
        case listed(StructuredDimensions)
        /// The sizes listed are others than the chosen one, named here, or several lines could be its.
        case notListed(String)
        /// The page says nothing that tells its sizes apart.
        case unsaid
    }

    /// The size of the option chosen on the page, when it lists several under their names (decision 2022, amending 1091):
    /// the run whose label is a chosen option's words, or holds them and names no other size ("California King" is
    /// not "King"). A chosen size the page's named sizes leave out gives none of them.
    static func chosenSize(in sources: [String], selection: ProductSelection?) -> ChosenSize {
        let options = (selection?.options ?? []).filter { $0.role != .fabric && $0.role != .legs }
        let names = options.map { (name: SelectionReader.sizeName($0.value), written: $0.value) }.filter {
            $0.name.contains(where: \.isLetter) || $0.name.filter(\.isNumber).count >= 2
        }
        guard !names.isEmpty else { return .unsaid }
        var missing: String?
        for source in sources {
            let runs = sizeRuns(source)
            // How well each run's words name what was chosen: all of them, else a part of them, for each option.
            let scores = runs.map { run -> Int in
                names.reduce(0) { score, option in
                    let labels = SelectionReader.sizeNames(inLabel: run.label)
                    if labels.contains(option.name) || run.heading.map(SelectionReader.sizeName) == option.name {
                        return score + 100
                    }
                    let holds = labels.contains { label in
                        " \(label) ".contains(" \(option.name) ")
                            && SelectionReader.namedSizes(label) == SelectionReader.namedSizes(option.name)
                    }
                    return score + (holds ? 1 : 0)
                }
            }
            if let best = scores.max(), best > 0 {
                let chosen = zip(runs, scores).filter { $0.1 == best }.map(\.0)
                if chosen.allSatisfy({ $0.agrees(with: chosen[0]) }), let found = dimensions(of: chosen) {
                    return .listed(found)
                }
            }
            // Runs under other sizes' names, and none under the chosen one's.
            guard let size = names.first(where: { !SelectionReader.namedSizes($0.name).isEmpty }) else { continue }
            let others = runs.filter { run in
                let heading = run.heading.map(SelectionReader.sizeName).flatMap {
                    SelectionReader.isOnlySizes($0) ? $0 : nil
                }
                let sizes = SelectionReader.namedSizes(SelectionReader.words(run.label) + " " + (heading ?? ""))
                return !sizes.isEmpty && sizes != SelectionReader.namedSizes(size.name)
            }
            if !others.isEmpty, others.count == runs.count || (scores.max() ?? 0) > 0 { missing = size.written }
        }
        return missing.map(ChosenSize.notListed) ?? .unsaid
    }

    /// The fullest run's lengths, one labeled as the product's own first.
    private static func dimensions(of runs: [SizeRun]) -> StructuredDimensions? {
        typealias Run = SizeRun
        func longest(_ runs: [Run]) -> Run? {
            runs.first { $0.axes.allSatisfy { $0 != nil } } ?? runs.first
        }
        guard var best = longest(runs.filter(\.isOwn)) ?? longest(runs) else { return nil }
        if let fuller = runs.first(where: { run in
            run.axes.allSatisfy { $0 != nil }
                && zip(run.axes, best.axes).allSatisfy { $1 == nil || abs($0! - $1!) < 0.001 }
        }) {
            best = fuller
        }
        let values = best.axes.map { axis in axis.map { ReadValue(value: $0, quote: best.quote) } }
        return StructuredDimensions(width: values[0], depth: values[1], height: values[2])
    }

    /// The runs `visibleDimensions` reads, in text order: each line (with a lone unit line after it), and each block of
    /// lines giving one length apiece, at the line that starts it.
    ///
    /// Each comes with the short line just above it when that line gives no length, which may be the size's name.
    static func dimensionRuns(_ text: String) -> [(text: String, quote: String, heading: String?)] {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var runs: [(text: String, quote: String, heading: String?)] = []
        func heading(above index: Int) -> String? {
            guard index > 0 else { return nil }
            let line = lines[index - 1]
            return line.count <= 40 && ProductDimensions.phrases(in: line).isEmpty ? line : nil
        }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.count <= 300, line.contains(where: \.isNumber) {
                if index + 1 < lines.count, lines[index + 1].wholeMatch(of: loneUnit) != nil {
                    let joined = line + " " + lines[index + 1]
                    runs.append((joined, joined, heading(above: index)))
                } else {
                    runs.append((line, line, heading(above: index)))
                }
            }
            if ProductDimensions.labeledLength(line) != nil {
                var phrases: [String] = []
                var quoted: [String] = []
                var end = index
                while end < lines.count, lines[end].count <= 60, isMeasureLine(lines[end]) {
                    if let phrase = ProductDimensions.labeledLength(lines[end]) {
                        phrases.append(phrase)
                        quoted.append(lines[end])
                    }
                    end += 1
                }
                if phrases.count >= 2 {
                    runs.append(
                        (phrases.joined(separator: " x "), quoted.joined(separator: "; "), heading(above: index)))
                    // The block's lines are read as one; none starts a block of its own.
                    for skipped in (index + 1)..<end where skipped < lines.count {
                        let line = lines[skipped]
                        if line.count <= 300, line.contains(where: \.isNumber) { runs.append((line, line, nil)) }
                    }
                    index = end
                    continue
                }
            }
            index += 1
        }
        return runs
    }

    /// A unit alone on its line.
    static var loneUnit: some RegexComponent {
        #/(?i)(in|in\.|inches|inch|cm|mm|ft|feet|")/#
    }

    /// A line of a details list that gives one number under a label: `Height (in): 28½`, `Weight (lbs): 80`, `84" W`.
    static func isMeasureLine(_ line: String) -> Bool {
        ProductDimensions.labeledLength(line) != nil
            || line.wholeMatch(of: #/(?i)[a-z][a-z ]{0,30}(\([a-z.]+\))?\s*:\s*[0-9][0-9 .,/⅛¼⅜½⅝¾⅞-]*\s*[a-z."']*/#)
                != nil
    }

    /// Every distinct unlettered plan size the text lists, one to a line (`24" x 36", 1"D, 6 lbs.`), in text order
    /// (decision 1091), those in feet and inches and round ones too (`5'3" x 7'7"`, `8' Round`; decision 2025). Two lines
    /// give the same size when both lengths agree within a millimeter, in either order.
    static func listedFootprints(_ text: String) -> [ListedFootprint] {
        var found: [ListedFootprint] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let footprint = listedFootprint(trimmed) else { continue }
            if !found.contains(where: { $0.isSameSize(as: footprint) }) { found.append(footprint) }
        }
        return found
    }

    private static func listedFootprint(_ line: String) -> ListedFootprint? {
        guard line.count <= 120 else { return nil }
        if let pair = ProductDimensions.unletteredPair(line) {
            return ListedFootprint(first: pair.first, second: pair.second, quote: line)
        }
        return ProductDimensions.planSize(leading: line).map {
            ListedFootprint(first: $0.first, second: $0.second, quote: line, isRound: $0.isRound ? true : nil)
        }
    }

    /// The listed size a page is read as: the one the selection names (an option whose value is that size), else the
    /// chosen size itself when the page lists only others (decision 2025), else the only one listed; `nil` when
    /// several are listed and the selection names no size, since guessing would give the wrong size (decision 1091).
    static func chosenFootprint(_ listed: [ListedFootprint], selection: ProductSelection?) -> ListedFootprint? {
        let named = (selection?.options ?? []).compactMap { listedFootprint($0.value) }
        let chosen = named.compactMap { size in listed.first { $0.isSameSize(as: size) } }
        if let first = chosen.first { return first }
        if !listed.isEmpty, let first = named.first { return first }
        return listed.count == 1 ? listed[0] : nil
    }

    // MARK: Models and photos

    static func pageModels(page: ProductPage, nodes: [[String: Any]], product: [String: Any]?) -> [PageModelLink] {
        var links: [PageModelLink] = []
        func add(_ raw: String?, _ format: PageModelLink.Format?, _ source: PageModelLink.Source) {
            guard let raw, let url = absolute(raw, base: page.finalURL), let format,
                !links.contains(where: { $0.url == url })
            else { return }
            links.append(PageModelLink(url: url, format: format, source: source))
        }
        for link in page.arLinks { add(link, format(of: link) ?? .usdz, .arLink) }
        for viewer in page.modelViewers { add(viewer.iosSrc, .usdz, .modelViewer) }
        var models = nodes.filter { types(of: $0).contains("3DModel") }
        if let subject = product?["subjectOf"] {
            models += flatten(subject).filter { types(of: $0).contains("3DModel") }
        }
        for model in models {
            let encodings = flatten(model["encoding"] ?? [Any]())
            for encoding in encodings {
                let url = text(encoding["contentUrl"]) ?? text(encoding["url"])
                let declared = text(encoding["encodingFormat"])?.lowercased() ?? ""
                let kind: PageModelLink.Format? =
                    declared.contains("usdz")
                    ? .usdz : declared.contains("gltf-binary") ? .glb : url.flatMap(format(of:))
                add(url, kind, .jsonLD3DModel)
            }
        }
        for viewer in page.modelViewers { add(viewer.src, viewer.src.flatMap(format(of:)) ?? .glb, .modelViewer) }
        // Only the formats the preparer takes: a glTF's separate files and a Reality file are left (decision 800).
        for raw in page.loadedModels ?? [] { add(raw, format(of: raw), .loadedByPage) }
        for viewer in page.cylindoViewers ?? [] {
            for link in CylindoViewerModel.links(for: viewer) { add(link.url, link.format, link.source) }
        }
        return links
    }

    static func format(of url: String) -> PageModelLink.Format? {
        let path = URLComponents(string: url)?.path.lowercased() ?? url.lowercased()
        if path.hasSuffix(".usdz") { return .usdz }
        if path.hasSuffix(".glb") { return .glb }
        return nil
    }

    /// Whether an image is large enough to be a product photo: its short side at least `minimumPhotoSide`, or, for a
    /// lazy image not yet loaded (0 by 0), its declared `srcset` width (decision 542). One the page shows at 300 pixels
    /// or more and declares at 1,000 or more is a photo shown small (decision 1857).
    static func isLarge(_ image: ProductPage.PageImage) -> Bool {
        if image.width == 0 && image.height == 0 { return (image.declaredWidth ?? 0) >= minimumPhotoSide }
        let side = min(image.width, image.height)
        return side >= minimumPhotoSide || (side >= 300 && (image.declaredWidth ?? 0) >= 1000)
    }

    /// The image URLs the page's own product record names: its JSON-LD product's `image`, else its microdata
    /// product's, as the page wrote them. Read as `parse` reads them, for the photos and for a surface's swatch
    /// candidates (decision 1189).
    static func productImageURLs(_ page: ProductPage) -> [String] {
        var nodes: [[String: Any]] = []
        for text in page.jsonLD {
            guard let data = text.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            else { continue }
            nodes.append(contentsOf: flatten(object))
        }
        let canonical = page.canonicalURL.flatMap(ProductIdentifier.canonicalURL)
        if let product = chooseProductNode(nodes: nodes, canonical: canonical, address: page.finalURL) {
            return imageURLs(product["image"])
        }
        if let microdata = page.microdata.first(where: { $0.type.hasSuffix("/Product") || $0.type == "Product" }) {
            return microdata.properties["image"] ?? []
        }
        return []
    }

    /// The page's images that look like swatches (`PhotoText.looksLikeSwatch`, decision 566), in page order, each
    /// with an http or https address: the ones `collectPhotos` never offers as a photo unless the product's record
    /// names them, and a surface's swatch candidates (decision 1189).
    static func swatchLikeImages(
        _ images: [ProductPage.PageImage], base: String, selection: ProductSelection?, productName: String?
    ) -> [ProductPage.PageImage] {
        images.filter {
            imageKey($0.url, base: base) != nil
                && PhotoText.looksLikeSwatch($0, productName: productName, selection: selection)
        }
    }

    /// An image's address resolved against `base`, without its query or fragment: one image's key however a page
    /// sizes it; `nil` unless it is an http or https address.
    static func imageKey(_ raw: String, base: String) -> String? {
        guard let absolute = absolute(raw, base: base), let url = URL(string: absolute) else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.query = nil
        components?.fragment = nil
        return components?.string ?? absolute
    }

    /// The product photos (the record's, then Open Graph's, then the page's large images that are not inside a
    /// control, those naming the selection's hand first), what the page says of each, and the swatches of the
    /// selection's fabric (decision 542).
    static func collectPhotos(
        product: [String], openGraph: [String], images: [ProductPage.PageImage], base: String,
        selection: ProductSelection? = nil, productName: String? = nil
    ) -> (photos: [URL], texts: [String: String], swatches: [URL]) {
        func key(_ raw: String) -> String? { imageKey(raw, base: base) }
        var imagesByKey: [String: ProductPage.PageImage] = [:]
        for image in images {
            if let key = key(image.url), imagesByKey[key] == nil { imagesByKey[key] = image }
        }
        func text(of image: ProductPage.PageImage?, url: URL) -> String {
            let parts = [image?.alt, image?.caption, url.lastPathComponent].compactMap { $0.map(clean) }
            return parts.filter { !$0.isEmpty }.joined(separator: " | ")
        }
        // A swatch, by any of its images on the page, is never offered as a photo (decision 566).
        let swatchKeys = Set(
            swatchLikeImages(images, base: base, selection: selection, productName: productName).compactMap {
                key($0.url)
            })
        var large = images.filter { isLarge($0) && $0.inControl != true }
        if let hand = selection?.handedness {
            let named = large.filter { Handedness.read([$0.alt, $0.caption ?? ""].joined(separator: " ; ")) == hand }
            large = named + large.filter { image in !named.contains { $0.url == image.url } }
        }
        // Photos of other products come after the rest (decision 565).
        let others = large.filter {
            PhotoText.namesOtherProduct(
                [$0.alt, $0.caption ?? ""].joined(separator: " ; "), productName: productName, selection: selection)
        }
        large = large.filter { image in !others.contains { $0.url == image.url } } + others
        var seen: Set<String> = []
        var photos: [URL] = []
        var texts: [String: String] = [:]
        // The product's own photos, in its JSON-LD and og:image, are never taken for swatches (decision 602).
        let named = Set((product + openGraph).compactMap(key))
        for raw in product + openGraph + large.map(\.url) {
            guard let absolute = absolute(raw, base: base), let url = URL(string: absolute), let key = key(raw)
            else { continue }
            guard named.contains(key) || !swatchKeys.contains(key), seen.insert(key).inserted else { continue }
            photos.append(url)
            texts[url.absoluteString] = text(of: imagesByKey[key], url: url)
            if photos.count == ProductListing.maximumPhotos { break }
        }
        var swatches: [URL] = []
        if let fabric = selection?.fabric.map({ words($0.value) }), !fabric.isEmpty {
            for image in images where image.width > 0 && image.height > 0 {
                let ratio = Double(image.width) / Double(image.height)
                guard abs(ratio - 1) <= 0.05, let key = key(image.url), let url = URL(string: key),
                    image.inControl == true || !seen.contains(key)
                else { continue }
                // The whole name, not a part of it: "Made-Up Snow" is not "Made-Up Snow White" (decision 562). A file
                // name may add "swatch" before or after it.
                let file = words(url.deletingPathExtension().lastPathComponent)
                let named =
                    words(image.alt) == fabric
                    || [file, file.replacing(#/^swatch /#, with: ""), file.replacing(#/ swatch$/#, with: "")]
                        .contains(fabric)
                if named, !swatches.contains(url) { swatches.append(url) }
            }
        }
        return (photos, texts, swatches)
    }

    /// `text` lowercased, its letters and digits only, one space between words.
    static func words(_ text: String) -> String {
        String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ")
            .joined(separator: " ")
    }

    /// `raw` resolved against `base` when relative; `nil` unless the result is an `http` or `https` address.
    static func absolute(_ raw: String, base: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed, relativeTo: URL(string: base)) else { return nil }
        let absolute = url.absoluteString
        return Piece.isWebAddress(absolute) ? absolute : nil
    }

    static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
