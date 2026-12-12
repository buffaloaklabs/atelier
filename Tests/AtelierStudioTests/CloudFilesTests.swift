import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Opening a house waits for iCloud to download it, through a stand-in that never reaches iCloud (decision 753).
final class CloudFilesTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Takes `house.json` away, as a file still in the cloud reads, and returns a closure that puts it back.
    private func takeManifestAway() throws -> @Sendable (URL) -> Void {
        let manifest = house.url.appending(path: "house.json")
        let aside = directory.appending(path: "house.json")
        try FileManager.default.moveItem(at: manifest, to: aside)
        return { _ in try? FileManager.default.moveItem(at: aside, to: manifest) }
    }

    /// Leaves an empty `house.json` in place, as a file iCloud has listed but not downloaded reads, and returns a
    /// closure that puts the real one back.
    private func leavePlaceholder() throws -> @Sendable (URL) -> Void {
        let manifest = house.url.appending(path: "house.json")
        let aside = directory.appending(path: "house.json")
        try FileManager.default.moveItem(at: manifest, to: aside)
        try Data().write(to: manifest)
        return { _ in
            try? FileManager.default.removeItem(at: manifest)
            try? FileManager.default.moveItem(at: aside, to: manifest)
        }
    }

    /// A folder without `house.json` is refused at once, before anything under it is downloaded (the review's I3).
    /// An export asks for its images by name (decision 825): only files iCloud holds and this Mac lacks; a file
    /// outside iCloud, or one this Mac does not know of yet, asks for nothing.
    @Test func onlyUndownloadedICloudFilesAreRequested() {
        let folder = URL(fileURLWithPath: "/made-up/house/images")
        let inCloud = folder.appending(path: "a.png")
        let here = folder.appending(path: "b.png")
        let local = folder.appending(path: "c.png")
        let requested = SystemCloudFiles.filesToRequest(
            [inCloud, here, local], isUbiquitous: { $0 != local }, isPending: { $0 == inCloud || $0 == local })
        #expect(requested == [inCloud])
        #expect(SystemCloudFiles.filesToRequest([], isUbiquitous: { _ in true }, isPending: { _ in true }).isEmpty)
    }

    @Test func openRefusesAFolderWithNoManifestBeforeDownloading() async throws {
        let folder = directory.appending(path: "Documents")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cloud = StandInCloudFiles()
        await #expect(throws: HouseError.notAHouse(path: folder.path)) {
            try await House.open(at: folder, cloud: cloud)
        }
        #expect(cloud.downloaded.isEmpty)
    }

    @Test func openWaitsForTheDownloadBeforeReading() async throws {
        let cloud = StandInCloudFiles(delay: .milliseconds(50), materializing: try leavePlaceholder())
        let opened = try await House.open(at: house.url, cloud: cloud)
        #expect(cloud.downloaded == [house.url])
        #expect(try opened.rooms().map(\.slug) == house.rooms().map(\.slug))
    }

    @Test func openReportsATimedOutDownloadNotAMissingHouse() async throws {
        let cloud = StandInCloudFiles(failure: .timedOut(remaining: 3), materializing: try leavePlaceholder())
        await #expect(throws: HouseError.notDownloaded(.timedOut(remaining: 3))) {
            try await House.open(at: self.house.url, cloud: cloud)
        }
        #expect(HouseError.notDownloaded(.timedOut(remaining: 3)).description.contains("iCloud"))
    }

    @Test func openOrCreateWaitsBeforeDecidingThereIsNoHouse() async throws {
        let name = try house.manifest().name
        let cloud = StandInCloudFiles(materializing: try takeManifestAway())
        let opened = try await House.openOrCreate(at: house.url, name: "Another Name", cloud: cloud)
        #expect(try opened.manifest().name == name)
    }

    @Test func storesShareTheHousesCoordinator() throws {
        let coordinated = try House.open(at: house.url, coordinator: StandInCoordinator())
        #expect(try coordinated.store(forRoom: "living-rect").coordinator is StandInCoordinator)
        #expect(try house.store(forRoom: "living-rect").coordinator is UncoordinatedFiles)
    }

    /// A coordinator that writes through, so a test can tell the house's stores carry it.
    struct StandInCoordinator: FileCoordinating {
        func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws { try body(url) }
    }

    /// The download's wait checks only the files it is still waiting for, never the whole folder again.
    @Test func theDownloadWaitChecksOnlyWhatIsStillPending() async throws {
        let a = URL(fileURLWithPath: "/made-up/a.json")
        let b = URL(fileURLWithPath: "/made-up/b.json")
        let checked = Mutex<[URL]>([])
        let remaining = Mutex([a: 2, b: 0])
        try await SystemCloudFiles.waitUntilDownloaded(
            [a, b], pollInterval: .milliseconds(1), timeout: .seconds(5),
            isPending: { url in
                checked.withLock { $0.append(url) }
                return remaining.withLock { counts in
                    let left = counts[url, default: 0]
                    counts[url] = max(0, left - 1)
                    return left > 0
                }
            },
            request: { _ in })
        // b is checked once and dropped; a until it is down.
        #expect(checked.withLock { $0 } == [a, b, a, a])
    }

    @Test func theDownloadWaitTimesOutWithWhatIsLeft() async throws {
        let a = URL(fileURLWithPath: "/made-up/a.json")
        await #expect(throws: CloudFilesError.timedOut(remaining: 1)) {
            try await SystemCloudFiles.waitUntilDownloaded(
                [a], pollInterval: .milliseconds(1), timeout: .milliseconds(20), isPending: { _ in true },
                request: { _ in })
        }
    }
}
