import AtelierCore
import Foundation

/// A file chosen for import, read safely (decision 366): a symbolic link is resolved and the real file read; anything
/// but a regular file (a FIFO, a device, a folder) is refused before it is opened, so a read never blocks; and a file
/// over `maximumBytes` is refused before it is read.
enum SourceFile {
    /// 32 MiB: a MagicPlan `plan.xml` is under 1 MB and a Vision Pro capture file a few MB.
    static let maximumBytes = 32 * 1024 * 1024

    /// The real file `url` names, resolved through any symbolic links, and its bytes.
    static func read(_ url: URL) throws(SourceFileError) -> (url: URL, data: Data) {
        let resolved = url.resolvingSymlinksInPath()
        switch PieceCatalog.FileKind.of(resolved) {
        case .missing: throw .missing(url.lastPathComponent)
        case .regular: break
        case .directory: throw .notAFile(url.lastPathComponent, "a folder")
        case .other: throw .notAFile(url.lastPathComponent, "not a regular file")
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: resolved.path)[.size] as? Int) ?? 0
        guard size <= maximumBytes else { throw .tooLarge(url.lastPathComponent, bytes: size) }
        guard let handle = FileHandle(forReadingAtPath: resolved.path) else {
            throw .unreadable(url.lastPathComponent)
        }
        defer { try? handle.close() }
        // Read one byte past the cap, so a file that grew after the size was taken is still refused.
        let data = (try? handle.read(upToCount: maximumBytes + 1)) ?? Data()
        guard data.count <= maximumBytes else { throw .tooLarge(url.lastPathComponent, bytes: data.count) }
        return (resolved, data)
    }

    /// Whether `url`, resolved, is a real folder.
    static func isFolder(_ url: URL) -> Bool {
        PieceCatalog.FileKind.of(url.resolvingSymlinksInPath()) == .directory
    }
}

enum SourceFileError: Error, Sendable, Equatable, CustomStringConvertible {
    case missing(String)
    case notAFile(String, String)
    case tooLarge(String, bytes: Int)
    case unreadable(String)

    var description: String {
        switch self {
        case .missing(let name): "\(name) does not exist."
        case .notAFile(let name, let what): "\(name) is \(what), not a file to import."
        case .tooLarge(let name, let bytes):
            "\(name) is \(bytes / (1024 * 1024)) MB, more than the \(SourceFile.maximumBytes / (1024 * 1024)) MB an "
                + "import reads."
        case .unreadable(let name): "\(name) could not be read."
        }
    }
}
