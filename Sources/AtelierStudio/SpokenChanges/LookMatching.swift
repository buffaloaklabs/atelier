import AtelierCore
import Foundation

/// What matching products to a look takes (decision 2110): the owner's whole sentence, what the piece is now, and the
/// products that already suit it by kind, size and price. The answer names these products and no other.
public struct LookMatchRequest: Sendable {
    /// The most products one call is shown. The coordinator's, changeable.
    public static let maximumCandidates = 24

    public var words: String
    /// A line on the piece as it is: "Harbor Sofa, sofa, 7′ 3″ wide".
    public var current: String
    /// What the owner wrote about the room, as a prompt quotes it (decision 2152).
    public var about: String?
    public var candidates: [SuggestionCandidate]
    /// The photos kept of the products, by their IDs: a source whose terms keep none has none here.
    public var photos: [String: URL]
    /// The model the owner chose for the designer conversation, which compares the looks too.
    public var chosenModel: String?

    public init(
        words: String, current: String, about: String? = nil, candidates: [SuggestionCandidate],
        photos: [String: URL] = [:],
        chosenModel: String? = nil
    ) {
        self.words = words
        self.current = current
        self.about = about
        self.candidates = Array(candidates.prefix(Self.maximumCandidates))
        self.photos = photos
        self.chosenModel = chosenModel
    }
}

/// One product that suits the words, and how well.
public struct LookMatch: Sendable, Equatable {
    public enum Quality: String, Sendable, Codable, CaseIterable {
        case good, close
    }

    public var productID: String
    public var quality: Quality
    /// What does not match, in a few words: "only in gray"; nil when nothing.
    public var misses: String?
    /// Whether only its words were read, with no model.
    public var isByWords: Bool

    public init(productID: String, quality: Quality, misses: String? = nil, isByWords: Bool = false) {
        self.productID = productID
        self.quality = quality
        self.misses = misses
        self.isByWords = isByWords
    }
}

/// The seam to the model that looks at products' photos (decision 2110), which `AtelierStudioModels` fills.
public protocol LookMatching: Sendable {
    /// The products that suit the request, best first; empty when none does; `nil` when no answer could be had, and the
    /// words are then matched on text alone. Never throws.
    func match(_ request: LookMatchRequest) async -> [LookMatch]?
}

/// Matching with no model: products whose names, materials and makers hold the most of the words come first. It has seen
/// no photo, so every match is only close.
public enum TextLookMatch {
    /// Words that say nothing of a look.
    static let ignored: Set<String> = [
        "a", "an", "the", "and", "or", "but", "in", "with", "something", "more", "less", "one", "make", "it", "this",
        "to", "of", "me", "show", "please", "like", "bit", "little", "that", "is", "be", "for", "i", "want", "some",
        "change", "different", "other", "another",
    ]

    public static func match(_ request: LookMatchRequest) -> [LookMatch] {
        let asked = words(request.words).subtracting(ignored)
        var ranked: [(offset: Int, id: String, matches: Int)] = []
        for (offset, candidate) in request.candidates.enumerated() {
            let product = candidate.product
            let said = [product.name, product.maker ?? ""] + (candidate.judgment?.materials ?? [])
            let matches = asked.intersection(words(said.joined(separator: " "))).count
            ranked.append((offset, product.id, matches))
        }
        ranked.sort { $0.matches != $1.matches ? $0.matches > $1.matches : $0.offset < $1.offset }
        return ranked.map { LookMatch(productID: $0.id, quality: .close, isByWords: true) }
    }

    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }
}
