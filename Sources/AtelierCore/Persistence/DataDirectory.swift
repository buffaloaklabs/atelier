import Foundation

/// Where the owner's data lives: eval runs, the ledger, the playbook override, the personal profile and the house.
public enum DataDirectory {
    /// `ATELIER_DATA_DIR` when set and not empty, else `~/Library/Application Support/Atelier`.
    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let path = environment["ATELIER_DATA_DIR"], !path.isEmpty { return URL(fileURLWithPath: path) }
        let support =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Atelier")
    }
}
