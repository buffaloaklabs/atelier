import Foundation

/// What the owner chose or dropped to make a piece's model from (decision 427): a Reality Composer object capture
/// (`.objcap`), a plain folder of photos (from a phone without LiDAR), or a ready model (`.usdz`, a retailer's).
public enum PieceCapture: Sendable, Equatable {
    /// A Reality Composer object capture package: its `images/` folder, and the phone's own reduced-detail model in
    /// `models/`, when there is one, which is the fallback when processing fails.
    case objectCapture(package: URL, images: URL, photoCount: Int, phoneModel: URL?)
    /// A folder whose own files hold at least `minimumPhotos` photos.
    case photos(folder: URL, photoCount: Int)
    /// A model used as it is.
    case model(URL)

    /// The fewest photos a folder may hold: 10. Apple asks for 20 to 200; fewer than 10 is too few to try.
    public static let minimumPhotos = 10
    /// The most entries of a folder looked at: 5,000, past Object Capture's own limit.
    public static let maximumEntries = 5_000
    /// The extensions read as photos, in any case.
    public static let photoExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "tif", "tiff"]

    #if os(macOS)
        /// Where Reality Composer saves object captures on this Mac: its folder in iCloud Drive.
        public static func realityComposerFolder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
            home.appending(
                path: "Library/Mobile Documents/com~apple~CloudDocs/Reality Composer", directoryHint: .isDirectory)
        }
    #endif

    /// The file or folder at `url`, links resolved, read as one of the three; refuses anything else with a sentence.
    public static func read(_ url: URL) throws(PieceCaptureError) -> PieceCapture {
        let resolved = url.resolvingSymlinksInPath()
        let name = url.lastPathComponent
        var status = stat()
        guard lstat(resolved.path, &status) == 0 else { throw .unreadable(name, String(cString: strerror(errno))) }
        switch status.st_mode & S_IFMT {
        case S_IFREG:
            guard resolved.pathExtension.lowercased() == "usdz" else { throw .notACapture(name) }
            do {
                try PieceCatalog.checkModelSource(resolved)
            } catch {
                throw .unreadable(name, error.description)
            }
            return .model(resolved)
        case S_IFDIR:
            let images = resolved.appending(path: "images", directoryHint: .isDirectory)
            if resolved.pathExtension.lowercased() == "objcap" || isFolder(images) {
                guard isFolder(images) else { throw .noImages(name) }
                let count = photoCount(in: images)
                guard count >= minimumPhotos else { throw .tooFewPhotos(name, count) }
                return .objectCapture(
                    package: resolved, images: images, photoCount: count, phoneModel: phoneModel(in: resolved))
            }
            let count = photoCount(in: resolved)
            guard count > 0 else { throw .notACapture(name) }
            guard count >= minimumPhotos else { throw .tooFewPhotos(name, count) }
            return .photos(folder: resolved, photoCount: count)
        default:
            throw .notACapture(name)
        }
    }

    /// The folder of photos to process; `nil` for a model.
    public var images: URL? {
        switch self {
        case .objectCapture(_, let images, _, _): images
        case .photos(let folder, _): folder
        case .model: nil
        }
    }

    /// The phone's own model in an object capture; `nil` otherwise.
    public var phoneModel: URL? {
        if case .objectCapture(_, _, _, let model) = self { return model }
        return nil
    }

    public var photoCount: Int {
        switch self {
        case .objectCapture(_, _, let count, _), .photos(_, let count): count
        case .model: 0
        }
    }

    /// The name the owner chose for the file or folder, without its extension.
    public var displayName: String {
        switch self {
        case .objectCapture(let url, _, _, _), .photos(let url, _), .model(let url):
            url.deletingPathExtension().lastPathComponent
        }
    }

    // MARK: Reading folders

    private static func isFolder(_ url: URL) -> Bool {
        var status = stat()
        return lstat(url.path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFDIR
    }

    /// The regular files directly in `folder` whose extension is a photo's, looking at no more than `maximumEntries`.
    static func photoCount(in folder: URL) -> Int {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).prefix(maximumEntries)
        return names.filter { name in
            guard photoExtensions.contains((name as NSString).pathExtension.lowercased()), !name.hasPrefix(".") else {
                return false
            }
            var status = stat()
            return lstat(folder.appending(path: name).path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFREG
        }.count
    }

    /// The first `.usdz` in the package's `models/` folder, by name, that the catalog would take.
    static func phoneModel(in package: URL) -> URL? {
        let models = package.appending(path: "models", directoryHint: .isDirectory)
        guard isFolder(models) else { return nil }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: models.path)) ?? []).prefix(maximumEntries)
        for name in names.sorted() where name.lowercased().hasSuffix(".usdz") && !name.hasPrefix(".") {
            let url = models.appending(path: name)
            var status = stat()
            guard lstat(url.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else { continue }
            if (try? PieceCatalog.checkModelSource(url)) != nil { return url }
        }
        return nil
    }
}

/// Why a chosen file or folder cannot be imported.
public enum PieceCaptureError: Error, Sendable, Equatable, CustomStringConvertible {
    case notACapture(String)
    case noImages(String)
    case tooFewPhotos(String, Int)
    case unreadable(String, String)

    public var description: String {
        switch self {
        case .notACapture(let name):
            "\(name) is not an object capture, a folder of photos or a .usdz model."
                + (PieceCapture.photoExtensions.contains((name as NSString).pathExtension.lowercased())
                    ? " To make a model from one photo, choose Add from Product Page… and add the photo there with "
                        + "Your Photo…." : "")
        case .noImages(let name):
            "\(name) has no images folder, so there is nothing to build a model from."
        case .tooFewPhotos(let name, let count):
            "\(name) holds \(count) photo\(count == 1 ? "" : "s"); a model needs at least "
                + "\(PieceCapture.minimumPhotos), and 20 to 200 work best."
        case .unreadable(let name, let reason):
            "\(name) could not be read: \(reason)"
        }
    }
}
