import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Browsing a covering catalog and taking a product (decision 2132).
struct CoveringBrowseTests {
    static func entry(
        _ id: String, _ type: CoveringType, _ family: String?, _ color: String, opacity: CoveringOpacity? = nil
    ) -> CoveringCatalogEntry {
        CoveringCatalogEntry(
            id: id, name: "\(family ?? "Example Plain") \(color)", type: type, opacity: opacity,
            color: LabColor(l: 60, a: 2, b: 8), colorName: color, family: family)
    }

    static let catalogs = [
        CoveringCatalog(
            id: "one", maker: "Example Shades Co.", title: "One",
            entries: [
                entry("a", .roller, "Example Linen", "Sand", opacity: .lightFiltering),
                entry("b", .roller, "Example Weave", "Sand", opacity: .blackout),
                entry("c", .roller, "Example Linen", "Café", opacity: .blackout),
                entry("d", .woodBlind, "Example Ash", "Sand"),
                entry("e", .roller, nil, "Slate"),
            ])
    ]

    @Test func familiesHoldTheirColorsInTheCatalogsOrder() {
        let families = CoveringBrowse(type: .roller).families(in: Self.catalogs)
        #expect(families.map(\.name) == ["Example Linen", "Example Weave", "Example Plain Slate"])
        #expect(families[0].products.map(\.entry.id) == ["a", "c"])
        #expect(CoveringBrowse.types(in: Self.catalogs) == [.roller, .woodBlind])
    }

    @Test func productsOfOneColorAreToldApartByTheLightTheyLetIn() {
        var entry = Self.entry("a", .roller, "Example Linen", "Sand", opacity: .sheer)
        #expect(CoveringText.light(entry) == CoveringText.opacity(.sheer))
        entry.construction = CoveringConstruction(openness: 0.03)
        #expect(CoveringText.light(entry) == "\(CoveringText.opacity(.sheer)), 3% open")
        entry.opacity = nil
        entry.construction = CoveringConstruction(top: .open)
        #expect(CoveringText.light(entry) == nil)
    }

    @Test func wordsAndOpacityNarrowTheList() {
        func ids(_ search: String, _ opacity: CoveringOpacity? = nil) -> [String] {
            CoveringBrowse(type: .roller, opacity: opacity, search: search).families(in: Self.catalogs)
                .flatMap { $0.products.map(\.entry.id) }
        }
        #expect(ids("sand") == ["a", "b"])
        #expect(ids("  cafe LINEN ") == ["c"])
        #expect(ids("", .blackout) == ["b", "c"])
        #expect(ids("walnut").isEmpty)
    }

