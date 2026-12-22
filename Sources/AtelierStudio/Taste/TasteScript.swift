import AtelierCore
import Foundation

/// `--taste-script`'s file (decision 1251): a made-up taste log, ratings and accepted targets, installed in a temporary
/// folder at launch, so the screenshots show the stars and the Taste tab and never the owner's own.
public struct TasteScript: Codable, Sendable {
    /// One layout of the fixture house's `living-rect` rated.
    public struct ScriptRating: Codable, Sendable {
        public var variant: String
        public var stars: Int
        public var note: String
        /// Whether the rating is of the layout as it is. Otherwise it has a made-up digest, as if the layout had been
        /// edited since.
        public var current: Bool

        public init(variant: String, stars: Int, note: String, current: Bool) {
            self.variant = variant
            self.stars = stars
            self.note = note
            self.current = current
        }
    }

    /// The room the ratings are in.
    static let room = "living-rect"

    /// The log's made-up lines, from a house of their own.
    public var events: [TasteEvent]
    public var ratings: [ScriptRating]
    public var learned: LearnedTargets

    /// The file at `url`.
    public static func load(_ url: URL) throws -> TasteScript {
        try ContractCoding.decoder.decode(TasteScript.self, from: Data(contentsOf: url))
    }

    /// Writes the script into `store`. Each rating measures its layout in `house` and is written as the studio writes
    /// one, to the ratings and to the log, dated as the latest event.
    public func install(into store: any TasteRecording, house: House) throws {
        try store.writeLearned(learned)
        for event in events { try store.append(event) }
        guard !ratings.isEmpty else { return }
        let project = try house.store(forRoom: Self.room)
        let room = try project.room()
        let houseKey = TasteHouseKey.of(houseName: try house.manifest().name)
        let date = events.map(\.date).max() ?? Date(timeIntervalSince1970: 0)
        for rating in ratings {
            var snapshot = try TasteSnapshot.make(room: room, layout: try project.layout(variant: rating.variant))
            if !rating.current { snapshot.digest = SHA256Digest.hex(of: Data("made-up-\(rating.variant)".utf8)) }
            try store.setRating(
                TasteRatings.Entry(stars: rating.stars, note: rating.note, digest: snapshot.digest, ratedAt: date),
                forKey: TasteRatings.key(house: houseKey, room: Self.room, variant: rating.variant))
            try store.append(
                TasteEvent(
                    date: date, house: houseKey, room: Self.room, roomType: room.roomType,
                    kind: .rated(TasteEvent.Rating(stars: rating.stars, note: rating.note, snapshot: snapshot))))
        }
    }
}
