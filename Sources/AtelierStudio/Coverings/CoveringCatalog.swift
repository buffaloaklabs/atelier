import AtelierCore
import Foundation

/// One product entry in an owner-supplied covering catalog (decision 886).
public struct CoveringCatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var type: CoveringType
    public var material: String?
    public var opacity: CoveringOpacity?
    public var color: LabColor?
    public var colorName: String?
    public var mounts: [CoveringMount]?
    /// Minimum supported opening width in meters.
    public var minWidth: Double?
    /// Maximum supported opening width in meters.
    public var maxWidth: Double?
    /// Maximum supported opening height in meters.
    public var maxHeight: Double?
    public var notes: String?
    /// The maker's name for the cloth or wood that comes in several colors (decision 2131).
    public var family: String?
    /// Its swatch, a PNG or JPEG named by its path in the catalog's folder (decision 2131).
    public var image: String?
    /// How wide and how high the swatch is on the covering, in meters. Given with `image`, and only then.
    public var imageWidth: Double?
    public var imageHeight: Double?
    public var construction: CoveringConstruction?
    /// `false` for a product only a person picks, such as an outdoor shade or one layer of a two-layer shade; a designer's
    /// proposal is never made one (decision 2137).
    public var suggested: Bool?

    public init(
        id: String,
        name: String,
        type: CoveringType,
        material: String? = nil,
        opacity: CoveringOpacity? = nil,
        color: LabColor? = nil,
        colorName: String? = nil,
        mounts: [CoveringMount]? = nil,
        minWidth: Double? = nil,
        maxWidth: Double? = nil,
        maxHeight: Double? = nil,
        notes: String? = nil,
        family: String? = nil,
        image: String? = nil,
        imageWidth: Double? = nil,
        imageHeight: Double? = nil,
        construction: CoveringConstruction? = nil,
        suggested: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.material = material
        self.opacity = opacity
        self.color = color
        self.colorName = colorName
        self.mounts = mounts
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.notes = notes
        self.family = family
        self.image = image
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.construction = construction
        self.suggested = suggested
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case material
        case opacity
        case color
        case colorName
        case mounts
        case minWidth
        case maxWidth
        case maxHeight
        case notes
        case family
        case image
        case imageWidth
        case imageHeight
        case construction
        case suggested
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        type = try container.decode(CoveringType.self, forKey: .type)
        material = try container.decodeIfPresent(String.self, forKey: .material)
        opacity = try container.decodeIfPresent(CoveringOpacity.self, forKey: .opacity)
        colorName = try container.decodeIfPresent(String.self, forKey: .colorName)
        mounts = try container.decodeIfPresent([CoveringMount].self, forKey: .mounts)
        minWidth = try container.decodeIfPresent(Double.self, forKey: .minWidth)
        maxWidth = try container.decodeIfPresent(Double.self, forKey: .maxWidth)
        maxHeight = try container.decodeIfPresent(Double.self, forKey: .maxHeight)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        family = try container.decodeIfPresent(String.self, forKey: .family)
        image = try container.decodeIfPresent(String.self, forKey: .image)
        imageWidth = try container.decodeIfPresent(Double.self, forKey: .imageWidth)
        imageHeight = try container.decodeIfPresent(Double.self, forKey: .imageHeight)
        construction = try container.decodeIfPresent(CoveringConstruction.self, forKey: .construction)
        suggested = try container.decodeIfPresent(Bool.self, forKey: .suggested)

        if container.contains(.color), !(try container.decodeNil(forKey: .color)) {
            if let hex = try? container.decode(String.self, forKey: .color) {
                guard let parsed = LabColor(srgbHex: hex) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .color, in: container, debugDescription: "'\(hex)' is not a #RRGGBB hex color")
                }
                color = parsed
            } else {
                let lab = try container.decode(LabColor.self, forKey: .color)
                guard (0...100).contains(lab.l), lab.a.isFinite, lab.b.isFinite else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .color, in: container,
                        debugDescription: "L*a*b* color (\(lab.l), \(lab.a), \(lab.b)) is out of range")
                }
                color = lab
            }
        } else {
            color = nil
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(type, forKey: .type)
        try container.encodeIfPresent(material, forKey: .material)
        try container.encodeIfPresent(opacity, forKey: .opacity)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(colorName, forKey: .colorName)
        try container.encodeIfPresent(mounts, forKey: .mounts)
        try container.encodeIfPresent(minWidth, forKey: .minWidth)
        try container.encodeIfPresent(maxWidth, forKey: .maxWidth)
        try container.encodeIfPresent(maxHeight, forKey: .maxHeight)
        try container.encodeIfPresent(notes, forKey: .notes)
        try container.encodeIfPresent(family, forKey: .family)
        try container.encodeIfPresent(image, forKey: .image)
        try container.encodeIfPresent(imageWidth, forKey: .imageWidth)
        try container.encodeIfPresent(imageHeight, forKey: .imageHeight)
        try container.encodeIfPresent(construction, forKey: .construction)
        try container.encodeIfPresent(suggested, forKey: .suggested)
    }
}

