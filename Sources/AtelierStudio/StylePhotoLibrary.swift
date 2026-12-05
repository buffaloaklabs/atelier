import AtelierCore
import Foundation

/// The owner's photos of each design style in each kind of room, which the style gallery shows (decision 288): the
/// folder `ATELIER_DATA_DIR/style-photos/`, holding `index.json` and the image files it lists. Nothing here reads an
/// image; the studio's views load them.
///
/// - `index.json` is `{"schemaVersion": 1, "photos": [{"profileID", "roomType", "file", "photographer",
///   "sourcePage", "license", "fetched"}]}`; `photographer`, `sourcePage` and `fetched` may be absent.
/// - A missing folder or index is no error: the library is empty, and the studio shows placeholders. An index that is
///   not a regular file (a symbolic link, a directory, a pipe) is refused as unreadable.
/// - An index with a newer `schemaVersion` than this build reads is refused, as `ProjectStore` refuses a newer file,
///   and one below 1 as unreadable.
/// - An entry whose file is missing, whose file resolves outside the folder (through `..`, an absolute path or a
///   symbolic link), whose file is not a regular file, or whose room type this build does not know is skipped and
///   listed in `problems`. A photo's `url` is its file with every symbolic link resolved.
/// - A `sourcePage` that is not an `http` or `https` URL is dropped, so the gallery opens only web pages.
public struct StylePhotoLibrary: Sendable, Equatable {
    public static let folderName = "style-photos"
    public static let indexFile = "index.json"
    public static let currentSchemaVersion = 1
    /// The most photos a style shows for a room type.
    public static let photosPerStyle = 3

    /// The library's folder.
    public let url: URL
    /// The usable photos, in the index's order.
    public let photos: [StylePhoto]
    /// The entries skipped, in the index's order.
    public let problems: [StylePhotoProblem]

    public init(url: URL, photos: [StylePhoto], problems: [StylePhotoProblem] = []) {
        self.url = url
        self.photos = photos
        self.problems = problems
    }

    /// `DataDirectory.url(environment:)/style-photos`.
    public static func standardURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        DataDirectory.url(environment: environment).appending(path: folderName)
    }

    /// Whether the library holds no usable photo.
    public var isEmpty: Bool { photos.isEmpty }

    /// Reads the library in `url`; an empty library when the folder or its index is missing.
    public static func load(at url: URL) throws(StylePhotoLibraryError) -> StylePhotoLibrary {
        let index = url.appending(path: indexFile)
        guard (try? FileManager.default.attributesOfItem(atPath: index.path)) != nil else {
            return StylePhotoLibrary(url: url, photos: [])
        }
        // Only a regular file: reading a pipe would never end, and a symbolic link could lead anywhere.
        guard isRegularFile(index) else { throw .unreadable(reason: "\(indexFile) is not a regular file") }
        let data: Data
        do {
            data = try Data(contentsOf: index)
        } catch {
            throw .unreadable(reason: error.localizedDescription)
        }
        // Check the version before decoding the rest: a newer index may not decode at all.
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion,
            version > currentSchemaVersion
        {
            throw .newerSchemaVersion(found: version, supported: currentSchemaVersion)
        }
        let decoded: Index
        do {
            decoded = try JSONDecoder().decode(Index.self, from: data)
        } catch {
            throw .unreadable(reason: String(describing: error))
        }
        guard decoded.schemaVersion >= 1 else {
            throw .unreadable(reason: "schemaVersion is \(decoded.schemaVersion); it must be at least 1")
        }
        var photos: [StylePhoto] = []
        var problems: [StylePhotoProblem] = []
        for entry in decoded.photos {
            guard let roomType = RoomType(rawValue: entry.roomType) else {
                problems.append(StylePhotoProblem(file: entry.file, reason: .unknownRoomType(entry.roomType)))
                continue
            }
            let file: URL
            switch resolve(entry.file, in: url) {
            case .success(let resolved): file = resolved
            case .failure(let reason):
                problems.append(StylePhotoProblem(file: entry.file, reason: reason))
                continue
            }
            photos.append(
                StylePhoto(
                    profileID: entry.profileID, roomType: roomType, file: entry.file, url: file,
                    photographer: entry.photographer, sourcePage: webPage(entry.sourcePage), license: entry.license,
                    fetched: entry.fetched))
        }
        return StylePhotoLibrary(url: url, photos: photos, problems: problems)
    }

    /// The photos of the profile `profileID` for a room of type `roomType`, at most `limit`, in the index's order.
    /// For `other` and `unspecified`, which have no photos of their own, the living room's, and the selection says
    /// so.
    public func photos(
        profileID: String, roomType: RoomType, limit: Int = StylePhotoLibrary.photosPerStyle
    ) -> StylePhotoSelection {
        let shown = StylePhotoSelection.photoRoomType(for: roomType)
        let matching = photos.filter { $0.profileID == profileID && $0.roomType == shown }
        return StylePhotoSelection(
            photos: Array(matching.prefix(max(limit, 0))), roomType: shown, isFallback: shown != roomType)
    }

    // MARK: Files

    /// The file `name` names inside `folder`, with every symbolic link resolved, once it is known to stay inside it and
    /// to be a regular file.
    static func resolve(_ name: String, in folder: URL) -> Result<URL, StylePhotoProblem.Reason> {
        let base = folder.standardizedFileURL
        guard !name.isEmpty, !name.hasPrefix("/"), !name.hasPrefix("~") else { return .failure(.outsideLibrary) }
        let candidate = base.appending(path: name).standardizedFileURL
        guard isInside(candidate.path, base.path) else { return .failure(.outsideLibrary) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) else {
            // A symbolic link to nowhere is missing too, wherever it pointed.
            return .failure(.missing)
        }
        guard !isDirectory.boolValue else { return .failure(.missing) }
        // Through every symbolic link, on both sides, so a link that leaves the folder is caught. A hard link to a file
        // elsewhere cannot be told from the file itself, so it is read (decision 288).
        let resolved = candidate.resolvingSymlinksInPath()
        guard isInside(resolved.path, base.resolvingSymlinksInPath().path) else { return .failure(.outsideLibrary) }
        // A pipe or a device would hold an image decoder forever.
        guard isRegularFile(resolved) else { return .failure(.notARegularFile) }
        return .success(resolved)
    }

    /// Whether `url` itself, not followed through a symbolic link, is a regular file.
    static func isRegularFile(_ url: URL) -> Bool {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.type] as? FileAttributeType == .typeRegular
    }

    private static func isInside(_ path: String, _ folder: String) -> Bool {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) && path.count > prefix.count
    }

    private static func webPage(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http", url.host() != nil
        else { return nil }
        return url
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }

    private struct Index: Decodable {
        var schemaVersion: Int
        var photos: [Entry]
    }

    private struct Entry: Decodable {
        var profileID: String
        var roomType: String
        var file: String
        var photographer: String?
        var sourcePage: String?
        var license: String
        var fetched: String?
    }
}

