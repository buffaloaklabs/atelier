import Foundation

/// The AR model of a Cylindo viewer on a product page (decision 857). A page that shows its product in Cylindo's viewer
/// (`<cylindo-viewer customer-id="…" code="…" configuration="…">`) spins rendered frames and names no model file, but
/// Cylindo's content service holds the product's AR model, as USDZ and GLB, at an address Cylindo's own viewer script
/// builds from the customer, the product's code and the features shown: `/api/v2/<customer>/products/<code>/AR/<code>.usdz`
/// with one `feature=<name>:<value>` per feature. Nothing is asked first; the addresses go down the page-model path
/// like any other link, and a product with no AR model is a download the preparer notes and passes over.
public enum CylindoViewerModel {
    /// Cylindo's content service: the only host an address is made for, whatever proxy a page's viewer names.
    public static let contentHost = "content.cylindo.com"

    /// The viewer's AR model as a USDZ and then a GLB, or none when the viewer's customer is not a number of at most
    /// 12 digits or its code is empty or longer than 200 characters.
    public static func links(for viewer: ProductPage.CylindoViewer) -> [PageModelLink] {
        let customer = viewer.customerID.trimmingCharacters(in: .whitespaces)
        let code = viewer.code.trimmingCharacters(in: .whitespaces)
        guard (1...12).contains(customer.count), customer.allSatisfy({ $0.isASCII && $0.isNumber }),
            (1...200).contains(code.count)
        else { return [] }
        let features = Self.features(viewer.configuration)
        let query = (["ignoreUnknownFeatures=true"] + features.map { "feature=\(encoded($0))" })
            .joined(separator: "&")
        return [PageModelLink.Format.usdz, .glb].compactMap { format in
            let path = "/api/v2/\(customer)/products/\(encoded(code))/AR/\(encoded(code))"
            let address = "https://\(contentHost)\(path).\(format.rawValue)?\(query)"
            guard URL(string: address) != nil else { return nil }
            return PageModelLink(url: address, format: format, source: .cylindoViewer)
        }
    }

    /// The features of a viewer's `configuration`, each `<name>:<value>` with its percent escapes read
    /// (`LEG%20FINISH:B2` is `LEG FINISH:B2`); an entry with no name or no value is left out.
    static func features(_ configuration: String) -> [String] {
        configuration.split(separator: ",").compactMap { part in
            let feature = (String(part).removingPercentEncoding ?? String(part))
                .trimmingCharacters(in: .whitespaces)
            guard let colon = feature.firstIndex(of: ":"), colon != feature.startIndex,
                feature.index(after: colon) != feature.endIndex
            else { return nil }
            return feature
        }
    }

    /// `text` percent-encoded as Cylindo's viewer writes it: letters, digits, `-._~` and `:` kept, every other byte
    /// escaped.
    static func encoded(_ text: String) -> String {
        var kept = CharacterSet(charactersIn: "-._~:")
        kept.formUnion(CharacterSet(charactersIn: "a"..."z"))
        kept.formUnion(CharacterSet(charactersIn: "A"..."Z"))
        kept.formUnion(CharacterSet(charactersIn: "0"..."9"))
        return text.addingPercentEncoding(withAllowedCharacters: kept) ?? text
    }
}
