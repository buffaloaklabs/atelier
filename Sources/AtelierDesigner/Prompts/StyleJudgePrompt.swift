import AtelierCore
import Foundation

/// The style judge's prompt (decision 784): each profile by ID, title, summary, palette names and materials; the
/// product's name, brand and bullet text cut to 1,200 characters; and the closed lists. American English is pinned.
/// Version 2 (decision 855) defines the verdicts more strictly, since version 1's judge called broad styles typical
/// of products a designer would not name them for; version 1 stays available, so its runs can be resumed and compared.
public enum StyleJudgePrompt {
    /// The version a judging pass uses unless it names another.
    public static let version = 1

    /// Every version that can be asked for.
    public static let versions: ClosedRange<Int> = 1...2

    /// The most characters of bullet text sent.
    public static let maximumTextLength = 1200

    /// Version 1's instructions.
    public static let instructions = """
        You judge one furniture product against a fixed set of interior design styles, for a room planning app. For \
        each listed style give one verdict: typical when a designer working in that style would choose this product \
        for it, compatible when it would sit well in a room of that style without defining it, and off when it would \
        not suit it. Judge the product itself, as its photo and description show it, not the photo's setting. Name the \
        product's kind from the listed kinds, or notFurniture. Name its visible materials using only the listed \
        material words, and give its visual weight, what it stands on and how much ornament it carries using only the \
        listed words. Answer in the requested structure only. Write in American English.
        """

    /// Version 2's instructions: typical only for a style the product plainly and specifically belongs to, at most two.
    public static let strictInstructions = """
        You judge one furniture product against a fixed set of interior design styles, for a room planning app. For \
        each listed style give one verdict. typical: the product plainly and specifically belongs to that style, such \
        that a designer describing the product would name that style for it. At most two styles may be typical, and \
        often none is. compatible: the product would sit comfortably in a room of that style. off: otherwise. A \
        generic, plain or broadly contemporary piece is compatible with many styles but typical of none. Judge the \
        product itself, as its photo and description show it, not the photo's setting. Name the product's kind from \
        the listed kinds, or notFurniture. Name its visible materials using only the listed material words, and give \
        its visual weight, what it stands on and how much ornament it carries using only the listed words. Answer in \
        the requested structure only. Write in American English.
        """

    /// The instructions of `version`; a version outside `versions` reads as the nearest one.
    public static func instructions(version: Int) -> String {
        version >= 2 ? strictInstructions : instructions
    }

    /// The request for one product.
    public static func request(product: JudgeProduct, profiles: [DesignProfile], withPhoto: Bool) -> String {
        var lines: [String] = []
        lines.append("Styles:")
        for profile in profiles {
            let palette = profile.palette.map(\.name).joined(separator: ", ")
            lines.append(
                "- \(profile.id): \(profile.title). \(profile.summary) Palette: \(palette.isEmpty ? "none given" : palette)."
                    + " Materials: \(profile.materials.joined(separator: ", ")).")
        }
        lines.append("")
        lines.append("Kinds: \(FurnitureKind.allCases.map(\.rawValue).joined(separator: ", ")), or notFurniture.")
        lines.append("Material words: \(StyleJudgment.materialWords(profiles: profiles).joined(separator: "; ")).")
        lines.append("Visual weight: \(VisualWeight.allCases.map(\.rawValue).joined(separator: ", ")).")
        lines.append("Legs: \(Legs.allCases.map(\.rawValue).joined(separator: ", ")).")
        lines.append("Ornament: \(Ornament.allCases.map(\.rawValue).joined(separator: ", ")).")
        lines.append("")
        lines.append("Product:")
        lines.append("Name: \(product.name)")
        lines.append("Brand: \(product.brand)")
        lines.append("Description: \(cut(product.bulletText))")
        if withPhoto { lines.append("The product's photo is attached.") }
        return lines.joined(separator: "\n")
    }

    /// `text` cut to `maximumTextLength` characters.
    static func cut(_ text: String) -> String {
        String(text.prefix(maximumTextLength))
    }

    /// The prompt's hash, `SHA256Digest` of the version, its instructions, the template (a request for an empty
    /// product) and each profile's ID and `version`: a changed prompt, version or profile changes it.
    public static func hash(profiles: [DesignProfile], version: Int = version) -> String {
        let empty = JudgeProduct(itemID: "", name: "", brand: "", bulletText: "", photo: nil)
        var text =
            "version \(version)\n" + instructions(version: version) + "\n"
            + request(product: empty, profiles: profiles, withPhoto: true)
        for profile in profiles { text += "\n\(profile.id)@\(profile.version)" }
        return SHA256Digest.hex(of: Data(text.utf8))
    }
}
