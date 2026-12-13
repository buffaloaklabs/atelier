import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The addresses of a Cylindo viewer's AR model (decision 857), from made-up viewers.
struct CylindoViewerModelTests {
    private static func entry(_ provenance: CatalogProvenance) -> CatalogEntry {
        CatalogEntry(
            id: "made-up-sofa", identifiers: [], name: "Made-Up Sofa", productURL: "https://shop.example.com/p/sofa",
            provenance: provenance, createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0))
    }

    @Test func aViewerWithNoFeaturesAsksForTheProductAlone() {
        let links = CylindoViewerModel.links(for: .init(customerID: "42", code: "MADE UP/ONE"))
        let base = "https://content.cylindo.com/api/v2/42/products/MADE%20UP%2FONE/AR/MADE%20UP%2FONE"
        #expect(
            links.map(\.url) == [
                "\(base).usdz?ignoreUnknownFeatures=true", "\(base).glb?ignoreUnknownFeatures=true",
            ])
        #expect(links.map(\.format) == [.usdz, .glb])
    }

    @Test func aViewerWhoseCustomerIsNoNumberOrWhoseCodeIsEmptyGivesNone() {
        #expect(CylindoViewerModel.links(for: .init(customerID: "12a", code: "MADE-UP")).isEmpty)
        #expect(CylindoViewerModel.links(for: .init(customerID: "1234567890123", code: "MADE-UP")).isEmpty)
        #expect(CylindoViewerModel.links(for: .init(customerID: "12", code: " ")).isEmpty)
    }

    @Test func featuresAreReadFromTheConfiguration() {
        typealias Feature = CylindoViewerModel.Feature
        #expect(
            CylindoViewerModel.features("UPHOLSTERY:A1,LEG%20FINISH:B2,:C3,NOVALUE:,PLAIN")
                == [Feature(name: "UPHOLSTERY", value: "A1"), Feature(name: "LEG FINISH", value: "B2")])
        #expect(CylindoViewerModel.encoded("LEG FINISH:B&2") == "LEG%20FINISH:B%262")
    }

    /// A configuration from a viewer's live features, each name and value percent-encoded as the reading script writes
    /// them, keeps a comma or colon inside a value or a name (decision 858).
    @Test func encodedCommasAndColonsSurvive() {
        typealias Feature = CylindoViewerModel.Feature
        #expect(
            CylindoViewerModel.features("SIZE:FULL%2C%20QUEEN,TIME:12%3A30,A%3AB:C,PLAIN:X:Y")
                == [
                    Feature(name: "SIZE", value: "FULL, QUEEN"), Feature(name: "TIME", value: "12:30"),
                    Feature(name: "A:B", value: "C"), Feature(name: "PLAIN", value: "X:Y"),
                ])
        let links = CylindoViewerModel.links(
            for: .init(customerID: "42", code: "MADE-UP", configuration: "SIZE:FULL%2C%20QUEEN,A%3AB:12%3A30"))
        #expect(
            links.first?.url
                == "https://content.cylindo.com/api/v2/42/products/MADE-UP/AR/MADE-UP.usdz?ignoreUnknownFeatures=true"
                + "&feature=SIZE:FULL%2C%20QUEEN&feature=A%3AB:12:30")
    }

    /// Two viewers' links keep the viewers' order at each format: the first viewer's USDZ, the second's, then the GLBs
    /// (decision 858).
    @Test func aFirstViewersLinksComeFirstAtEachFormat() {
        let first = CylindoViewerModel.links(for: .init(customerID: "42", code: "MADE-UP", configuration: "A:1"))
        let second = CylindoViewerModel.links(for: .init(customerID: "42", code: "MADE-UP", configuration: "A:2"))
        #expect(PageModelLink.preferred(first + second) == [first[0], second[0], first[1], second[1]])
    }

    /// A catalog entry whose model came from Cylindo's content service is the maker's own model (decision 858).
    @Test func anEntryFromCylindoIsTheMakersOwnModel() throws {
        let link = try #require(CylindoViewerModel.links(for: .init(customerID: "42", code: "MADE-UP")).first)
        #expect(CylindoViewerModel.madeTheModel(of: Self.entry(.pageModel(url: link.url))))
        #expect(!CylindoViewerModel.madeTheModel(of: Self.entry(.pageModel(url: "https://models.example.com/a.usdz"))))
        #expect(!CylindoViewerModel.madeTheModel(of: Self.entry(.ownerScan)))
    }
}