    @Test func aMakerNarrowsTheListAndProductsOnlyAPersonPicksComeLast() {
        var outdoor = Self.entry("x", .roller, "Example Outdoor", "Sand")
        outdoor.suggested = false
        let catalogs =
            [CoveringCatalog(id: "zero", maker: "Example Abroad", title: "Zero", entries: [outdoor])] + Self.catalogs
        #expect(
            CoveringBrowse(type: .roller).families(in: catalogs).map(\.name)
                == ["Example Linen", "Example Weave", "Example Plain Slate", "Example Outdoor"])
        #expect(
            CoveringBrowse(type: .roller, maker: "Example Abroad").families(in: catalogs).map(\.name)
                == ["Example Outdoor"])
        #expect(CoveringBrowse.makers(of: .roller, in: catalogs) == ["Example Abroad", "Example Shades Co."])
        #expect(CoveringBrowse.makers(of: .woodBlind, in: catalogs) == ["Example Shades Co."])
    }

    @Test func productsAreFoundByTheirFamilyAndColor() {
        func find(_ type: CoveringType, _ family: String?, _ color: String?, _ list: [CoveringCatalog]) -> [String] {
            CoveringProductIndex(list).products(type: type, family: family, color: color).map(\.entry.id)
        }
        #expect(find(.roller, "example linen", "CAFE", Self.catalogs) == ["c"])
        #expect(find(.woodBlind, "Example Linen", "Sand", Self.catalogs).isEmpty)
        #expect(find(.roller, "Example Linen", nil, Self.catalogs).isEmpty)
        #expect(find(.roller, "Example Linen", "Sand", Self.catalogs + Self.catalogs) == ["a", "a"])
    }

    @Test func takingAProductFillsTheFormAndClearingItLetsGo() throws {
        var entry = Self.entry("a", .roller, "Example Linen", "Sand", opacity: .lightFiltering)
        entry.construction = CoveringConstruction(top: .metalFascia)
        entry.image = "one/a.jpg"
        entry.imageWidth = 0.1
        entry.imageHeight = 0.08
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .jpg)
        let texture = try #require(entry.texture(storedAs: image))
        let product = CoveringCatalogProduct(catalogID: "one", maker: "Example Shades Co.", entry: entry)
        var form = CoveringForm(WindowCovering(type: .honeycomb, mount: .inside, source: .lab))
        form.take(product, texture: texture)
        let made = try form.covering().get()
        #expect(made.type == .roller && made.mount == .inside && made.opacity == .lightFiltering)
        #expect(made.product == product.product && made.material == "Example Linen")
        #expect(made.texture == texture && made.construction == entry.construction)
        // Opened again and saved as it is, it keeps both.
        #expect(try CoveringForm(made).covering().get() == made)

        // A color typed over the cloth's is what is drawn; the original one brings the cloth back.
        var recolored = form
        recolored.l = "30"
        #expect(try recolored.covering().get().texture == nil)
        recolored.l = form.l
        #expect(try recolored.covering().get().texture == texture)

        form.clearProduct()
        let plain = try form.covering().get()
        #expect(plain.product == nil && plain.texture == nil && plain.construction == nil)
    }

    @Test func takingAMatchKeepsWhatWasEntered() throws {
        let measured = LabColor(l: 71, a: 1, b: 4)
        var form = CoveringForm(
            WindowCovering(type: .roller, material: "linen", color: measured, source: .lab))
        let entry = Self.entry("a", .roller, "Example Linen", "Sand", opacity: .blackout)
        form.take(
            CoveringCatalogProduct(catalogID: "one", maker: "Example Shades Co.", entry: entry), texture: nil,
            keepingFields: true)
        let made = try form.covering().get()
        #expect(made.color == measured && made.material == "linen" && made.product?.entryID == "a")
        // What was left empty is the product's.
        #expect(made.opacity == .blackout)
        var empty = CoveringForm(WindowCovering(type: .roller, source: .lab))
        empty.take(
            CoveringCatalogProduct(catalogID: "one", maker: "Example Shades Co.", entry: entry), texture: nil,
            keepingFields: true)
        #expect(try empty.covering().get().color == entry.color)
    }

    /// A product chosen before its catalog had a swatch can be taken again for it.
    @Test func aProductWithoutItsSwatchIsNotHeldWhole() {
        var entry = Self.entry("a", .roller, "Example Linen", "Sand")
        var product = CoveringCatalogProduct(catalogID: "one", maker: "Example Shades Co.", entry: entry)
        var form = CoveringForm(nil)
        form.take(product, texture: nil)
        #expect(form.holds(product))
        entry.image = "one/a.jpg"
        entry.imageWidth = 0.1
        entry.imageHeight = 0.08
        product.entry = entry
        #expect(!form.holds(product))
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .jpg)
        form.take(product, texture: entry.texture(storedAs: image))
        #expect(form.holds(product))
        form.l = "30"
        #expect(!form.holds(product))
    }

    @Test func theBoardsDescriptionGoesWithItsCloth() throws {
        let product = CoveringCatalogProduct(
            catalogID: "one", maker: "Example Shades Co.", entry: Self.entry("a", .roller, "Example Linen", "Sand"))
        for (source, kept) in [
            (FinishSource.imported(from: .houseProject, value: "full"), nil), (.lab, "Roller, Example Weave"),
        ] {
            var form = CoveringForm(
                WindowCovering(type: .roller, description: "Roller, Example Weave", source: source))
            form.take(product, texture: nil)
            #expect(try form.covering().get().description == kept)
        }
    }
}
