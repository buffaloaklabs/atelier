import AtelierCore
import Foundation

/// The owner's settings for paid generation (decision 441): the month's cap in US dollars and the 1Password references
/// of the services' keys, in `ATELIER_DATA_DIR/generation.json`, read by the app and the CLI alike. A reference names a
/// vault and an item; it is not the secret, which is read only when a call needs it.
public struct GenerationSettings: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let defaultMonthlyCapUSD: Decimal = 10
    public static let fileName = "generation.json"

    public var schemaVersion: Int
    public var monthlyCapUSD: Decimal
    public var tripoKeyReference: String?
    public var sketchfabTokenReference: String?

    public init(
        monthlyCapUSD: Decimal = GenerationSettings.defaultMonthlyCapUSD, tripoKeyReference: String? = nil,
        sketchfabTokenReference: String? = nil
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.monthlyCapUSD = monthlyCapUSD
        self.tripoKeyReference = tripoKeyReference
        self.sketchfabTokenReference = sketchfabTokenReference
    }

    /// Whether `text` is a 1Password secret reference: `op://` and a vault, an item and a field.
    public static func isReference(_ text: String) -> Bool {
        guard text.hasPrefix("op://"), !text.contains(where: \.isWhitespace) else { return false }
        return text.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false).count >= 3
            && !text.dropFirst(5).split(separator: "/", omittingEmptySubsequences: false).contains("")
    }

    /// The problems with these settings, each a sentence.
    public var problems: [String] {
        var problems: [String] = []
        if schemaVersion > Self.currentSchemaVersion {
            problems.append("The settings were written by a newer Drawing Room (schema \(schemaVersion)).")
        }
        if monthlyCapUSD < 0 || monthlyCapUSD > 1000 {
            problems.append("The monthly cap must be from $0 to $1,000.")
        }
        for (name, reference) in [("Tripo key", tripoKeyReference), ("Sketchfab token", sketchfabTokenReference)] {
            if let reference, !Self.isReference(reference) {
                problems.append("The \(name)'s reference must be a 1Password reference, op://vault/item/field.")
            }
        }
        return problems
    }

    public static func url(dataDirectory: URL) -> URL {
        dataDirectory.appending(path: fileName)
    }

    /// The settings in `dataDirectory`, or the defaults when there is no file.
    public static func read(dataDirectory: URL) throws(GenerationSettingsError) -> GenerationSettings {
        let url = url(dataDirectory: dataDirectory)
        guard FileManager.default.fileExists(atPath: url.path) else { return GenerationSettings() }
        let settings: GenerationSettings
        do {
            settings = try ContractCoding.decoder.decode(GenerationSettings.self, from: Data(contentsOf: url))
        } catch {
            throw .unreadable(String(describing: error))
        }
        if let problem = settings.problems.first { throw .invalid(problem) }
        return settings
    }

    /// Writes the settings to `dataDirectory`, atomically, refusing invalid ones.
    public func write(to dataDirectory: URL) throws(GenerationSettingsError) {
        if let problem = problems.first { throw .invalid(problem) }
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            try (ContractCoding.encoder.encode(self) + Data("\n".utf8))
                .write(to: Self.url(dataDirectory: dataDirectory), options: .atomic)
        } catch {
            throw .unwritable(error.localizedDescription)
        }
    }
}

public enum GenerationSettingsError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(String)
    case invalid(String)
    case unwritable(String)

    public var description: String {
        switch self {
        case .unreadable(let reason): "The generation settings could not be read: \(reason)"
        case .invalid(let problem): problem
        case .unwritable(let reason): "The generation settings could not be written: \(reason)"
        }
    }
}
