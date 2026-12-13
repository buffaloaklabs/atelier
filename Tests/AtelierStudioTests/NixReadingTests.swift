import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A Nix reading read from made-up text and filled into a finish form (decision 859). The values are made up; no
/// image of a real reading is read.
struct NixReadingTests {
    private let sample = LabColor(l: 92.23, a: -0.10, b: 4.88)

    private func read(_ lines: [String]) -> Result<NixReading, NixReadingError> {
        NixScanReader.read(lines)
    }

    @Test func readsTheSharedImagesTwoLinesAndPassesOverTheLogo() throws {
        let reading = try read(["#ece9df", "92.23, -0.10, 4.88", "nix", "Color Sensor"]).get()
        #expect(reading.hex == "#ECE9DF")
        #expect(reading.lab == sample)
        #expect(reading.illuminant == .d50)
    }

    @Test(arguments: [
        ["Hex: ECE9DF", "Lab: 92.23, -0.10, 4.88"],
        ["HEX #ece9df", "CIELAB (D50/2°) 92.23 -0.10 4.88"],
        ["ece9df", "L*a*b*: 92.23, -0.10, 4.88"],
        ["#ECE9DF", "L* 92.23 a* -0.10 b* 4.88"],
        ["#ECE9DF", "L*: 92.23", "a*: -0.10", "b*: 4.88"],
        ["Made-up reading", "RGB: 236, 233, 223", "#ece9df", "92.23 -0.10 4.88", "LRV: 81"],
    ])
    func readsLabeledForms(lines: [String]) throws {
        let reading = try read(lines).get()
        #expect(reading.hex == "#ECE9DF")
        #expect(reading.lab == sample)
    }

    @Test func readsMinusSignsWrittenAsUnicode() throws {
        let reading = try read(["92.23, \u{2212}0.10, \u{2212}4.88"]).get()
        #expect(reading.lab == LabColor(l: 92.23, a: -0.10, b: -4.88))
        #expect(reading.hex == nil)
        let dashed = try read(["92.23, \u{2013}0.10, 4.88"]).get()
        #expect(dashed.lab == sample)
    }

    /// Vision gave "#есe9df", its "е" and "с" Cyrillic, for a drawn "#ece9df".
    @Test func readsCyrillicLookalikesAsHexDigits() throws {
        #expect(try read(["#\u{0435}\u{0441}e9df"]).get().hex == "#ECE9DF")
    }

    @Test func refusesACommaDecimal() {
        #expect(read(["92,23, -0,10, 4,88"]) == .failure(.commaDecimal))
        #expect(read(["92,23 -0,10 4,88", "nix"]) == .failure(.commaDecimal))
    }

    @Test func refusesTextWithNeitherPart() {
        #expect(read([]) == .failure(.noColor))
        #expect(read(["nix", "Color Sensor"]) == .failure(.noColor))
        #expect(read(["RGB 60, 50, 40", "12/13/2026", "92.23, -0.10"]) == .failure(.noColor))
        #expect(read(["facade"]) == .failure(.noColor))
    }

    @Test func takesEitherPartAlone() throws {
        #expect(try read(["#ece9df", "nix Color Sensor"]).get() == NixReading(hex: "#ECE9DF"))
        #expect(try read(["92.23, -0.10, 4.88"]).get() == NixReading(lab: sample))
    }

    @Test func aReadingNamingD65IsTakenAsItReads() throws {
        let reading = try read(["Lab D65/2°: 92.23, -0.10, 4.88"]).get()
        #expect(reading.illuminant == .d65)
        #expect(reading.labD65 == sample)
    }

    // MARK: The form

    @Test func fillsTheFormWithTheAdaptedLab() throws {
        var form = FinishForm(nil)
        form.kind = .wood
        form.name = "Made-up chip"
        let made = form.importing(try read(["#ece9df", "92.23, -0.10, 4.88"]).get())
        #expect(made.form.entry == .lab)
        #expect(made.form.kind == .wood)
        #expect(made.form.name == "Made-up chip")
        #expect([made.form.l, made.form.a, made.form.b] == ["92.18", "-0.55", "4.84"])
        #expect(made.form.hex == "#ECE9DF")
        #expect(made.form.lrv == "81")
        #expect(made.notes == [NixReadingText.adapted, "LRV 81 is computed from the color."])
        let finish = try made.form.finish().get()
        #expect(finish.source == .lab)
        #expect(finish.color == LabColor(l: 92.18, a: -0.55, b: 4.84))
    }

    @Test func aHexAloneIsEnteredAsHex() throws {
        let made = FinishForm(nil).importing(NixReading(hex: "#ECE9DF"))
        #expect(made.form.entry == .hex)
        #expect(made.notes.first == NixReadingText.hexOnly)
        #expect(try made.form.finish().get().source == .hex)
    }

    @Test func aTypedLRVIsKeptAndTheComputedOneOffered() {
        var form = FinishForm(nil)
        form.lrv = "70"
        let made = form.importing(NixReading(lab: sample))
        #expect(made.form.lrv == "70")
        #expect(made.offeredLRV == "81")
    }

    @Test func aSwatchSampleIsEnteredAsHexWithItsNote() throws {
        let made = try #require(FinishForm(nil).importingSwatch(hex: "ece9df"))
        #expect(made.form.entry == .hex)
        #expect(made.form.hex == "#ECE9DF")
        #expect(made.notes.first == NixReadingText.swatchSampled)
        #expect(FinishForm(nil).importingSwatch(hex: "nope") == nil)
    }

    @Test func theStandInReaderGivesItsLines() async {
        let reader = StandInScanTextReader(lines: ["#ece9df"])
        #expect(await reader.lines(in: .data(Data(), name: nil)) == ["#ece9df"])
    }
}
