import Foundation

/// A common, recognizable style no profile covers, which the owner may tag a product with on the labeling page
/// (decision 830), so the labels can later seed new profiles. No metric reads a tag.
public struct StyleTag: Sendable, Equatable, Hashable {
    /// The ID a label stores, such as `art-deco`.
    public var id: String
    /// The title the page shows, such as "Art Deco".
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }

    /// Every tag the page offers, in the page's order. The coordinator's list: change it here alone.
    public static let all: [StyleTag] = [
        StyleTag(id: "scandinavian", title: "Scandinavian"),
        StyleTag(id: "industrial", title: "Industrial"),
        StyleTag(id: "farmhouse", title: "Farmhouse"),
        StyleTag(id: "coastal", title: "Coastal"),
        StyleTag(id: "traditional", title: "Traditional"),
        StyleTag(id: "mediterranean", title: "Mediterranean"),
        StyleTag(id: "rustic", title: "Rustic"),
        StyleTag(id: "art-deco", title: "Art Deco"),
        StyleTag(id: "retro", title: "Retro (1960s–70s)"),
        StyleTag(id: "transitional", title: "Transitional"),
        StyleTag(id: "modern", title: "Modern / contemporary"),
        StyleTag(id: "minimalist", title: "Minimalist"),
    ]

    /// Every tag's ID.
    public static var ids: Set<String> { Set(all.map(\.id)) }

    /// `tags` without repeats, in the list's order, any ID the list lacks last in the order given.
    public static func ordered(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        let unique = tags.filter { seen.insert($0).inserted }
        let known = all.map(\.id).filter(seen.contains)
        return known + unique.filter { !ids.contains($0) }
    }
}
