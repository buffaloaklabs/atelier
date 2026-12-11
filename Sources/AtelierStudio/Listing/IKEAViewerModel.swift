import AtelierCore
import Foundation

/// IKEA's 3D viewer's model of a product, for an IKEA page that lists no model of its own (decision 597). IKEA's
/// product pages rarely link a model; the viewer a shopper opens asks IKEA's viewer service for one. This asks the same
/// question once, through the listing's `HTTPTransport`, and takes the answer's `modelUrl` only on IKEA's own service
/// host; the model then goes down the page-model path like any other (download, Draco, WebP, preparation).
public enum IKEAViewerModel {
    /// IKEA's public 3D viewer client ID, as IKEA's own site script sends it with every viewer request (its
    /// `APP_ROTERA_KEY`). Used with the owner's permission (decision 597). It is not a secret and not the owner's: a
    /// change on IKEA's side shows as a 401 or 403, which `find` reports as the key having changed.
    public static let clientID = "4863e7d2-1428-4324-890b-ae5dede24fc6"
    /// The viewer service's host: the only host a request is sent to and a `modelUrl` is accepted from.
    public static let serviceHost = "web-api.ikea.com"

    /// The product an IKEA page is for, as the viewer service names it.
    public struct Product: Sendable, Equatable {
        /// The country and language from the page's path: `us` and `en` in `/us/en/p/…`.
        public var country: String
        public var language: String
        /// The item number, eight digits.
        public var itemNumber: String
    }

    /// Whether `host` is `ikea.com` or one of its subdomains.
    public static func isIKEA(host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "ikea.com" || host.hasSuffix(".ikea.com")
    }

    /// The product of the IKEA page at `pageURL`, whose path must be a product page's, `/<country>/<language>/p/…`:
    /// the country and language are the path's first two parts, two letters each, and the item number the eight digits that end the last part (`…-made-up-oak-10203040`), else
    /// the page's maker part number with its dots taken out (`102.030.40`). `nil` for any other page.
    public static func product(pageURL: String, identifiers: [ProductIdentifier] = []) -> Product? {
        guard let url = URL(string: pageURL), url.scheme == "https", isIKEA(host: url.host()) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        let country = parts[0].lowercased()
        let language = parts[1].lowercased()
        let letters = { (text: String) in text.count == 2 && text.allSatisfy { $0.isASCII && $0.isLetter } }
        // A product page's path is `/<country>/<language>/p/<name-and-number>/`; any other page is not a product's.
        guard letters(country), letters(language), parts.count >= 4, parts[2] == "p" else { return nil }
        var item: String?
        if let last = parts.last, let digits = trailingItemNumber(last) {
            item = digits
        } else {
            for case .makerPart(_, let mpn) in identifiers {
                let digits = mpn.replacingOccurrences(of: ".", with: "")
                if digits.count == 8, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) {
                    item = digits
                    break
                }
            }
        }
        guard let item else { return nil }
        return Product(country: country, language: language, itemNumber: item)
    }

    /// The eight digits that end `component`, after a hyphen or a hyphen and `s` (a combination's number), else `nil`.
    static func trailingItemNumber(_ component: String) -> String? {
        let digits = String(component.reversed().prefix { $0.isASCII && $0.isNumber }.reversed())
        guard digits.count == 8 else { return nil }
        let before = component.dropLast(8)
        guard before.isEmpty || before.hasSuffix("-") || before.lowercased().hasSuffix("-s") else { return nil }
        return digits
    }

    /// The viewer service's address for `product`.
    public static func requestURL(for product: Product) -> URL {
        URL(
            string:
                "https://\(serviceHost)/\(product.country)/\(product.language)/rotera/data/model/\(product.itemNumber)/"
        )!
    }

    /// The request IKEA's viewer makes, headers and all.
    public static func request(for product: Product) -> HTTPRequest {
        HTTPRequest(
            url: requestURL(for: product),
            headers: [
                "Accept": "application/json;version=2", "Content-Type": "application/json", "x-client-id": clientID,
            ])
    }

    /// What the viewer service said.
    public enum Answer: Sendable, Equatable {
        /// A model, as a page link whose source is IKEA's viewer.
        case model(PageModelLink)
        /// No model, and why, as a sentence.
        case none(String)
    }

    /// Asks IKEA's viewer service for `product`'s model, once.
    public static func find(_ product: Product, transport: any HTTPTransport) async -> Answer {
        let response: HTTPResponse
        do {
            response = try await transport.data(for: request(for: product))
        } catch {
            return .none("IKEA's 3D viewer could not be asked for a model: \(error.description)")
        }
        switch response.status {
        case 200: break
        case 204, 404: return .none("IKEA's 3D viewer has no model of this product.")
        case 401, 403:
            return .none(
                "IKEA's 3D viewer refused the request: its viewer key has changed, so Drawing Room's no longer works.")
        default: return .none("IKEA's 3D viewer answered with status \(response.status).")
        }
        guard response.body.isEmpty == false else { return .none("IKEA's 3D viewer has no model of this product.") }
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
            let address = object["modelUrl"] as? String, !address.isEmpty
        else { return .none("IKEA's 3D viewer's answer names no model.") }
        guard let url = URL(string: address), url.scheme == "https", url.host()?.lowercased() == serviceHost else {
            return .none("IKEA's 3D viewer named a model outside \(serviceHost), so it was not used.")
        }
        let format: PageModelLink.Format = url.pathExtension.lowercased() == "usdz" ? .usdz : .glb
        return .model(PageModelLink(url: url.absoluteString, format: format, source: .ikeaViewer))
    }
}
