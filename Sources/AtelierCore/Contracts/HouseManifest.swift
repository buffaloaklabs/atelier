import Foundation

/// `house.json` in the house directory, `ATELIER_DATA_DIR/house/`: the house's name and its rooms in order, each room a
/// `<slug>.atelier` project package beside it (decision 252).
public struct HouseManifest: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    /// A room's slug: 1 to 80 characters of `[a-z0-9-]`, the name of its `<slug>.atelier` package.
    public static let slugPattern = "^[a-z0-9-]{1,80}$"

    public var schemaVersion: Int
    public var name: String
    /// Room slugs in the order the sidebar lists them.
    public var rooms: [String]

    public init(schemaVersion: Int = HouseManifest.currentSchemaVersion, name: String, rooms: [String]) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.rooms = rooms
    }

    /// Whether `slug` matches `slugPattern`.
    public static func isValidSlug(_ slug: String) -> Bool {
        (1...80).contains(slug.count)
            && slug.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    /// Issues for a newer schema version, an empty name, a slug that is not valid, and a slug listed twice.
    public func validated() throws(ValidationError) -> HouseManifest {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: HouseManifest.currentSchemaVersion)
        if name.isEmpty { issues.add("/name", "is empty") }
        var seen: Set<String> = []
        for (index, slug) in rooms.enumerated() {
            if !HouseManifest.isValidSlug(slug) {
                issues.add("/rooms/\(index)", "is '\(slug)', not 1 to 80 characters of a to z, 0 to 9 and '-'")
            } else if !seen.insert(slug).inserted {
                issues.add("/rooms/\(index)", "is '\(slug)', which is listed earlier")
            }
        }
        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }
}
