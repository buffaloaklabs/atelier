import Foundation
import Testing

/// No test may touch the owner's ledger: `StudioCallBudget.shared`, `StudioDesigner()` and `StudioCritic()` read the
/// process's `ATELIER_DATA_DIR`, so no file under `Tests/` names them (decision 371).
struct StudioServicesImportTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()

    @Test func noTestReadsTheOwnersLedger() throws {
        let forbidden = ["StudioCallBudget" + ".shared", "StudioDesigner" + "()", "StudioCritic" + "()"]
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
}
