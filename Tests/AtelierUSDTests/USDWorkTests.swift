import Foundation
import Synchronization
import Testing

@testable import AtelierUSD

/// USD's one turn (decision 1720). The crash it prevents is a race inside Apple's USD that no test can bring about at
/// will, so these check what prevents it: that a turn keeps every other thread out until its stage has gone, and that
/// no code under `Sources/` opens a stage without one.
struct USDWorkTests {
    /// Whether another thread could take a turn now.
    private static func isFreeElsewhere() -> Bool {
        let answer = Mutex(false)
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let free = USDWork.isFree()
            answer.withLock { $0 = free }
            done.signal()
        }
        done.wait()
        return answer.withLock { $0 }
    }

    /// Stands for a stage: says, as it goes, whether another thread could have taken a turn.
    private final class Probe {
        private let left: (Bool) -> Void
        init(_ left: @escaping (Bool) -> Void) { self.left = left }
        deinit { left(USDWorkTests.isFreeElsewhere()) }
    }

    /// As every function that opens a stage is written: the turn, its `defer`, then the stage.
    private static func opensAProbe(_ left: @escaping (Bool) -> Void) -> Bool {
        USDWork.begin()
        defer { USDWork.end() }
        let probe = Probe(left)
        return withExtendedLifetime(probe) { isFreeElsewhere() }
    }

    @Test(.usesUSD) func aTurnKeepsOtherThreadsOutUntilItsStageHasGone() {
        var freeAsItWent: [Bool] = []
        let freeWhileOpen = Self.opensAProbe { freeAsItWent.append($0) }
        #expect(!freeWhileOpen)
        #expect(freeAsItWent == [false])
    }

    @Test(.usesUSD) func aTurnNestsOnItsThread() {
        let inside = USDWork.exclusively {
            USDWork.exclusively {}
            return Self.isFreeElsewhere()
        }
        #expect(!inside)
    }

    /// The executor's threads are not the concurrency pool's, so one that waits for a turn holds none of them.
    @Test func theExecutorRunsOnItsOwnQueue() async {
        let label = await Task.detached(executorPreference: USDWork.executor) {
            String(cString: __dispatch_queue_get_label(nil))
        }.value
        #expect(label == "com.buffaloak.Atelier.usd")
    }

    #if os(macOS)
        /// A process that ends while another thread writes a stage waits for it: USD's own registries go as the process
        /// exits, and a stage still open then reads them (decision 1907). Without the wait most of these end
        /// with signal 11.
        @Test(.usesUSD, arguments: 1...8) func aProcessThatEndsWaitsForTheStageBeingWritten(_ round: Int) async {
            await #expect(processExitsWith: .success) {
                let written = DispatchSemaphore(value: 0)
                for _ in 0..<3 {
                    Thread.detachNewThread {
                        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        while true {
                            try? SyntheticPieceModel.write(
                                SyntheticPieceModel.sectional, to: folder.appending(path: "model.usdz"))
                            written.signal()
                        }
                    }
                }
                Thread.detachNewThread {
                    for _ in 0..<5 { written.wait() }
                    exit(EXIT_SUCCESS)
                }
                try await Task.sleep(for: .seconds(60))
            }
        }
    #endif

    /// Every line under `Sources/` that opens a stage or a layer comes after `USDWork.begin()` in its own function, or
    /// is in one of the places named here, which only run in a caller's turn; and every load of a USDZ through SceneKit
    /// or Model I/O is inside `USDWork.exclusively`.
    @Test func noStageIsOpenedOutsideATurn() throws {
        let inACallersTurn: Set = [
            "AtelierUSD/USDExporter.swift: makeStage", "AtelierUSD/USDExporter.swift: addModel",
            "AtelierUSD/USDEnvironment.swift: ",
        ]
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources", directoryHint: .isDirectory)
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var found: [String] = []
        var opened = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            let path = String(url.path.dropFirst(sources.path.count + 1))
            var function = ""
            var hasTurn = false
            var recent: [Substring] = []
            for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
                let code = line.drop { $0 == " " }
                if code.hasPrefix("//") { continue }
                recent = Array(recent.suffix(3)) + [code]
                if let declared = code.firstMatch(of: /^(?:[a-z@]+ )*func (\w+)/) {
                    function = String(declared.1)
                    hasTurn = false
                }
                if code.contains("USDWork.begin()") || code.contains("USDWork.exclusively") { hasTurn = true }
                if code.contains(/USDStage\(\)|USDStage\.open\(|USDLayer\.open\(/) {
                    opened += 1
                    if !hasTurn, !inACallersTurn.contains("\(path): \(function)") { found.append("\(path): \(code)") }
                }
                if code.contains(/SCNScene\(url:|MDLAsset\(url:/) {
                    opened += 1
                    if !recent.contains(where: { $0.contains("USDWork.exclusively") }) {
                        found.append("\(path): \(code)")
                    }
                }
            }
        }
        #expect(opened > 15)
        #expect(found.isEmpty, "\(found)")
    }
}
