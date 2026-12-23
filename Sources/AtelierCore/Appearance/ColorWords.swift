import Foundation

/// A color in words for a prompt (decision 1260): a lightness word, a chroma word and a hue word from fixed bands of
/// CIELAB, so a model reads "light muted green" and never a hex or an L\*a\*b\* value. The bands are interpretations,
/// as `RuleConstants`' are: chroma is C\* = √(a² + b²) and hue atan2(b, a) in degrees, 0 to 360. Each band holds its
/// lower edge and not its upper one.
public enum ColorWords {
    /// Chroma below which a color darker than `nearWhiteLightness` is a neutral, "near black" or a gray, with no hue
    /// word. From that lightness up `nearWhiteChroma` is the limit.
    public static let neutralChroma = 6.0
    /// Chroma below which a color from `nearWhiteLightness` up is "near white": wider than `neutralChroma`, so a
    /// creamy white paint does not read beige.
    public static let nearWhiteChroma = 10.0
    /// Chroma from which a neutral is "slightly warm" or "slightly cool", when its hue is in either range.
    public static let tintChroma = 2.0
    /// Chroma below which a color that is not a neutral is "muted".
    public static let mutedChroma = 15.0
    /// Chroma from which a color is "vivid".
    public static let vividChroma = 35.0

    /// Lightness from which a color of a chroma below `nearWhiteChroma` is "near white".
    public static let nearWhiteLightness = 90.0
    /// Lightness below which a neutral is "near black".
    public static let nearBlackLightness = 15.0
    /// The lightness words, each up to its edge; `lightestWord` from the last edge up.
    public static let lightnessBands: [(upTo: Double, word: String)] = [
        (25, "very dark"), (45, "dark"), (65, "medium"), (82, "light"),
    ]
    /// The lightness word above every band's edge.
    public static let lightestWord = "very light"

    /// The hue words, each from its angle to the next one's. Red, the last, runs from 350 through 0 to orange.
    public static let hueBands: [(from: Double, word: String)] = [
        (25, "orange"), (55, "yellow"), (100, "green"), (160, "teal"), (200, "blue"), (290, "purple"), (330, "pink"),
        (350, "red"),
    ]

    /// The hues in which a neutral is "slightly warm".
    public static let warmHues = 30.0..<120.0
    /// The hues in which a neutral is "slightly cool".
    public static let coolHues = 180.0..<300.0

    /// The hues, orange and yellow, that read brown when dark and beige when pale.
    public static let brownHues = 25.0..<100.0
    /// Lightness below which one of `brownHues` is "brown".
    public static let brownLightness = 55.0
    /// Lightness from which one of `brownHues` is "beige", when its chroma is below `beigeChroma`.
    public static let beigeLightness = 75.0
    /// Chroma below which a pale one of `brownHues` is "beige".
    public static let beigeChroma = 20.0

    /// `color` in words: "near white, slightly warm", "light muted green", "dark brown", "medium gray". Beige stands
    /// alone, since the word already says light and muted.
    public static func describe(_ color: LabColor) -> String {
        let chroma = (color.a * color.a + color.b * color.b).squareRoot()
        let hue = hueDegrees(of: color)
        let neutralLimit = color.l >= nearWhiteLightness ? nearWhiteChroma : neutralChroma
        if chroma < neutralLimit { return neutral(lightness: color.l, chroma: chroma, hue: hue) }

        let isBrownHue = brownHues.contains(hue)
        if isBrownHue, color.l >= beigeLightness, chroma < beigeChroma { return "beige" }

        var words = [lightnessWord(color.l)]
        if chroma < mutedChroma {
            words.append("muted")
        } else if chroma >= vividChroma {
            words.append("vivid")
        }
        words.append(isBrownHue && color.l < brownLightness ? "brown" : hueWord(hue))
        return words.joined(separator: " ")
    }

    /// The bands of `describeWood`, interpretations as `describe`'s are (decision 1443).
    public enum Wood {
        /// The hues a wood may have. A color outside them that is not a neutral is a stain's or a paint's.
        public static let hues = 20.0..<100.0
        /// Chroma from which a color is too strong for wood.
        public static let maximumChroma = 55.0

        /// Lightness below which a wood of a chroma below `nearBlackChroma` is "near black": both wider than a
        /// neutral's, since ebonized wood is not as dark as black paint.
        public static let nearBlackLightness = 20.0
        /// Chroma below which a wood darker than `nearBlackLightness` is "near black".
        public static let nearBlackChroma = 8.0
        /// Chroma below which a wood from `darkLightness` up is a gray: wider than `neutralChroma`, since a gray wash
        /// keeps some of the wood's own color. A darker wood is a gray below `neutralChroma`.
        public static let grayChroma = 10.0
        /// Lightness from which a gray wood is "near white", as a whitewashed one is.
        public static let nearWhiteLightness = 85.0

