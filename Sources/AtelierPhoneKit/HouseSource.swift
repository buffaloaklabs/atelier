import Foundation

/// Where the phone finds houses and their files (decision 1468). The app sets `CloudHouseSource`; tests and the
/// simulator's screenshots use `FolderHouseSource`, so no test reaches iCloud.
@MainActor
public protocol HouseSource: AnyObject {
    /// Called whenever a file's content changed, or files came or went. A download alone is not a change.
    var onChange: (@MainActor () -> Void)? { get set }
    /// The houses there are, by path; `nil` when iCloud Drive cannot be used.
    func houses() async -> [URL]?
    /// Every file under `folder`, on this device or not.
    func files(in folder: URL) -> [URL]
    /// Brings the newest version of each of `files` to this device, telling `progress` how many are here, and returns
    /// those that could not be brought: unknown, failed, or with nothing arriving for a while.
    func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> [URL]
}

/// The houses in a plain folder.
public final class FolderHouseSource: HouseSource {
    public var onChange: (@MainActor () -> Void)?
    private let root: URL?
    /// Files that `fetch` answers as not here, by name.
    public var unreachable: Set<String> = []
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

    public func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> [URL] {
        fetched += files
        let missing = files.filter {
            unreachable.contains($0.lastPathComponent) || !FileManager.default.fileExists(atPath: $0.path)
        }
        progress(files.count - missing.count)
        return missing
    }
}
