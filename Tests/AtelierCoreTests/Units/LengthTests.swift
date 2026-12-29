import Testing

@testable import AtelierCore

struct LengthTests {
    @Test(arguments: [
        (0.4064, "1′ 4″"),
        (2.4384, "8′ 0″"),
        (0.0127, "0′ ½″"),
        (0.51, "1′ 8″"),
        (0.2159, "0′ 8½″"),
        (0.3048, "1′ 0″"),
        (-0.3048, "−1′ 0″"),
    ])
    func feetAndInchesRoundsToTheNearestHalfInch(meters: Double, text: String) {
        #expect(Length.feetAndInches(meters) == text)
    }

    @Test(arguments: [
        (0.0127, "½″"), (0.1397, "5½″"), (0.127, "5″"), (0.762, "30″"), (0, "0″"),
        (-0.127, "−5″"), (-0.0127, "−½″"), (-0.001, "0″"),
        (1500, "1500 m"), (-1500, "-1500 m"), (.infinity, "—"), (.nan, "—"),
    ])
    func inchesRoundsToTheNearestHalfInch(meters: Double, text: String) {
        #expect(Length.inches(meters) == text)
    }

    @Test func roundingCarriesIntoTheNextFoot() {
        #expect(Length.feetAndInches(0.3047) == "1′ 0″")
    }

    @Test(arguments: [
        ("8'", 2.4384),
        ("8' 6\"", 2.5908),
        ("8ft 6in", 2.5908),
        ("102\"", 2.5908),
        ("2.5m", 2.5),
        ("250 cm", 2.5),
        ("8′ 6½″", 2.6035),
        ("30 in", 0.762),
        ("1200mm", 1.2),
        ("8’ 6”", 2.5908),
        ("8‘ 6“", 2.5908),
        ("102”", 2.5908),
        ("8’", 2.4384),
    ])
    func parseAcceptsCommonForms(text: String, meters: Double) throws {
        let parsed = try #require(Length.parse(text))
        #expect(isClose(parsed, meters, within: 1e-9))
    }

    /// Every fraction written as one character, with or without a space before it (decision 1681).
    @Test(arguments: [
        ("8¼″", 0.20955),
        ("8′ 6¾″", 2.60985),
        ("6⅓ in", 0.16086666666666667),
        ("⅔ ft", 0.2032),
        ("⅛″", 0.003175),
        ("1⅜″", 0.034925),
        ("⅝ in", 0.015875),
        ("2⅞″", 0.073025),
        ("8 ½″", 0.2159),
        ("8 ¼ inches", 0.20955),
    ])
    func parseReadsEveryFractionCharacter(text: String, meters: Double) throws {
        let parsed = try #require(Length.parse(text))
        #expect(isClose(parsed, meters, within: 1e-9))
    }

    @Test(arguments: [
        "", "eight feet", "8", "2m 30cm", "6\" 8'", "8' 6\" 3\"", "1.2.3m", "-2m", "8½¼″", "8 ½ ¼″", "8.5 ½″", "¼",
    ])
    func parseRejectsMalformedText(text: String) {
        #expect(Length.parse(text) == nil)
    }

    @Test(arguments: [0.0127, 0.4064, 0.91, 2.44, 4.27, 7.5])
    func formattedTextParsesBackWithinAQuarterInch(meters: Double) throws {
        let parsed = try #require(Length.parse(Length.feetAndInches(meters)))
        #expect(abs(parsed - meters) <= 0.0254 / 4 + 1e-12)
    }
}
