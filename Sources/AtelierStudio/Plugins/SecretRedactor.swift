import Foundation

/// Removes a run's secrets from any text before it is shown, logged, stored or thrown (decision 916). Each secret is
/// matched as written, percent-encoded, and in base64 (alone or inside a longer encoded string, in every alignment).
/// A secret shorter than `minimumSecretLength` is ignored, not redacted: redacting a short value would mangle ordinary
/// text, and `plugins set` refuses to save one.
public struct SecretRedactor: Sendable {
    public static let minimumSecretLength = 6
    public static let replacement = "[redacted]"

    /// Every form to remove, longest first so a long form is not left half-replaced by a shorter one inside it.
    private let forms: [String]

    public init(secrets: [String]) {
        var found: Set<String> = []
        for secret in secrets where secret.count >= Self.minimumSecretLength {
            found.insert(secret)
            for allowed in [CharacterSet.alphanumerics, .urlQueryAllowed, .urlPathAllowed, .urlHostAllowed] {
                if let encoded = secret.addingPercentEncoding(withAllowedCharacters: allowed), encoded != secret {
                    found.insert(encoded)
                    found.insert(Self.lowercasingEscapes(encoded))
                }
            }
            let substituted = Self.urlEncoded(secret)
            if substituted != secret {
                found.insert(substituted)
                found.insert(Self.lowercasingEscapes(substituted))
            }
            found.formUnion(Self.base64Forms(of: secret))
        }
        forms = found.filter { $0.count >= Self.minimumSecretLength }.sorted { ($0.count, $0) > ($1.count, $1) }
    }

    public func redact(_ text: String) -> String {
        var result = text
        for form in forms where result.contains(form) {
            result = result.replacingOccurrences(of: form, with: Self.replacement)
        }
        return result
    }

    public func contains(_ text: String) -> Bool {
        forms.contains { text.contains($0) }
    }

    /// How a value is written inside a URL by `PluginSettings.substitute(url:)`: every character but the unreserved
    /// ones (letters, digits, `-`, `_`, `.`, `~`) is percent-encoded, and a value of only dots has them encoded too.
    public static func urlEncoded(_ value: String) -> String {
        let unreserved = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")
        let text = value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
        return text.allSatisfy { $0 == "." } ? text.replacingOccurrences(of: ".", with: "%2E") : text
    }

    /// `%5F` as `%5f`, for text that wrote its escapes in lowercase.
    private static func lowercasingEscapes(_ encoded: String) -> String {
        var result = ""
        var iterator = encoded.makeIterator()
        while let character = iterator.next() {
            result.append(character)
            if character == "%" {
                for _ in 0..<2 { if let hex = iterator.next() { result.append(contentsOf: hex.lowercased()) } }
            }
        }
        return result
    }

    /// The stretch of a base64 string that holds `secret` whatever precedes and follows it: the standard and the URL
    /// alphabets, for each of the three alignments, without the characters a neighbor can change.
    private static func base64Forms(of secret: String) -> Set<String> {
        var forms: Set<String> = []
        let bytes = Data(secret.utf8)
        let skip = [0, 2, 3]
        for alignment in 0..<3 {
            let encoded = (Data(count: alignment) + bytes).base64EncodedString().replacingOccurrences(of: "=", with: "")
            let middle = String(encoded.dropFirst(skip[alignment]).dropLast())
            guard middle.count >= minimumSecretLength else { continue }
            forms.insert(middle)
            forms.insert(
                middle.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_"))
        }
        return forms
    }
}
