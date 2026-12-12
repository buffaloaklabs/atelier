import AtelierCore
import Foundation
import Synchronization

/// Makes sure every file under a folder is on this Mac before it is read (decision 753). With iCloud Drive's "Optimize
/// Mac Storage", a file may be only a placeholder until it is downloaded; a house opened then would read as missing
/// rooms or no house at all. The studio sets `SystemCloudFiles`; tests use `StandInCloudFiles`, so no test reaches
/// iCloud (`noTestNamesALiveCloudOrCoordinator`).
public protocol CloudFiles: Sendable {
    /// Returns once every file under `folder` is downloaded; at once for a folder that is not in iCloud.
    func download(_ folder: URL) async throws(CloudFilesError)
}

public enum CloudFilesError: Error, Sendable, Equatable, CustomStringConvertible {
    /// `remaining` files were still not downloaded when the wait ran out.
    case timedOut(remaining: Int)
    /// iCloud refused to download the file at `path`.
    case failed(path: String, reason: String)

    public var description: String {
        switch self {
        case .timedOut(let remaining):
            "The house is still downloading from iCloud (\(remaining) \(remaining == 1 ? "file" : "files") to go). "
                + "Check the connection, then open it again."
        case .failed(let path, let reason):
            "iCloud couldn't download \(path): \(reason)"
        }
    }
}

/// iCloud Drive: asks for every JSON and JSONL file under the folder that is not on this Mac to be downloaded
/// (`FileManager.startDownloadingUbiquitousItem`), then waits until each is, checking every `pollInterval`, for at
/// most `timeout`. Those are what opening a house reads; models and photos are fetched when first read, so a large
/// catalog does not hold the window. A file with a local copy (`downloaded`, a newer one possibly in the cloud) counts as
/// on this Mac, so an offline Mac still opens what it has. Hidden files are passed over: none is part of a house's
/// contents. Asked for a house's `images/` alone, as a send is before it exports (decision 825), it asks for the PNG and
/// JPEG files there instead.
public struct SystemCloudFiles: CloudFiles {
    public var pollInterval: Duration
    public var timeout: Duration

    public init(pollInterval: Duration = .milliseconds(500), timeout: Duration = .seconds(120)) {
        self.pollInterval = pollInterval
        self.timeout = timeout
    }

    public func download(_ folder: URL) async throws(CloudFilesError) {
        guard (try? folder.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true else { return }
        // The folder is walked once; after that only the files still missing are checked (decision 757).
        try await SystemCloudFiles.waitUntilDownloaded(
            SystemCloudFiles.notDownloaded(
                under: folder, extensions: SystemCloudFiles.requestedExtensions(under: folder)),
            pollInterval: pollInterval, timeout: timeout,
            isPending: { url in
                var fresh = url
                fresh.removeAllCachedResourceValues()
                let status = try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
                return status?.ubiquitousItemDownloadingStatus == .notDownloaded
            },
            request: { try FileManager.default.startDownloadingUbiquitousItem(at: $0) })
    }

    /// Asks for each of `files` to be downloaded, then checks only those still pending every `pollInterval` until
    /// none is, for at most `timeout`.
    static func waitUntilDownloaded(
        _ files: [URL], pollInterval: Duration, timeout: Duration, isPending: (URL) -> Bool,
        request: (URL) throws -> Void
    ) async throws(CloudFilesError) {
        var pending = files
        for url in pending {
            do {
                try request(url)
            } catch {
                throw .failed(path: url.path, reason: error.localizedDescription)
            }
        }
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            pending = pending.filter(isPending)
            if pending.isEmpty { return }
            guard clock.now < deadline, !Task.isCancelled else { throw .timedOut(remaining: pending.count) }
            try? await Task.sleep(for: pollInterval)
        }
    }

    /// The files `download` asks for under `folder`, by extension: a house's JSON and JSONL, or in the house's
    /// `images/` its images.
    static func requestedExtensions(under folder: URL) -> Set<String> {
        folder.lastPathComponent == SurfaceImageLibrary.folderName
            ? Set(SurfaceImage.FileExtension.allCases.map(\.rawValue)) : ["json", "jsonl"]
    }

    /// Every file under `folder` with one of `extensions` that iCloud holds and this Mac has no copy of.
    static func notDownloaded(under folder: URL, extensions: Set<String> = ["json", "jsonl"]) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard
            let enumerator = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
        else { return [] }
        var pending: [URL] = []
        while let url = enumerator.nextObject() as? URL {
            guard extensions.contains(url.pathExtension),
                let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                values.isUbiquitousItem == true, values.ubiquitousItemDownloadingStatus == .notDownloaded
            else { continue }
            pending.append(url)
        }
        return pending
    }
}

/// A stand-in for tests: records each folder asked for, waits `delay`, then runs `materializing` (which may put
/// files in place, as a download would) and throws `failure` when one is given.
public final class StandInCloudFiles: CloudFiles {
    private let delay: Duration
    private let failure: CloudFilesError?
    private let materializing: (@Sendable (URL) -> Void)?
    private let asked = Mutex<[URL]>([])

    public init(
        delay: Duration = .zero, failure: CloudFilesError? = nil, materializing: (@Sendable (URL) -> Void)? = nil
    ) {
        self.delay = delay
        self.failure = failure
        self.materializing = materializing
    }

    /// The folders asked for, in order.
    public var downloaded: [URL] { asked.withLock { $0 } }

    public func download(_ folder: URL) async throws(CloudFilesError) {
        asked.withLock { $0.append(folder) }
        if delay > .zero { try? await Task.sleep(for: delay) }
        if let failure { throw failure }
        materializing?(folder)
    }
}

/// `NSFileCoordinator`: each write of a house file is a coordinated replacing write, so iCloud Drive never uploads a
/// half-written file and a reader coordinating with it never reads one (decision 753). Only the app sets it; tests
/// use `UncoordinatedFiles` or a coordinator of their own.
public struct SystemFileCoordinator: FileCoordinating {
    public init() {}

    public func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var bodyError: (any Error)?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { coordinated in
            do {
                try body(coordinated)
            } catch {
                bodyError = error
            }
        }
        if let bodyError { throw bodyError }
        if let coordinationError { throw coordinationError }
    }
}
