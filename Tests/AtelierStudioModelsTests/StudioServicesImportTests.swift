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
}
