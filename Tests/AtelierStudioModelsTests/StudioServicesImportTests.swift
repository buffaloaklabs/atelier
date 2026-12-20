import Foundation
import Testing

/// No test may touch the owner's ledger: `StudioCallBudget.shared`, `StudioDesigner()` and `StudioCritic()` read the
/// process's `ATELIER_DATA_DIR`, and so do a service handed `budget: .shared`, `StudioAppSupport.services()` and a
/// budget built over the process's environment, so no file under `Tests/` names any of them (decisions 371 and 382).
struct StudioServicesImportTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func noTestReadsTheOwnersLedger() throws {
        let forbidden = [
            "StudioCallBudget" + ".shared", "StudioDesigner" + "()", "StudioCritic" + "()", "budget: " + ".shared",
            "StudioAppSupport" + ".services(", "StudioCallBudget(environment: " + "ProcessInfo",
        ]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: Self.testsRoot, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "StudioServicesImportTests.swift" else {
                continue
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in forbidden where text.contains(name) {
                found.append("\(url.lastPathComponent): \(name)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// Nor may a test run the real `claude auth status`, which reads the owner's Claude login (decision 1181): no file
    /// under `Tests/` makes the live account reader with its default runner or runs the command with its default runner.
    @Test func noTestReadsTheOwnersClaudeAccount() throws {
        let forbidden = [
            "LiveClaudeAccountReader" + "()", "ClaudeAuthStatus.run" + "()",
            "SystemSubprocess(timeout: ClaudeAuthStatus",
        ]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: Self.testsRoot, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "StudioServicesImportTests.swift" else {
                continue
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in forbidden where text.contains(name) { found.append("\(url.lastPathComponent): \(name)") }
            if text.contains("LiveClaudeAccountReader" + "("), !text.contains("runner: ") {
                found.append("\(url.lastPathComponent): a live account reader without a recorded runner")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// Nor may a test reach a Vision Pro or the owner's remembered one: `LiveSpatialPreview` browses for the headset,
    /// opens sessions on it and reads `ATELIER_DATA_DIR`, as `RememberedVisionPro.standardURL()` does, and the app's
    /// defaults hold the owner's Send settings. The one observer named is the compile probe's, never called
    /// (decision 399).
    @Test func noTestReachesAVisionPro() throws {
        let forbidden = [
            "LiveSpatialPreview" + "(", "ConnectedSpatialEndpointObserver" + "(",
            "RememberedVisionPro.standardURL" + "()",
            "SendOptionMemory(defaults: " + ".standard",
        ]
        let probe = "AtelierStudioUITests/SpatialPreviewAPITests.swift"
        var found: [String] = []
        let files = FileManager.default.enumerator(at: Self.testsRoot, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "StudioServicesImportTests.swift" else {
                continue
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in forbidden where text.contains(name) {
                if url.path.hasSuffix(probe), name == "ConnectedSpatialEndpointObserver" + "(" { continue }
                found.append("\(url.lastPathComponent): \(name)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// Nor may a test run Object Capture, which takes minutes of the Mac's processor and graphics: no file under
    /// `Tests/` names the live processor or the session, and every test that runs `atelier pieces capture` binds
    /// `PiecesCommand.processor` to a stand-in (decision 428).
    @Test func noTestRunsPhotogrammetry() throws {
        let forbidden = [
            "PhotogrammetryCaptureProcessor" + "(", "Photogrammetry" + "Session", "AtelierObject" + "Capture",
        ]
        var found: [String] = []
        let files = FileManager.default.enumerator(at: Self.testsRoot, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "StudioServicesImportTests.swift" else {
                continue
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in forbidden where text.contains(name) {
                found.append("\(url.lastPathComponent): \(name)")
            }
            if text.contains("\"pieces\", \"capture\""), !text.contains("$processor" + ".withValue") {
                found.append("\(url.lastPathComponent): runs pieces capture without a stand-in")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
