/// ABO's free-text `style` values to the design profiles, for the bake-off's arm 4 (ABO's own labels) and its sample's
/// strata (decision 782, changeable; amended by decision 830 for the twelve style profiles added after it). Generic
/// style words only: vocabulary, as MagicPlan's type names are, never a value tied to a product. A word that names no
/// profile is listed with nil, so a reader sees it was considered. The table may name a profile the loaded playbook
/// lacks; `profile(for:among:)` maps such a word to none.
public enum ABOStyleTable {
    /// Each folded style word with its profile, or nil when it maps to none.
    public static let entries: [(style: String, profileID: String?)] = [
        ("mid century modern", "mid-century-modern"),
        ("mid century", "mid-century-modern"),
        ("midcentury modern", "mid-century-modern"),
        ("midcentury", "mid-century-modern"),
        ("mcm", "mid-century-modern"),
        ("bohemian", "eclectic-bohemian"),
        ("boho", "eclectic-bohemian"),
        ("boho chic", "eclectic-bohemian"),
        ("eclectic", "eclectic-bohemian"),
        ("bold eclectic", "eclectic-bohemian"),
        ("global", "eclectic-bohemian"),
        ("moroccan", "eclectic-bohemian"),
        ("japandi", "japandi"),
        ("japanese", "japandi"),
        ("zen", "japandi"),
        ("classic", "classical-symmetry"),
        ("classical", "classical-symmetry"),
        ("neoclassical", "classical-symmetry"),
        ("scandinavian", "scandinavian"),
        ("nordic", "scandinavian"),
        ("industrial", "industrial"),
        ("farmhouse", "farmhouse"),
        ("modern farmhouse", "farmhouse"),
        // A provincial country house: closer to Farmhouse's plain, lived-in room than to Classical symmetry's axis.
        ("french country", "farmhouse"),
        ("coastal", "coastal"),
        ("nautical", "coastal"),
        ("beach", "coastal"),
        ("traditional", "traditional"),
        ("mediterranean", "mediterranean"),
        ("rustic", "rustic"),
        ("lodge", "rustic"),
        ("cabin", "rustic"),
        ("art deco", "art-deco"),
        ("retro", "retro"),
        ("transitional", "transitional"),
        ("modern", "modern"),
        ("contemporary", "modern"),
        ("minimalist", "minimalist"),
        ("glam", nil),
        ("organic modern", nil),
    ]

    private static let byStyle: [String: String?] = Dictionary(
        entries.map { ($0.style, $0.profileID) }, uniquingKeysWith: { first, _ in first })

    /// The profile `style` names, case, accents, hyphens and spacing folded; nil when it names none or is not listed.
    /// The ID may name a profile the loaded playbook lacks; read through `profile(for:among:)` to compare with labels.
    public static func profile(for style: String) -> String? {
        byStyle[fold(style)] ?? nil
    }

    /// The profile `style` names when `profileIDs`, the loaded profiles, hold it; nil otherwise.
    public static func profile(for style: String, among profileIDs: Set<String>) -> String? {
        profile(for: style).flatMap { profileIDs.contains($0) ? $0 : nil }
    }

    /// `style` as lowercase words joined by single spaces: "Mid-Century  Modern" is "mid century modern".
    public static func fold(_ style: String) -> String {
        ABOKindTable.words(style).joined(separator: " ")
    }
}
