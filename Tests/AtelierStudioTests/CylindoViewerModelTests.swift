import Testing

@testable import AtelierStudio

/// The addresses of a Cylindo viewer's AR model (decision 857), from made-up viewers.
struct CylindoViewerModelTests {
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
        #expect(
            CylindoViewerModel.features("UPHOLSTERY:A1,LEG%20FINISH:B2,:C3,NOVALUE:,PLAIN")
                == ["UPHOLSTERY:A1", "LEG FINISH:B2"])
        #expect(CylindoViewerModel.encoded("LEG FINISH:B&2") == "LEG%20FINISH:B%262")
    }
}
