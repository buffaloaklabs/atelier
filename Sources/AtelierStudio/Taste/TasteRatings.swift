import Foundation

/// The rating each layout has now: `ATELIER_DATA_DIR/taste/ratings.json` (decision 1244). The log keeps every rating
/// ever set; this file answers which stars to show beside a layout.
public struct TasteRatings: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public struct Entry: Codable, Sendable, Equatable {
        /// The stars a rating may have.
        public static let starRange = 1...5

        /// The longest note kept, in characters. The number is an interpretation of "a note, one line".
        public static let noteLimit = 500

        /// `text` as a note is kept: on one line, without the spaces around it, cut to `noteLimit`.
        public static func note(from text: String) -> String {
            let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
            return String(line.trimmingCharacters(in: .whitespaces).prefix(noteLimit))
        }

        /// Whether `other` is the same rating of the same layout, whenever each was made.
        public func isSameRating(as other: Entry) -> Bool {
            stars == other.stars && note == other.note && digest == other.digest
        }

        /// Why a rating of `stars` is refused; `nil` for 1 to 5.
        static func refusal(ofStars stars: Int) -> String? {
            starRange.contains(stars) ? nil : "a rating has 1 to 5 stars, not \(stars)"
        }

        /// 1 to 5. An entry with any other number is not written and does not decode.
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

        private enum CodingKeys: String, CodingKey {
            case stars, note, digest, ratedAt
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            stars = try container.decode(Int.self, forKey: .stars)
            note = try container.decode(String.self, forKey: .note)
            digest = try container.decode(String.self, forKey: .digest)
            ratedAt = try container.decode(Date.self, forKey: .ratedAt)
            if let refusal = Self.refusal(ofStars: stars) {
                throw DecodingError.dataCorruptedError(forKey: .stars, in: container, debugDescription: refusal)
            }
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

    /// Moves the entries of `rooms` from the house key `old` to `new`; where both have one, the later stays.
    public mutating func renameHouse(from old: String, to new: String, rooms: Set<String>) {
        guard old != new else { return }
        for (key, entry) in ratings {
            let parts = key.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, parts[0] == old, rooms.contains(parts[1]) else { continue }
            ratings[key] = nil
            let moved = Self.key(house: new, room: parts[1], variant: parts[2])
            if let there = ratings[moved], there.ratedAt > entry.ratedAt { continue }
            ratings[moved] = entry
        }
    }

    /// "<house>/<room>/<variant>", from the house's key (`TasteHouseKey`), the room's slug and the variant's name.
    public static func key(house: String, room: String, variant: String) -> String {
        "\(house)/\(room)/\(variant)"
    }
}