/// One photo of a style in a kind of room.
public struct StylePhoto: Sendable, Equatable, Identifiable {
    public var profileID: String
    public var roomType: RoomType
    /// The file's name as the index gives it, relative to the library's folder.
    public var file: String
    /// The file inside the library's folder, with every symbolic link resolved.
    public var url: URL
    public var photographer: String?
    /// The page the photo came from; only an `http` or `https` URL is kept.
    public var sourcePage: URL?
    /// The license's name, such as "Unsplash License".
    public var license: String
    /// When it was fetched, as the index gives it.
    public var fetched: String?

    public var id: String { file }

    public init(
        profileID: String, roomType: RoomType, file: String, url: URL, photographer: String? = nil,
        sourcePage: URL? = nil, license: String, fetched: String? = nil
    ) {
        self.profileID = profileID
        self.roomType = roomType
        self.file = file
        self.url = url
        self.photographer = photographer
        self.sourcePage = sourcePage
        self.license = license
        self.fetched = fetched
    }

    /// "Photo by Ana Ruiz, Unsplash License", or "Unsplash License" with no photographer.
    public var credit: String {
        guard let photographer, !photographer.isEmpty else { return license }
        return "Photo by \(photographer), \(license)"
    }
}

/// The photos of one style for one room, and which room type they show.
public struct StylePhotoSelection: Sendable, Equatable {
    public var photos: [StylePhoto]
    /// The room type the photos show: the room's own, or `livingRoom` for `other` and `unspecified`.
    public var roomType: RoomType
    /// Whether `roomType` stands in for the room's own type.
    public var isFallback: Bool

    public init(photos: [StylePhoto], roomType: RoomType, isFallback: Bool) {
        self.photos = photos
        self.roomType = roomType
        self.isFallback = isFallback
    }

    /// "Living room photos" when the photos stand in for the room's own type; `nil` otherwise.
    public var fallbackLabel: String? {
        isFallback ? "\(RoomTypeText.name(roomType)) photos" : nil
    }

    /// The room type whose photos a room of `roomType` shows: its own, or `livingRoom` for `other` and
    /// `unspecified`, which have none.
    public static func photoRoomType(for roomType: RoomType) -> RoomType {
        switch roomType {
        case .other, .unspecified: .livingRoom
        default: roomType
        }
    }
}

/// An index entry the library skipped, and why.
public struct StylePhotoProblem: Sendable, Equatable, CustomStringConvertible {
    public enum Reason: Error, Sendable, Equatable {
        /// The listed file is not in the folder.
        case missing
        /// The listed file resolves outside the folder.
        case outsideLibrary
        /// The listed file is a pipe, a device or another file that is not a regular one.
        case notARegularFile
        /// The entry's room type is none this build knows.
        case unknownRoomType(String)
    }

    public var file: String
    public var reason: Reason

    public init(file: String, reason: Reason) {
        self.file = file
        self.reason = reason
    }

    public var description: String {
        switch reason {
        case .missing: "\(file) is listed but missing."
        case .outsideLibrary: "\(file) is outside the photo folder, so it is not shown."
        case .notARegularFile: "\(file) is not a regular file, so it is not shown."
        case .unknownRoomType(let type): "\(file) is for the room type '\(type)', which this build does not know."
        }
    }
}

public enum StylePhotoLibraryError: Error, Sendable, Equatable, CustomStringConvertible {
    case newerSchemaVersion(found: Int, supported: Int)
    case unreadable(reason: String)

    public var description: String {
        switch self {
        case .newerSchemaVersion(let found, let supported):
            let refusal = ProjectStoreError.newerSchemaVersion(
                file: StylePhotoLibrary.indexFile, found: found, supported: supported)
            return refusal.description
        case .unreadable(let reason):
            return "\(StylePhotoLibrary.indexFile) of the style photos could not be read: \(reason)"
        }
    }
}
