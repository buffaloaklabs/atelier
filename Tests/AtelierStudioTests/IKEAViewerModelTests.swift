import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// IKEA's 3D viewer's model (decision 597), over a made-up page, a made-up item number and made-up answers through a
/// stand-in transport: nothing reaches IKEA.
struct IKEAViewerModelTests {
    static let pageURL = "https://www.ikea.com/us/en/p/madeuppa-cabinet-with-2-drawers-made-up-oak-10203040/"
    static let product = IKEAViewerModel.Product(country: "us", language: "en", itemNumber: "10203040")
    static let requestURL = "https://web-api.ikea.com/us/en/rotera/data/model/10203040/"

    /// A made-up answer in the viewer service's shape.
    static func answer(modelURL: String) -> Data {
        let object: [String: Any] = [
            "productName": "MADEUPPA", "productId": "10203040", "modelUrl": modelURL,
            "measurements": [["measurementType": "width", "value": 900]],
        ]
        return try! JSONSerialization.data(withJSONObject: object)
    }

    @Test func readsTheProductFromAnIKEAAddress() {
        #expect(IKEAViewerModel.product(pageURL: Self.pageURL) == Self.product)
        #expect(
            IKEAViewerModel.product(pageURL: "https://www.ikea.com/gb/en/p/made-up-combination-s10203040/")?.itemNumber
                == "10203040")
        #expect(IKEAViewerModel.product(pageURL: "https://shop.example.com/us/en/p/made-up-10203040/") == nil)
        #expect(IKEAViewerModel.product(pageURL: "https://notikea.com/us/en/p/made-up-10203040/") == nil)
        #expect(IKEAViewerModel.product(pageURL: "http://www.ikea.com/us/en/p/made-up-10203040/") == nil)
        // Only a product page's path, `/<country>/<language>/p/…`, for the address's number and the part number alike.
        #expect(IKEAViewerModel.product(pageURL: "https://www.ikea.com/us/en/cat/made-up-10203040/") == nil)
        #expect(
            IKEAViewerModel.product(
                pageURL: "https://www.ikea.com/us/en/rooms/",
                identifiers: [.makerPart(maker: "IKEA", mpn: "102.030.40")])
                == nil)
        // No number in the address: the page's maker part number, its dots taken out.
        let fromRecord = IKEAViewerModel.product(
            pageURL: "https://www.ikea.com/us/en/p/madeuppa/",
            identifiers: [.makerPart(maker: "IKEA", mpn: "102.030.40")])
        #expect(fromRecord == Self.product)
    }

    @Test func asksOnceWithTheViewersHeaders() async throws {
        let transport = StandInTransport([
            Self.requestURL: .body(
                Self.answer(modelURL: "https://web-api.ikea.com/us/en/rotera/static/models/10203040-mini.glb"))
        ])
        let answer = await IKEAViewerModel.find(Self.product, transport: transport)
        #expect(
            answer
                == .model(
                    PageModelLink(
                        url: "https://web-api.ikea.com/us/en/rotera/static/models/10203040-mini.glb", format: .glb,
                        source: .ikeaViewer)))
        let request = try #require(transport.requests.first)
        #expect(transport.requests.count == 1)
        #expect(request.url.absoluteString == Self.requestURL)
        #expect(request.headers["x-client-id"] == IKEAViewerModel.clientID)
        #expect(request.headers["Accept"] == "application/json;version=2")
    }

    @Test func noModelIsSaid() async {
        let transport = StandInTransport([Self.requestURL: .body(Data(), status: 204)])
        #expect(
            await IKEAViewerModel.find(Self.product, transport: transport)
                == .none("IKEA's 3D viewer has no model of this product."))
    }

    @Test func aRefusalSaysTheKeyChanged() async {
        let transport = StandInTransport([Self.requestURL: .body(Data(), status: 403)])
        guard case .none(let reason) = await IKEAViewerModel.find(Self.product, transport: transport) else {
            Issue.record("expected no model")
            return
        }
        #expect(reason.contains("viewer key has changed"))
    }

    @Test func aModelOnAnotherHostIsRefused() async {
        let transport = StandInTransport([
            Self.requestURL: .body(Self.answer(modelURL: "https://models.example.com/10203040.glb"))
        ])
        guard case .none(let reason) = await IKEAViewerModel.find(Self.product, transport: transport) else {
            Issue.record("expected the model to be refused")
            return
        }
        #expect(reason.contains("outside web-api.ikea.com"))
        #expect(transport.requests.count == 1)
    }
}
