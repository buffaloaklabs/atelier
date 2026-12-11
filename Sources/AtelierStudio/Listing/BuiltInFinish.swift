import AtelierCore
import Foundation

/// A leg or base finish Drawing Room knows by name, with a made-up approximate color (decision 542): what a selection's
/// legs option is recolored toward when the page shows no swatch of it. Always shown as approximate.
public struct BuiltInFinish: Sendable, Equatable {
    public var name: String
    /// The words that name it, lowercased.
    public var words: [String]
    public var color: LabColor
    /// Whether it is a plain color ("white") rather than a wood or a metal: a fabric may be named by it too, so a value
    /// alone matching it does not make an option a legs option.
    public var isPlainColor: Bool

    init(_ name: String, _ words: [String], _ hex: String, plain: Bool = false) {
        self.name = name
        self.words = words
        self.color = LabColor(srgbHex: hex) ?? LabColor(l: 50, a: 0, b: 0)
        self.isPlainColor = plain
    }

    /// Every built-in finish; the colors are made up and approximate.
    public static let all: [BuiltInFinish] = [
        BuiltInFinish("walnut", ["walnut"], "5D402B"),
        BuiltInFinish("oak", ["oak"], "B08A5E"),
        BuiltInFinish("white oak", ["white oak"], "C8AF8C"),
        BuiltInFinish("black ash", ["black ash"], "2E2A27"),
        BuiltInFinish("ebony", ["ebony", "ebonized"], "231E1B"),
        BuiltInFinish("brass", ["brass"], "B5944C"),
        BuiltInFinish("chrome", ["chrome", "polished steel", "stainless steel"], "C9CCCF"),
        BuiltInFinish("black metal", ["black metal", "matte black", "black"], "2B2B2D"),
        BuiltInFinish("white", ["white"], "EDEBE6", plain: true),
    ]

    /// The finish `text` names, or `nil`: whole words, case and punctuation ignored, the longest matching words winning
    /// ("white oak" over "oak" and "white", "black ash" over "black").
    public static func match(_ text: String) -> BuiltInFinish? {
        let normalized =
            " "
            + String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
            .split(separator: " ").joined(separator: " ") + " "
        var best: (finish: BuiltInFinish, length: Int)?
        for finish in all {
            for word in finish.words where normalized.contains(" \(word) ") {
                if word.count > (best?.length ?? 0) { best = (finish, word.count) }
            }
        }
        return best?.finish
    }
}
