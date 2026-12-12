/// ABO's free-text `style` values to the shipped design profiles, for the bake-off's arm 4 (ABO's own labels) and its
/// sample's strata (decision 782, changeable; the coordinator reviews it with the owner before any real call). Generic
/// style words only: vocabulary, as MagicPlan's type names are, never a value tied to a product. A word that names no
/// profile is listed with nil, so a reader sees it was considered: "Contemporary", "Modern" and "Transitional" cut
/// across the profiles.
public enum ABOStyleTable {
    /// Each folded style word with its profile, or nil when it maps to none.
    public static let entries: [(style: String, profileID: String?)] = [
        ("mid century modern", "mid-century-modern"),
        ("mid century", "mid-century-modern"),
        ("midcentury modern", "mid-century-modern"),
        ("midcentury", "mid-century-modern"),
        ("mcm", "mid-century-modern"),
        ("retro", "mid-century-modern"),
        ("bohemian", "eclectic-bohemian"),
        ("boho", "eclectic-bohemian"),
        ("boho chic", "eclectic-bohemian"),
        ("eclectic", "eclectic-bohemian"),
        ("bold eclectic", "eclectic-bohemian"),
        ("global", "eclectic-bohemian"),
        ("moroccan", "eclectic-bohemian"),
        ("japandi", "japandi"),
        ("japanese", "japandi"),
        ("scandinavian", "japandi"),
        ("nordic", "japandi"),
        ("zen", "japandi"),
        ("traditional", "classical-symmetry"),
        ("classic", "classical-symmetry"),
        ("classical", "classical-symmetry"),
        ("neoclassical", "classical-symmetry"),
        ("french country", "classical-symmetry"),
        ("contemporary", nil),
        ("modern", nil),
        ("transitional", nil),
        ("industrial", nil),
        ("rustic", nil),
        ("farmhouse", nil),
        ("modern farmhouse", nil),
        ("glam", nil),
        ("coastal", nil),
        ("minimalist", nil),
        ("organic modern", nil),
        ("art deco", nil),
    ]

    private static let byStyle: [String: String?] = Dictionary(
        entries.map { ($0.style, $0.profileID) }, uniquingKeysWith: { first, _ in first })

    /// The profile `style` names, case, accents, hyphens and spacing folded; nil when it names none or is not listed.
    public static func profile(for style: String) -> String? {
        byStyle[fold(style)] ?? nil
    }

    /// `style` as lowercase words joined by single spaces: "Mid-Century  Modern" is "mid century modern".
    public static func fold(_ style: String) -> String {
        ABOKindTable.words(style).joined(separator: " ")
    }
}
