import Foundation
import Testing

/// No test reaches iCloud, a real file coordinator or a real file presenter (decisions 753 and 754): tests use
/// `StandInCloudFiles`, `UncoordinatedFiles` or a coordinator of their own, and `StandInHouseWatcher`. Nor does a test
/// look for the app's iCloud container (decision 810): `StandInAppCloudContainer` stands in for it.
struct SharedHouseGuardTests {
    static let forbidden = [
        "SystemCloudFiles" + "(", "SystemFileCoordinator" + "(", "SystemHouseWatcher" + "(",
        "SystemAppCloudContainer" + "(", "CloudHouseSource" + "(", "forUbiquityContainerIdentifier" + ":",
    ]

    @Test func noTestNamesALiveCloudOrCoordinator() throws {
        let testsRoot = repoRoot.appending(path: "Tests")
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "SharedHouseGuardTests.swift" else {
                continue
            }
            let text = try String(contentsOf: url, encoding: .utf8)
            for name in SharedHouseGuardTests.forbidden where text.contains(name) {
                found.append("\(url.lastPathComponent): \(name)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
