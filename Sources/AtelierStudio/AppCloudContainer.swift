import Foundation

/// Drawing Room's own iCloud Drive folder (decision 810): the `Documents` folder of the app's ubiquity container,
/// `iCloud.com.buffaloak.Atelier.Studio`, which iCloud Drive shows as "Drawing Room" with the app's icon. Move House to
/// Folder… opens there when it is available. The studio sets `SystemAppCloudContainer`; tests use
/// `StandInAppCloudContainer`, so no test reaches iCloud (`noTestNamesALiveCloudOrCoordinator`).
public protocol AppCloudContainer: Sendable {
    /// The container's `Documents` folder, made when missing; `nil` when iCloud Drive is off, no one is signed in, or
    /// the process is not entitled to the container, as under `swift test`.
    func documentsFolder() async -> URL?
}

/// The live container, found with `FileManager.url(forUbiquityContainerIdentifier:)` off the main actor, as Apple asks,
/// since the first call may set the container up and take a while.
public struct SystemAppCloudContainer: AppCloudContainer {
    /// The container the app's entitlements name.
    public static let identifier = "iCloud.com.buffaloak.Atelier.Studio"

    public init() {}

    public func documentsFolder() async -> URL? {
        await Task.detached(priority: .userInitiated) { () -> URL? in
            let manager = FileManager.default
            guard let container = manager.url(forUbiquityContainerIdentifier: SystemAppCloudContainer.identifier)
            else { return nil }
            let documents = container.appending(path: "Documents", directoryHint: .isDirectory)
            do {
                try manager.createDirectory(at: documents, withIntermediateDirectories: true)
            } catch {
                return nil
            }
            return documents
        }.value
    }
}

/// A container for tests and launches without iCloud: `documents`, or none.
public struct StandInAppCloudContainer: AppCloudContainer {
    public var documents: URL?

    public init(documents: URL? = nil) {
        self.documents = documents
    }

    public func documentsFolder() async -> URL? { documents }
}

/// Where Move House to Folder…'s panel starts (decision 810). With the app's iCloud Drive folder available, the panel
/// opens inside a new, empty folder there, `House` (or `House 2`, … when that name holds something), so Move House
/// picks it as it stands, and the person can still go anywhere else. Without it the panel starts where it always did.
/// Nothing is moved until the person chooses.
public struct HouseFolderPanelStart: Sendable, Equatable {
    /// The folder the panel opens in; `nil` leaves the panel's own default.
    public var directory: URL?
    /// The suggested folder this start made, removed by `finish(chosen:)` unless chosen; `nil` when none was made.
    public var madeFolder: URL?

    public init(directory: URL?, madeFolder: URL?) {
        self.directory = directory
        self.madeFolder = madeFolder
    }

    /// The name the suggested folder takes.
    public static let suggestedName = "House"

    /// The panel's start over `container`: inside a suggested empty folder in its `Documents`, made here when missing,
    /// or the panel's default when the container is unavailable or the folder cannot be made.
    public static func resolve(_ container: any AppCloudContainer) async -> HouseFolderPanelStart {
        guard let documents = await container.documentsFolder() else {
            return HouseFolderPanelStart(directory: nil, madeFolder: nil)
        }
        let manager = FileManager.default
        for number in 1...99 {
            let name = number == 1 ? suggestedName : "\(suggestedName) \(number)"
            let folder = documents.appending(path: name, directoryHint: .isDirectory)
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
                // An empty folder of that name, perhaps left by an earlier panel, is offered as it is.
                if isDirectory.boolValue, isEmpty(folder) {
                    return HouseFolderPanelStart(directory: folder, madeFolder: nil)
                }
                continue
            }
            do {
                try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            } catch {
                return HouseFolderPanelStart(directory: documents, madeFolder: nil)
            }
            return HouseFolderPanelStart(directory: folder, madeFolder: folder)
        }
        return HouseFolderPanelStart(directory: documents, madeFolder: nil)
    }

    /// After the panel: removes the folder this start made when the person chose another folder or none, and it is
    /// still empty, so a canceled panel leaves nothing behind in iCloud Drive.
    public func finish(chosen: URL?) {
        guard let madeFolder else { return }
        if let chosen, Self.same(chosen, madeFolder) { return }
        guard Self.isEmpty(madeFolder) else { return }
        try? FileManager.default.removeItem(at: madeFolder)
    }

    /// Empty but for the `.DS_Store` Finder leaves, as `HouseMove` reads an empty folder.
    static func isEmpty(_ folder: URL) -> Bool {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return false }
        return entries.allSatisfy { $0 == ".DS_Store" }
    }

    private static func same(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