/// An owner-supplied catalog of window coverings, read from `ATELIER_DATA_DIR/coverings/<id>.json` (decision 886).
public struct CoveringCatalog: Sendable, Equatable, Identifiable {
    public var id: String
    public var maker: String
    public var title: String
    public var entries: [CoveringCatalogEntry]

    public init(id: String, maker: String, title: String, entries: [CoveringCatalogEntry]) {
        self.id = id
        self.maker = maker
        self.title = title
        self.entries = entries
    }
}

/// Why a covering catalog or folder could not be read.
public enum CoveringCatalogError: Error, Sendable, Equatable, CustomStringConvertible {
    case unreadable(file: String, reason: String)
    case newerVersion(file: String, version: Int)
    case malformedCatalog(file: String, reason: String)
    case malformedEntry(file: String, entry: String, reason: String)

    public var description: String {
        switch self {
        case .unreadable(let file, let reason):
            "\(file) could not be read: \(reason)"
        case .newerVersion(let file, let version):
            "\(file) holds version \(version), written by a newer Drawing Room; update this one to read it."
        case .malformedCatalog(let file, let reason):
            "\(file) is malformed: \(reason)"
        case .malformedEntry(let file, let entry, let reason):
            "\(file), \(entry): \(reason)"
        }
    }
}

/// The catalogs read by a scan together with any per-file problem descriptions.
public struct CoveringCatalogScan: Sendable, Equatable {
    public var catalogs: [CoveringCatalog]
    public var problems: [String]

    public init(catalogs: [CoveringCatalog], problems: [String]) {
        self.catalogs = catalogs
        self.problems = problems
    }
}

/// A source of covering catalogs, keeping file format details out of matching (decision 886).
public protocol CoveringCatalogSource: Sendable {
    /// Returns every catalog from this source, or throws if reading fails.
    func catalogs() throws -> [CoveringCatalog]
    /// Returns the catalogs that read cleanly alongside any per-file problems.
    func scan() -> CoveringCatalogScan
    /// The file of an entry's swatch, or `nil` when the source holds no such regular file.
    func imageURL(for path: String) -> URL?
}

extension CoveringCatalogSource {
    public func imageURL(for path: String) -> URL? { nil }

    public func scan() -> CoveringCatalogScan {
        do {
            return CoveringCatalogScan(catalogs: try catalogs(), problems: [])
        } catch {
            return CoveringCatalogScan(catalogs: [], problems: [String(describing: error)])
        }
    }
}

/// Reads a single `<catalog-id>.json` covering catalog file (decision 886).
public enum CoveringCatalogFile {
    /// Version 2 may hold the later types, which an older build does not know (decisions 2135 and 2138).
    public static let currentSchemaVersion = 2
    public static let maximumFileBytes: Int64 = 4 * 1024 * 1024

