import Foundation

/// The rating each layout has now: `ATELIER_DATA_DIR/taste/ratings.json` (decision 1244). The log keeps every rating
/// ever set; this file answers which stars to show beside a layout.
public struct TasteRatings: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public struct Entry: Codable, Sendable, Equatable {
        /// 1 to 5.
        public var stars: Int
        /// The owner's own words, empty with none.
        public var note: String
        /// The digest of the layout as it was rated (`TasteSnapshot.digest(of:)`); another digest means the layout has
        /// been edited since.
        public var digest: String
        public var ratedAt: Date

        public init(stars: Int, note: String, digest: String, ratedAt: Date) {
            self.stars = stars
            self.note = note
            self.digest = digest
            self.ratedAt = ratedAt
        }
    }

    public var schemaVersion: Int
    /// Each rating by `key(house:room:variant:)`. A layout with no rating has no key.
    public var ratings: [String: Entry]

    /// No ratings, at the current version.
    public init() {
        schemaVersion = Self.currentSchemaVersion
        ratings = [:]
    }

    /// "<house>/<room>/<variant>", from the house's key (`TasteHouseKey`), the room's slug and the variant's name.
    public static func key(house: String, room: String, variant: String) -> String {
        "\(house)/\(room)/\(variant)"
    }
}
