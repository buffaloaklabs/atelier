import AtelierCore
import Foundation

/// A catalog's product as the browser lists it and a covering takes it (decision 2132).
public struct CoveringCatalogProduct: Sendable, Equatable, Identifiable {
    public var catalogID: String
    public var maker: String
    public var entry: CoveringCatalogEntry

    public init(catalogID: String, maker: String, entry: CoveringCatalogEntry) {
        self.catalogID = catalogID
        self.maker = maker
        self.entry = entry
    }

    public init(_ match: CoveringMatch) {
        self.init(catalogID: match.catalogID, maker: match.maker, entry: match.entry)
    }

    public var id: String { "\(catalogID)/\(entry.id)" }

    /// The reference a covering keeps, its name cut to what a covering may hold.
    public var product: CoveringProduct {
        CoveringProduct(
            catalogID: catalogID, entryID: entry.id,
            name: String(entry.name.prefix(WindowCovering.maximumMaterialLength)))
    }

    /// The cloth's name: its family, else the product's own name.
    public var family: String { entry.family ?? entry.name }
}

/// The products of a kind of covering, by family, narrowed by words and an opacity (decision 2132).
public struct CoveringBrowse: Sendable, Equatable {
    public struct Family: Sendable, Equatable, Identifiable {
        public var name: String
        public var maker: String
        public var products: [CoveringCatalogProduct]

        /// Whether a product of it may be suggested; the others are listed after it.
        var isSuggested: Bool { products.contains { $0.entry.suggested != false } }

        public var id: String { "\(maker)/\(name)" }
    }

    public var type: CoveringType
    public var opacity: CoveringOpacity?
    /// The one maker shown, `nil` for all (decision 2144).
    public var maker: String?
    /// Every word must be in the product's name, family, color, material or maker, in any order.
    public var search: String

    public init(type: CoveringType, opacity: CoveringOpacity? = nil, maker: String? = nil, search: String = "") {
        self.type = type
        self.opacity = opacity
        self.maker = maker
        self.search = search
    }

    /// The families with a product left, in the catalogs' order, those with none that may be suggested last
    /// (decision 2144).
    public func families(in catalogs: [CoveringCatalog]) -> [Family] {
        let words = Self.folded(search).split(whereSeparator: \.isWhitespace)
        var families: [Family] = []
        var places: [String: Int] = [:]
        for catalog in catalogs where maker == nil || catalog.maker == maker {
            for entry in catalog.entries where entry.type == type {
                if let opacity, entry.opacity != opacity { continue }
                let product = CoveringCatalogProduct(catalogID: catalog.id, maker: catalog.maker, entry: entry)
                if !words.isEmpty {
                    let text = Self.folded(
                        [entry.name, entry.family, entry.colorName, entry.material, catalog.maker].compactMap { $0 }
                            .joined(separator: " "))
                    guard words.allSatisfy({ text.contains($0) }) else { continue }
                }
                let family = Family(name: product.family, maker: catalog.maker, products: [product])
                if let place = places[family.id] {
                    families[place].products.append(product)
                } else {
                    places[family.id] = families.count
                    families.append(family)
                }
            }
        }
        return families.filter(\.isSuggested) + families.filter { !$0.isSuggested }
    }

