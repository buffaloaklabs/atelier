import Foundation

/// Where the phone finds houses and their files (decision 1468). The app sets `CloudHouseSource`; tests and the
/// simulator's screenshots use `FolderHouseSource`, so no test reaches iCloud.
@MainActor
public protocol HouseSource: AnyObject {
    /// Called whenever a file's content changed, files came or went, or a file a fetch gave up on arrived after all.
    var onChange: (@MainActor () -> Void)? { get set }
    /// The houses there are, by path; `nil` when iCloud Drive cannot be used.
    func houses() async -> [URL]?
    /// Every file under `folder`, on this device or not.
    func files(in folder: URL) -> [URL]
    /// Whether some version of `file` is on this device, so that reading it does not wait for iCloud.
    func isHere(_ file: URL) -> Bool
    /// Whether the newest version of `file` is on this device.
    func isCurrent(_ file: URL) -> Bool
    /// When `file` last changed, which tells a replaced file from the one before; `nil` for a file not listed.
    func version(of file: URL) -> Date?
    /// Brings the newest version of each of `files` to this device, telling `progress` how many are here. It gives up
    /// on a file that is unknown or failed, and on all of them when nothing arrives for a while.
    func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> Fetched
}

/// What a fetch came to.
public struct Fetched: Sendable, Equatable {
    /// The files with no copy on this device. Reading one would wait for iCloud.
    public var absent: [URL] = []
    /// The files of which only an older version is here.
    public var outdated: [URL] = []
    /// How many files this fetch brought.
    public var brought = 0
}

/// A file's path as the phone compares it. The system spells a file on the device both `/private/var/…` and `/var/…`,
/// and `standardizedFileURL` settles that only for a file that exists here, which one still in iCloud may not.
enum PathKey {
    static func of(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let short = path.hasPrefix("/private/var/") ? String(path.dropFirst("/private".count)) : path
        return short.count > 1 && short.hasSuffix("/") ? String(short.dropLast()) : short
    }
}

/// The houses in a plain folder.
public final class FolderHouseSource: HouseSource {
    public var onChange: (@MainActor () -> Void)?
    private let root: URL?
    /// Files that stand for ones not on this device, by name.
    public var unreachable: Set<String> = []
    /// Files that stand for ones whose newest version does not come, by name.
    public var stale: Set<String> = []
    /// Every file asked for, in order.
    public private(set) var fetched: [URL] = []

    /// `root` is a house or holds houses; `nil` stands for iCloud Drive being off.
    public init(root: URL?) {
        self.root = root
    }

    public func houses() async -> [URL]? {
        root.map { HouseIndex.houses(among: files(in: $0)) }
    }

    public func files(in folder: URL) -> [URL] {
        let found = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        return (found?.allObjects as? [URL] ?? []).filter {
            (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        }
    }

    public func isHere(_ file: URL) -> Bool {
        !unreachable.contains(file.lastPathComponent) && FileManager.default.fileExists(atPath: file.path)
    }

    public func isCurrent(_ file: URL) -> Bool { isHere(file) && !stale.contains(file.lastPathComponent) }

    public func version(of file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    public func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> Fetched {
        fetched += files
        let absent = files.filter { !isHere($0) }
        progress(files.count - absent.count)
        return Fetched(
            absent: absent, outdated: files.filter { isHere($0) && !isCurrent($0) })
    }
}