    /// Reads and validates a covering catalog at `url`, deriving `id` from the filename stem.
    public static func read(at url: URL) throws(CoveringCatalogError) -> CoveringCatalog {
        let fileName = url.lastPathComponent
        let id = url.deletingPathExtension().lastPathComponent
        guard FileKind.of(url) == .regular else {
            throw .unreadable(file: fileName, reason: "it is not a regular file")
        }
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64,
            size > maximumFileBytes
        {
            throw .unreadable(file: fileName, reason: "it is larger than \(maximumFileBytes / (1024 * 1024)) MiB")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .unreadable(file: fileName, reason: error.localizedDescription)
        }
        return try read(data, id: id, fileName: fileName)
    }

    /// Reads and validates a covering catalog from raw JSON `data`, naming `fileName` in errors.
    public static func read(_ data: Data, id: String, fileName: String)
        throws(CoveringCatalogError) -> CoveringCatalog
    {
        let catalogID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !catalogID.isEmpty else {
            throw .malformedCatalog(file: fileName, reason: "catalog ID is empty")
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw .malformedCatalog(file: fileName, reason: "invalid JSON: \(error.localizedDescription)")
        }
        guard let object = parsed as? [String: Any] else {
            throw .malformedCatalog(file: fileName, reason: "top-level value must be a JSON object")
        }

        if let rawVersion = object["schemaVersion"], !(rawVersion is NSNull) {
            guard let probe = try? JSONDecoder().decode(VersionProbe.self, from: data) else {
                throw .malformedCatalog(file: fileName, reason: "'schemaVersion' must be an integer")
            }
            if probe.schemaVersion < 1 {
                throw .malformedCatalog(file: fileName, reason: "'schemaVersion' must be at least 1")
            }
            if probe.schemaVersion > currentSchemaVersion {
                throw .newerVersion(file: fileName, version: probe.schemaVersion)
            }
        }

        guard let makerRaw = object["maker"] as? String else {
            throw .malformedCatalog(file: fileName, reason: "missing 'maker'")
        }
        let maker = makerRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !maker.isEmpty else {
            throw .malformedCatalog(file: fileName, reason: "'maker' is empty")
        }

        guard let titleRaw = object["title"] as? String else {
            throw .malformedCatalog(file: fileName, reason: "missing 'title'")
        }
        let title = titleRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw .malformedCatalog(file: fileName, reason: "'title' is empty")
        }

        guard let rawEntries = object["entries"] as? [Any] else {
            throw .malformedCatalog(file: fileName, reason: "missing 'entries' array")
        }

