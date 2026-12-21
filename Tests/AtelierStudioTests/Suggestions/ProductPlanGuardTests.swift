import Foundation
import Testing

/// No test of the product plan reaches the live transport or the owner's index (the catalog designer design's
/// testing; decision 1225): no file under `Tests/` that names the plan or the Products view names the live transport,
/// the default data directory or its path. The words are split so this file does not match itself.
struct ProductPlanGuardTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test func noTestReachesTheLiveTransportOrTheOwnersIndex() throws {
        let subjects = ["Product" + "Plan", "Pro" + "ducts"]
        let forbidden = ["URLSession" + "Transport(", "DataDirectory" + ".url(", "Application Support" + "/Atelier"]
        var found: [String] = []
        var scanned = 0
        let enumerator = FileManager.default.enumerator(at: Self.testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            guard subjects.contains(where: text.contains) else { continue }
            scanned += 1
            for word in forbidden where text.contains(word) { found.append("\(url.lastPathComponent): \(word)") }
        }
        #expect(scanned > 0, "the guard found no test of the product plan under \(Self.testsRoot.path)")
        #expect(found.isEmpty, "\(found)")
    }
}
