import Foundation

/// The rule a variant file's stem (`ProjectStore`) and a house room's slug (`House` in `AtelierStudio`) share.
package enum Slug {
    /// `name` transliterated to Latin letters without diacritics where Foundation can, lowercased, with every run of
    /// other characters turned into one hyphen and none at the end (`Café / Den` → `cafe-den`); `fallback` when nothing
    /// is left.
    package static func base(of name: String, fallback: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var base = ""
        for character in plain.lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber) {
                base.append(character)
            } else if !base.isEmpty && !base.hasSuffix("-") {
                base.append("-")
            }
        }
        while base.hasSuffix("-") { base.removeLast() }
        return base.isEmpty ? fallback : base
    }

    /// The first of `base`, `base-2`, `base-3`, … that `isTaken` does not refuse, each cut to `maximumLength`
    /// characters with no hyphen left before its number.
    package static func unique(base: String, maximumLength: Int, isTaken: (String) -> Bool) -> String {
        var number = 1
        while true {
            let suffix = number == 1 ? "" : "-\(number)"
            var stem = String(base.prefix(maximumLength - suffix.count))
            while stem.hasSuffix("-") { stem.removeLast() }
            let candidate = stem + suffix
            if !isTaken(candidate) { return candidate }
            number += 1
        }
    }
}