        var entries: [CoveringCatalogEntry] = []
        var seenIDs = Set<String>()
        for (index, rawEntry) in rawEntries.enumerated() {
            let entry = try decodeEntry(rawEntry, at: index, fileName: fileName, seenIDs: &seenIDs)
            entries.append(entry)
        }
        return CoveringCatalog(id: catalogID, maker: maker, title: title, entries: entries)
    }

    private static func decodeEntry(
        _ rawEntry: Any,
        at index: Int,
        fileName: String,
        seenIDs: inout Set<String>
    ) throws(CoveringCatalogError) -> CoveringCatalogEntry {
        let fallbackLabel = "entry #\(index + 1)"
        guard let dict = rawEntry as? [String: Any] else {
            throw .malformedEntry(file: fileName, entry: fallbackLabel, reason: "must be a JSON object")
        }
        guard let rawID = dict["id"] as? String else {
            throw .malformedEntry(file: fileName, entry: fallbackLabel, reason: "missing 'id'")
        }
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else {
            throw .malformedEntry(file: fileName, entry: fallbackLabel, reason: "'id' is empty")
        }
        let entryLabel = "entry '\(id)'"
        guard seenIDs.insert(id).inserted else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "duplicates entry ID '\(id)'")
        }

        guard let rawName = dict["name"] as? String else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "missing 'name'")
        }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "'name' is empty")
        }

        guard let rawType = dict["type"] as? String else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "missing 'type'")
        }
        guard let type = CoveringType(rawValue: rawType) else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "unknown type '\(rawType)'")
        }

        let opacity: CoveringOpacity?
        if let rawOpacity = dict["opacity"], !(rawOpacity is NSNull) {
            guard let text = rawOpacity as? String else {
                throw .malformedEntry(file: fileName, entry: entryLabel, reason: "'opacity' must be a string")
            }
            guard let parsed = CoveringOpacity(rawValue: text) else {
                throw .malformedEntry(file: fileName, entry: entryLabel, reason: "unknown opacity '\(text)'")
            }
            opacity = parsed
        } else {
            opacity = nil
        }

        let mounts: [CoveringMount]?
        if let rawMounts = dict["mounts"], !(rawMounts is NSNull) {
            guard let array = rawMounts as? [Any] else {
                throw .malformedEntry(file: fileName, entry: entryLabel, reason: "'mounts' must be an array")
            }
            var parsedMounts: [CoveringMount] = []
            for item in array {
                guard let text = item as? String else {
                    throw .malformedEntry(
                        file: fileName, entry: entryLabel, reason: "every mount in 'mounts' must be a string")
                }
                guard let mount = CoveringMount(rawValue: text) else {
                    throw .malformedEntry(file: fileName, entry: entryLabel, reason: "unknown mount '\(text)'")
                }
                parsedMounts.append(mount)
            }
            mounts = parsedMounts
        } else {
            mounts = nil
        }

        let entryData: Data
        do {
            entryData = try JSONSerialization.data(withJSONObject: dict)
        } catch {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: error.localizedDescription)
        }

        let decoded: CoveringCatalogEntry
        do {
            decoded = try JSONDecoder().decode(CoveringCatalogEntry.self, from: entryData)
        } catch {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: decodeReason(error))
        }

        try checkDimension(decoded.minWidth, field: "minWidth", fileName: fileName, entryLabel: entryLabel)
        try checkDimension(decoded.maxWidth, field: "maxWidth", fileName: fileName, entryLabel: entryLabel)
        try checkDimension(decoded.maxHeight, field: "maxHeight", fileName: fileName, entryLabel: entryLabel)
        if let minWidth = decoded.minWidth, let maxWidth = decoded.maxWidth, minWidth > maxWidth {
            throw .malformedEntry(
                file: fileName, entry: entryLabel, reason: "minWidth (\(minWidth)) exceeds maxWidth (\(maxWidth))")
        }

        try checkImage(decoded, fileName: fileName, entryLabel: entryLabel)
        try checkConstruction(decoded.construction, fileName: fileName, entryLabel: entryLabel)

        return CoveringCatalogEntry(
            id: id,
            name: name,
            type: type,
            material: trimmedNonEmpty(decoded.material),
            opacity: opacity,
            color: decoded.color,
            colorName: trimmedNonEmpty(decoded.colorName),
            mounts: mounts,
            minWidth: decoded.minWidth,
            maxWidth: decoded.maxWidth,
            maxHeight: decoded.maxHeight,
            notes: trimmedNonEmpty(decoded.notes),
            family: trimmedNonEmpty(decoded.family),
            image: decoded.image,
            imageWidth: decoded.imageWidth,
            imageHeight: decoded.imageHeight,
            construction: decoded.construction,
            suggested: decoded.suggested)
    }

    /// A swatch stays inside the catalog's folder and says how much cloth it shows.
    private static func checkImage(
        _ entry: CoveringCatalogEntry, fileName: String, entryLabel: String
    ) throws(CoveringCatalogError) {
        guard let image = entry.image else {
            guard entry.imageWidth == nil, entry.imageHeight == nil else {
                throw .malformedEntry(
                    file: fileName, entry: entryLabel, reason: "an image size is given without 'image'")
            }
            return
        }
        let parts = image.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }), !image.contains("\\"), !image.contains("\0"),
            ["png", "jpg", "jpeg"].contains((image as NSString).pathExtension.lowercased())
        else {
            throw .malformedEntry(
                file: fileName, entry: entryLabel,
                reason: "'image' must be a PNG's or JPEG's path inside the catalog's folder")
        }
        for (value, field) in [(entry.imageWidth, "imageWidth"), (entry.imageHeight, "imageHeight")] {
            guard let value, CoveringTexture.sizes.contains(value) else {
                throw .malformedEntry(
                    file: fileName, entry: entryLabel,
                    reason: "'\(field)' must be from \(CoveringTexture.sizes.lowerBound) to "
                        + "\(CoveringTexture.sizes.upperBound) meters")
            }
        }
    }

    private static func checkConstruction(
        _ construction: CoveringConstruction?, fileName: String, entryLabel: String
    ) throws(CoveringCatalogError) {
        guard let problem = construction?.problem else { return }
        throw .malformedEntry(file: fileName, entry: entryLabel, reason: "'construction\(problem)")
    }

    private static func checkDimension(
        _ value: Double?,
        field: String,
        fileName: String,
        entryLabel: String
    ) throws(CoveringCatalogError) {
        guard let value else { return }
        guard value.isFinite, value > 0 else {
            throw .malformedEntry(file: fileName, entry: entryLabel, reason: "'\(field)' must be greater than zero")
        }
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func decodeReason(_ error: any Error) -> String {
        switch error {
        case DecodingError.dataCorrupted(let context):
            context.debugDescription
        case DecodingError.typeMismatch(_, let context):
            context.codingPath.isEmpty
                ? context.debugDescription
                : "invalid value at '\(context.codingPath.map(\.stringValue).joined(separator: "."))'"
        case DecodingError.keyNotFound(let key, _):
            "missing '\(key.stringValue)'"
        case DecodingError.valueNotFound(_, let context):
            "missing value at '\(context.codingPath.map(\.stringValue).joined(separator: "."))'"
        default:
            error.localizedDescription
        }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

/// Reads every `.json` covering catalog under a folder (by default `ATELIER_DATA_DIR/coverings/`).
public struct CoveringCatalogFolder: CoveringCatalogSource {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// `coverings/` under the data directory (`DataDirectory`).
    public static func standardURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        DataDirectory.url(environment: environment).appending(path: "coverings", directoryHint: .isDirectory)
    }

    /// Reads every catalog in the folder, throwing on the first unreadable or malformed file.
    public func catalogs() throws(CoveringCatalogError) -> [CoveringCatalog] {
        let files = try catalogFiles()
        return try files.map { file throws(CoveringCatalogError) in
            try CoveringCatalogFile.read(at: file)
        }
    }

    /// Reads every valid catalog in the folder and collects any per-file errors as `problems`.
    public func scan() -> CoveringCatalogScan {
        let files: [URL]
        do {
            files = try catalogFiles()
        } catch {
            return CoveringCatalogScan(catalogs: [], problems: [error.description])
        }
        var catalogs: [CoveringCatalog] = []
        var problems: [String] = []
        for file in files {
            do {
                catalogs.append(try CoveringCatalogFile.read(at: file))
            } catch {
                problems.append(error.description)
            }
        }
        return CoveringCatalogScan(catalogs: catalogs, problems: problems)
    }

    /// Only a regular file reached through real folders inside this one, never through a link.
    public func imageURL(for path: String) -> URL? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return nil }
        var file = url
        for (index, part) in parts.enumerated() {
            guard FileKind.of(file) == .directory else { return nil }
            file = file.appending(path: String(part))
            if index == parts.count - 1 { return FileKind.of(file) == .regular ? file : nil }
        }
        return nil
    }

    private func catalogFiles() throws(CoveringCatalogError) -> [URL] {
        switch FileKind.of(url) {
        case .missing: return []
        case .directory: break
        case .regular, .other:
            throw .unreadable(file: url.lastPathComponent, reason: "coverings folder is not a real folder")
        }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: url.path)
        } catch {
            throw .unreadable(file: url.lastPathComponent, reason: error.localizedDescription)
        }
        return names.sorted()
            .filter { !$0.hasPrefix(".") && $0.lowercased().hasSuffix(".json") }
            .map { url.appending(path: $0) }
    }
}

private enum FileKind: Equatable {
    case missing
    case regular
    case directory
    case other

    static func of(_ url: URL) -> FileKind {
        var status = stat()
        guard lstat(url.path, &status) == 0 else { return .missing }
        switch status.st_mode & S_IFMT {
        case S_IFREG: return .regular
        case S_IFDIR: return .directory
        default: return .other
        }
    }
}