    /// The makers with a covering of `type`, by name.
    public static func makers(of type: CoveringType, in catalogs: [CoveringCatalog]) -> [String] {
        Set(catalogs.filter { $0.entries.contains { $0.type == type } }.map(\.maker))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The kinds of covering the catalogs hold, in `CoveringType`'s order.
    public static func types(in catalogs: [CoveringCatalog]) -> [CoveringType] {
        let held = Set(catalogs.flatMap { $0.entries.map(\.type) })
        return CoveringType.allCases.filter { $0 != .none && held.contains($0) }
    }

    fileprivate static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The catalogs' products by kind, cloth and color, as another program names them, letter case and accents aside
/// (decision 2133). Built once for a read of the catalogs, which can hold hundreds.
public struct CoveringProductIndex: Sendable, Equatable {
    private struct Key: Hashable {
        var type: CoveringType
        var family: String
        var color: String
    }

    private var products: [Key: [CoveringCatalogProduct]] = [:]
    private var byID: [String: [CoveringCatalogProduct]] = [:]

    public init(_ catalogs: [CoveringCatalog] = []) {
        for catalog in catalogs {
            for entry in catalog.entries {
                let product = CoveringCatalogProduct(catalogID: catalog.id, maker: catalog.maker, entry: entry)
                byID[entry.id, default: []].append(product)
                guard let family = entry.family, let color = entry.colorName else { continue }
                let key = Key(
                    type: entry.type, family: CoveringBrowse.folded(family), color: CoveringBrowse.folded(color))
                products[key, default: []].append(product)
            }
        }
    }

    /// The products of `type` in this cloth and color, `maker`'s when one is named; several when it comes in
    /// several weaves.
    public func products(type: CoveringType, family: String?, color: String?, maker: String? = nil)
        -> [CoveringCatalogProduct]
    {
        guard let family, let color else { return [] }
        let named =
            products[Key(type: type, family: CoveringBrowse.folded(family), color: CoveringBrowse.folded(color))] ?? []
        guard let maker = maker.map(CoveringBrowse.folded) else { return named }
        return named.filter { CoveringBrowse.folded($0.maker) == maker }
    }

    /// `maker`'s products with this ID in its catalog: one, unless two catalogs of the maker hold it.
    public func products(id: String, maker: String) -> [CoveringCatalogProduct] {
        (byID[id] ?? []).filter { CoveringBrowse.folded($0.maker) == CoveringBrowse.folded(maker) }
    }
}

extension CoveringCatalogEntry {
    /// The texture of a covering in this product, with its swatch stored as `image`; `nil` for a product with none.
    public func texture(storedAs image: SurfaceImage) -> CoveringTexture? {
        guard self.image != nil, let imageWidth, let imageHeight else { return nil }
        return CoveringTexture(image: image, width: imageWidth, height: imageHeight)
    }
}

extension CoveringForm {
    /// Makes the form's covering this product: its type, color, cloth and how it is made, keeping the mount, a drapery's
    /// length and the description, unless that is the window board's, which names the cloth it chose. `keepingFields`
    /// keeps the color, opacity and material already entered, as taking a match for a color someone measured does, and
    /// fills those left empty.
    public mutating func take(
        _ chosen: CoveringCatalogProduct, texture: CoveringTexture?, keepingFields: Bool = false
    ) {
        let entry = chosen.entry
        let hasNoColor = if case .success(let entered) = colorForm.finish() { entered.color == nil } else { false }
        if !keepingFields { type = entry.type }
        if !keepingFields || opacity == nil { opacity = entry.opacity }
        if !keepingFields || material.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            material = String((entry.material ?? entry.family ?? "").prefix(WindowCovering.maximumMaterialLength))
        }
        if !keepingFields || hasNoColor {
            colorForm = FinishForm(entry.color.map { SurfaceFinish(kind: .other, color: $0, source: .lab) })
        }
        if !keepingFields, case .imported(from: .houseProject, _) = original?.source,
            description == original?.description
        {
            description = ""
        }
        product = chosen.product
        construction = entry.construction
        self.texture = texture
        texturedColor = enteredColor
    }

    /// Whether the covering is this product with all that comes with it: not one chosen before its catalog had a swatch.
    public func holds(_ chosen: CoveringCatalogProduct) -> Bool {
        guard product == chosen.product, construction == chosen.entry.construction else { return false }
        return chosen.entry.image == nil || (texture != nil && enteredColor == texturedColor)
    }

    /// Lets go of the product, and of what came with it.
    public mutating func clearProduct() {
        product = nil
        texture = nil
        construction = nil
    }
}
