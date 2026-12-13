import AtelierCore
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
        let query =
            (["ignoreUnknownFeatures=true"]
            + features.map { "feature=\(encoded($0.name, keepingColon: false)):\(encoded($0.value))" })
            .joined(separator: "&")
        return [PageModelLink.Format.usdz, .glb].compactMap { format in
            let path = "/api/v2/\(customer)/products/\(encoded(code))/AR/\(encoded(code))"
            let address = "https://\(contentHost)\(path).\(format.rawValue)?\(query)"
            guard URL(string: address) != nil else { return nil }
            return PageModelLink(url: address, format: format, source: .cylindoViewer)
        }
    }

    /// Whether `entry`'s model came from a Cylindo viewer's AR model: the maker's own model, made in the fabric, legs
    /// and size the page's viewer showed, so nothing is finished on it (decision 858).
    public static func madeTheModel(of entry: CatalogEntry) -> Bool {
        guard case .pageModel(let url) = entry.provenance else { return false }
        return URLComponents(string: url)?.host?.lowercased() == contentHost
    }

    /// One feature of a viewer's configuration: its name and the value shown, percent escapes read.
    struct Feature: Equatable {
        var name: String
        var value: String
    }

    /// The features of a viewer's `configuration`, each `<name>:<value>`, split at the first colon and then each side's
    /// percent escapes read (`LEG%20FINISH:B2` is `LEG FINISH` and `B2`), so a name or value the page's live features
    /// gave with an escaped comma or colon keeps it (decision 858); an entry with no name or no value is left out.
    static func features(_ configuration: String) -> [Feature] {
        configuration.split(separator: ",").compactMap { part in
            guard let colon = part.firstIndex(of: ":") else { return nil }
            let read = { (raw: Substring) in
                (String(raw).removingPercentEncoding ?? String(raw)).trimmingCharacters(in: .whitespaces)
            }
            let name = read(part[..<colon])
            let value = read(part[part.index(after: colon)...])
            guard !name.isEmpty, !value.isEmpty else { return nil }
            return Feature(name: name, value: value)
        }
    }

    /// `text` percent-encoded as Cylindo's viewer writes it: letters, digits, `-._~` and, unless `keepingColon` is
    /// false (a feature's name, whose first colon ends it), `:` kept, every other byte escaped.
    static func encoded(_ text: String, keepingColon: Bool = true) -> String {
        var kept = CharacterSet(charactersIn: keepingColon ? "-._~:" : "-._~")
        kept.formUnion(CharacterSet(charactersIn: "a"..."z"))
        kept.formUnion(CharacterSet(charactersIn: "A"..."Z"))
        kept.formUnion(CharacterSet(charactersIn: "0"..."9"))
        return text.addingPercentEncoding(withAllowedCharacters: kept) ?? text
    }
}
