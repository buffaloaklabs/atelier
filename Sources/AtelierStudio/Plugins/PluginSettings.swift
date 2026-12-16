import AtelierCore
import Foundation

/// Why a run's settings could not be resolved. Neither case carries a value.
public enum PluginSettingsError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A required setting has no value; names the key.
    case missing(String)
    /// A secret could not be read from the store.
    case unreadable(String)
    /// A value holds a control character or a line break, which no URL or header may carry.
    case invalidValue(String)

    public var description: String {
        switch self {
        case .missing(let key): "The setting \(key) is required and has no value."
        case .unreadable(let key): "The secret for the setting \(key) could not be read."
        case .invalidValue(let key): "The value of the setting \(key) holds a line break or a control character."
        }
    }

    /// The key a setting problem is about.
    public var key: String {
        switch self {
        case .missing(let key), .unreadable(let key), .invalidValue(let key): key
        }
    }
}

/// A plugin's settings for one run: the values by key, and the secret ones apart so they feed the redactor
/// (decision 916).
public struct ResolvedSettings: Sendable, Equatable {
    public var values: [String: String]
    /// The values of the settings declared secret.
    public var secretValues: [String]

    public init(values: [String: String] = [:], secretValues: [String] = []) {
        self.values = values
        self.secretValues = secretValues
    }

    /// The values of `manifest`'s declared settings: a secret from `secrets`, the rest from `plain`. A required setting
    /// with no value throws `missing`; an optional one with none is left out.
    public static func resolve(
        manifest: PluginManifest, plain: [String: String], secrets: any PluginSecretStore
    ) throws(PluginSettingsError) -> ResolvedSettings {
        var resolved = ResolvedSettings()
        for setting in manifest.settings {
            let value: String?
            if setting.secret {
                if secrets.hasSecret(plugin: manifest.id, key: setting.key) {
                    do { value = try secrets.secret(plugin: manifest.id, key: setting.key) } catch {
                        throw .unreadable(setting.key)
                    }
                } else {
                    value = nil
                }
            } else {
                value = plain[setting.key]
            }
            guard let value, !value.isEmpty else {
                if setting.required { throw .missing(setting.key) }
                continue
            }
            guard !value.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
                throw .invalidValue(setting.key)
            }
            resolved.values[setting.key] = value
            if setting.secret { resolved.secretValues.append(value) }
        }
        // An optional setting with no value still fills its slot, with nothing.
        for setting in manifest.settings where resolved.values[setting.key] == nil && !setting.required {
            resolved.values[setting.key] = ""
        }
        return resolved
    }

    private static let slot = try! NSRegularExpression(pattern: "\\{([A-Za-z][A-Za-z0-9]{0,31})\\}")

    /// `template` (a URL) with each `{key}` slot of a setting filled by its value, percent-encoded so a value cannot
    /// open a new query parameter, a path segment or another host. A slot naming no setting stays as written, and a
    /// value is never read for slots itself.
    public func substitute(url template: String) -> String {
        fill(template) { Self.encoded($0) }
    }

    /// `template` (a header value) with each slot filled verbatim; `resolve` has refused any value with a line break.
    public func substitute(header template: String) -> String {
        fill(template) { $0 }
    }

    /// `body` with each `{key}` slot of a setting filled inside its string values. The result is serialized as JSON, so
    /// a value is escaped and cannot close a string or add a field; object keys are never read for slots.
    public func substitute(body: PluginJSON) -> PluginJSON {
        switch body {
        case .string(let text): .string(fill(text) { $0 })
        case .array(let items): .array(items.map { substitute(body: $0) })
        case .object(let fields): .object(fields.mapValues { substitute(body: $0) })
        default: body
        }
    }

    private func fill(_ template: String, _ transform: (String) -> String) -> String {
        var result = ""
        var cursor = template.startIndex
        let range = NSRange(template.startIndex..., in: template)
        for match in Self.slot.matches(in: template, range: range) {
            guard let whole = Range(match.range, in: template), let name = Range(match.range(at: 1), in: template),
                let value = values[String(template[name])]
            else { continue }
            result += template[cursor..<whole.lowerBound]
            result += transform(value)
            cursor = whole.upperBound
        }
        result += template[cursor...]
        return result
    }

    /// The one encoding a value takes inside a URL, shared with `SecretRedactor` so the redactor removes exactly what a
    /// substitution writes.
    private static func encoded(_ value: String) -> String {
        SecretRedactor.urlEncoded(value)
    }
}
