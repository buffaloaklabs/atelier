import AtelierCore
import Foundation

/// The owner's rating of one layout, as the report's "Export ratings" button writes it.
public struct Rating: Codable, Sendable, Equatable {
    public var caseID: String
    public var model: String
    public var path: String
    /// The profile of the layout rated (`CaseOutcome.profileID`); `nil`, and absent from the file, for none.
    public var profileID: String?
    /// 1 to 5, or 0 for a layout with notes but no rating yet.
    public var stars: Int
    public var notes: String
    public var ratedAt: Date

    public init(
        caseID: String, model: String, path: String, profileID: String? = nil, stars: Int, notes: String, ratedAt: Date
    ) {
        self.caseID = caseID
        self.model = model
        self.path = path
        self.profileID = profileID
        self.stars = stars
        self.notes = notes
        self.ratedAt = ratedAt
    }
}

/// Files downloaded ratings next to the run they belong to, as `ratings.json` in the run's directory.
public enum Ratings {
    /// Merges the ratings in `url` into the run's `ratings.json`: a rating replaces an earlier one of the same layout
    /// when it is newer. Every rating must name an outcome of the run and have 0 to 5 stars; otherwise nothing is
    /// written.
    public static func `import`(from url: URL, into store: EvalRunStore) throws {
        let incoming: [Rating]
        do {
            incoming = try ContractCoding.decoder.decode([Rating].self, from: Data(contentsOf: url))
        } catch {
            throw RatingsError.unreadable(path: url.path, reason: String(describing: error))
        }
        let keys = Set(store.outcomes().map(\.key))
        for rating in incoming {
            let key = CaseOutcome.key(
                caseID: rating.caseID, model: rating.model, path: rating.path, profileID: rating.profileID)
            guard keys.contains(key) else {
                throw RatingsError.unknownOutcome(caseID: rating.caseID, model: rating.model, path: rating.path)
            }
            guard (0...5).contains(rating.stars) else {
                throw RatingsError.starsOutOfRange(caseID: rating.caseID, model: rating.model, stars: rating.stars)
            }
        }
        var merged = try load(from: store)
        for rating in incoming {
            if let index = merged.firstIndex(where: { sameLayout($0, rating) }) {
                if rating.ratedAt >= merged[index].ratedAt { merged[index] = rating }
            } else {
                merged.append(rating)
            }
        }
        try ContractCoding.encoder.encode(merged).write(to: store.ratingsURL, options: .atomic)
    }

    /// The run's ratings, or none when it has no `ratings.json`.
    public static func load(from store: EvalRunStore) throws -> [Rating] {
        guard FileManager.default.fileExists(atPath: store.ratingsURL.path) else { return [] }
        do {
            return try ContractCoding.decoder.decode([Rating].self, from: Data(contentsOf: store.ratingsURL))
        } catch {
            throw RatingsError.unreadable(path: store.ratingsURL.path, reason: String(describing: error))
        }
    }

    private static func sameLayout(_ a: Rating, _ b: Rating) -> Bool {
        a.caseID == b.caseID && a.model == b.model && a.path == b.path && a.profileID == b.profileID
    }
}

public enum RatingsError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case unknownOutcome(caseID: String, model: String, path: String)
    case starsOutOfRange(caseID: String, model: String, stars: Int)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason):
            "The ratings file \(path) could not be read: \(reason)"
        case .unknownOutcome(let caseID, let model, let path):
            "A rating names \(caseID) by \(model) (\(path)), which this run has no outcome for. Is it from another run?"
        case .starsOutOfRange(let caseID, let model, let stars):
            "The rating of \(caseID) by \(model) has \(stars) stars; ratings run from 1 to 5, or 0 for notes only."
        }
    }
}