        /// The lightness words, each up to its edge; `lightestWord` from the last edge up.
        public static let lightnessBands: [(upTo: Double, word: String)] = [
            (25, "very dark"), (darkLightness, "dark"), (60, "medium"), (80, "light"),
        ]
        /// The lightness word above every band's edge.
        public static let lightestWord = "pale"
        /// Lightness below which a wood is dark, and so neither "golden" nor "warm".
        public static let darkLightness = 42.0
        /// Lightness from which a wood is "blond", and below which it is "brown".
        public static let blondLightness = 70.0

        /// Hue below which a wood of a chroma from `reddishChroma` up is "reddish".
        public static let reddishHue = 55.0
        /// Chroma from which a wood's red is seen.
        public static let reddishChroma = 18.0
        /// Hue below which a color of a chroma from `vividChroma` up is a red and not a wood's, as burgundy is: where
        /// `describe` stops saying red.
        public static let strongRedHue = 25.0
        /// Lightness from which a color of a hue below `reddishHue` and a chroma from `lightRedChroma` up is not a
        /// wood's, as coral and salmon are not: a wood that red is dark.
        public static let lightRedLightness = 55.0
        /// Chroma from which a color that light and that red is not a wood's.
        public static let lightRedChroma = 38.0
        /// Chroma from which a wood is "golden".
        public static let goldenChroma = 32.0
        /// Chroma from which a brown wood is "warm". Blond is warm already.
        public static let warmChroma = 24.0
    }

    /// `color`, known to be a wood's, as people describe wood (decision 1443): "light warm brown", "pale blond", "dark
    /// reddish brown", "light gray, slightly warm", "near black". A color no wood has is described as `describe` does.
    public static func describeWood(_ color: LabColor) -> String {
        let chroma = (color.a * color.a + color.b * color.b).squareRoot()
        let hue = hueDegrees(of: color)
        let isStrongRed =
            (hue < Wood.strongRedHue && chroma >= vividChroma)
            || (hue < Wood.reddishHue && color.l >= Wood.lightRedLightness && chroma >= Wood.lightRedChroma)
        guard chroma < neutralChroma || (Wood.hues.contains(hue) && chroma < Wood.maximumChroma && !isStrongRed)
        else { return describe(color) }
        if color.l < Wood.nearBlackLightness, chroma < Wood.nearBlackChroma { return "near black" }
        let isDark = color.l < Wood.darkLightness
        if chroma < (isDark ? neutralChroma : Wood.grayChroma) {
            let word = color.l >= Wood.nearWhiteLightness ? "near white" : "\(lightnessWord(color.l)) gray"
            return word + tint(chroma: chroma, hue: hue)
        }

        let isBlond = color.l >= Wood.blondLightness
        var words = [Wood.lightnessBands.first { color.l < $0.upTo }?.word ?? Wood.lightestWord]
        if hue < Wood.reddishHue, chroma >= Wood.reddishChroma {
            words.append("reddish")
        } else if !isDark, chroma >= Wood.goldenChroma {
            words.append("golden")
        } else if !isDark, !isBlond, chroma >= Wood.warmChroma {
            words.append("warm")
        }
        words.append(isBlond ? "blond" : "brown")
        return words.joined(separator: " ")
    }

    /// The light reflectance value of `color`, `100 × Y` rounded, as decision 838 computes it.
    public static func lrv(of color: LabColor) -> Int {
        Int((100 * color.relativeLuminance).rounded())
    }

    private static func neutral(lightness: Double, chroma: Double, hue: Double) -> String {
        let word: String
        if lightness >= nearWhiteLightness {
            word = "near white"
        } else if lightness < nearBlackLightness {
            word = "near black"
        } else {
            word = "\(lightnessWord(lightness)) gray"
        }
        return word + tint(chroma: chroma, hue: hue)
    }

    /// What a neutral's words end in: ", slightly warm", ", slightly cool" or nothing.
    private static func tint(chroma: Double, hue: Double) -> String {
        guard chroma >= tintChroma else { return "" }
        if warmHues.contains(hue) { return ", slightly warm" }
        if coolHues.contains(hue) { return ", slightly cool" }
        return ""
    }

    private static func lightnessWord(_ lightness: Double) -> String {
        lightnessBands.first { lightness < $0.upTo }?.word ?? lightestWord
    }

    /// The word of the last band that starts at or before `hue`; a hue before the first band's is red, which wraps
    /// through 0.
    private static func hueWord(_ hue: Double) -> String {
        hueBands.last { $0.from <= hue }?.word ?? "red"
    }

    private static func hueDegrees(of color: LabColor) -> Double {
        let degrees = atan2(color.b, color.a) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }
}
