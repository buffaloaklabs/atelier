import AtelierCore
import Foundation
import Synchronization

@testable import AtelierStudio

/// A clock the tests move: it advances only when something sleeps on it, and the sleeps are recorded.
final class FakeClock: Sendable {
    private let state = Mutex((elapsed: Duration.zero, sleeps: [Duration]()))
    let start = ContinuousClock.now

    var now: ContinuousClock.Instant { start + state.withLock { $0.elapsed } }
    var sleeps: [Duration] { state.withLock { $0.sleeps } }

    func sleep(_ duration: Duration) {
        state.withLock {
            $0.sleeps.append(duration)
            $0.elapsed += duration
        }
    }

    func pacer(requestsPerSecond: Double = 10) -> RequestPacer {
        RequestPacer(requestsPerSecond: requestsPerSecond, now: { self.now }, sleep: { self.sleep($0) })
    }
}

/// A temporary folder removed by the caller.
func pluginTestFolder(_ name: String = "plugin-test") throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A made-up plugin folder under `parent`: a valid manifest and a README, and any extra files.
@discardableResult
func writeMadeUpPlugin(
    in parent: URL, named name: String = "example-plugin", manifest: PluginManifest? = nil,
    extra: [String: String] = [:]
) throws -> URL {
    let folder = parent.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let manifest = manifest ?? PluginManifestValidatorTests.manifest()
    try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
    try Data("A made-up plugin.\n".utf8).write(to: folder.appending(path: "README.md"))
    for (path, text) in extra {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    return folder
}

/// A wall clock the tests move by hand.
final class StepClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_797_315_300)) { current = Mutex(start) }

    var now: Date { current.withLock { $0 } }

    func advance(_ seconds: TimeInterval) { current.withLock { $0 = $0.addingTimeInterval(seconds) } }
}
