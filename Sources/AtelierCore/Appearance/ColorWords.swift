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
        guard chroma >= tintChroma else { return word }
        if warmHues.contains(hue) { return "\(word), slightly warm" }
        if coolHues.contains(hue) { return "\(word), slightly cool" }
        return word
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
