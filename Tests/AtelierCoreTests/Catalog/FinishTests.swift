import Foundation
import Testing

@testable import AtelierCore

/// `LabColor` and `AppliedFinish`: a finish applied to a piece's model, and where its color came from (decision 541).
struct FinishTests {
    @Test func labRoundTripsSRGB() throws {
        let walnut = try #require(LabColor(srgbHex: "5D402B"))
        let back = walnut.srgb
        #expect(abs(back.red * 255 - 0x5D) < 0.5)
        #expect(abs(back.green * 255 - 0x40) < 0.5)
        #expect(abs(back.blue * 255 - 0x2B) < 0.5)
        #expect(abs(LabColor(red: 1, green: 1, blue: 1).l - 100) < 0.01)
        #expect(abs(LabColor(red: 0, green: 0, blue: 0).l) < 0.01)
        #expect(abs(LabColor(red: 0.5, green: 0.5, blue: 0.5).a) < 0.01)
    }

    /// Pure white and channels outside 0 to 1 give a lightness validation accepts (decision 730).
    @Test func whiteAndOutOfRangeChannelsStayInsideTheLightnessRange() throws {
        for color in [
            try #require(LabColor(srgbHex: "FFFFFF")), LabColor(red: 1, green: 1, blue: 1),
            LabColor(red: 1.08, green: 1.02, blue: 1.1), LabColor(red: -0.05, green: 0, blue: 0),
        ] {
            #expect((0...100).contains(color.l))
        }
        #expect(LabColor(red: 1, green: 1, blue: 1).l == 100)
    }

    @Test(arguments: ["", "12345", "GGGGGG", "#5D402B0"])
    func badHexIsRefused(hex: String) {
        #expect(LabColor(srgbHex: hex) == nil)
    }

    /// `Int` reads a sign, and a digit is an ASCII one here: a full-width F is a hex digit to `Character`.
    @Test(arguments: ["+F2EDE", "-12345", "#+F2EDE", "#-12345", "##F2ED", "F2EDE\u{FF26}", "#F2EDE\u{FF26}"])
    func onlySixASCIIHexDigitsMakeAColor(hex: String) {
        #expect(LabColor(srgbHex: hex) == nil)
    }

    @Test func hexMayStartWithAHash() {
        #expect(LabColor(srgbHex: "#5d402b") == LabColor(srgbHex: "5D402B"))
    }

    @Test func appliedFinishSourceEncodesWithAType() throws {
        let finish = AppliedFinish(
            part: .legs, optionValue: "Walnut", color: LabColor(l: 30, a: 9, b: 18), source: .builtIn(name: "walnut"))
        let data = try ContractCoding.encoder.encode(finish)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let source = try #require(object["source"] as? [String: Any])
        #expect(source["type"] as? String == "builtIn")
        #expect(source["name"] as? String == "walnut")
        #expect(object["part"] as? String == "legs")
        for other: AppliedFinish.Source in [
            .swatch(url: "https://www.example.com/s.jpg"), .fabricPhoto(url: "https://www.example.com/p.jpg"),
        ] {
            var copy = finish
            copy.source = other
            let encoded = try ContractCoding.encoder.encode(copy)
            #expect(try ContractCoding.decoder.decode(AppliedFinish.self, from: encoded) == copy)
        }
    }

    @Test func olderEntriesDecodeAndReencodeUnchanged() throws {
        let entry = CatalogEntryTests.sample()
        let data = try ContractCoding.encoder.encode(entry)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("selection") && !text.contains("modelHand"))
        let decoded = try ContractCoding.decoder.decode(CatalogEntry.self, from: data)
        #expect(try ContractCoding.encoder.encode(decoded) == data)
    }
}

extension FinishTests {
    /// `AppliedFinish.check` reads the color through `LabColor.check`, with the paths and words it had (decision 760).
    @Test func appliedFinishMessagesAreUnchanged() {
        let finish = AppliedFinish(
            part: .legs, optionValue: " ", color: LabColor(l: 120, a: .nan, b: .infinity), source: .builtIn(name: "x"))
        var issues = IssueList()
        finish.check(at: "/finishes/0", into: &issues)
        #expect(
            issues.items == [
                ValidationIssue(path: "/finishes/0/optionValue", problem: "is empty"),
                ValidationIssue(path: "/finishes/0/color/l", problem: "is 120.0, not from 0 to 100"),
                ValidationIssue(path: "/finishes/0/color/a", problem: "is not a finite number"),
                ValidationIssue(path: "/finishes/0/color/b", problem: "is not a finite number"),
            ])
    }

    /// D50 to D65 by Bradford (decision 859), against values computed apart from the code, from Lindbloom's
    /// precomputed Bradford D50-to-D65 matrix and the two whites.
    @Test(arguments: [
        ((100.0, 0.0, 0.0), (100.0, 0.0, 0.0)),
        ((50.0, 20.0, -30.0), (50.2515, 22.9107, -29.8159)),
        ((30.0, -40.0, 25.0), (30.0250, -42.4443, 25.6549)),
        ((92.23, -0.10, 4.88), (92.1828, -0.5464, 4.8388)),
    ])
    func adaptingFromD50MatchesLindbloom(d50: (Double, Double, Double), d65: (Double, Double, Double)) {
        let adapted = LabColor(l: d50.0, a: d50.1, b: d50.2).adaptedFromD50
        #expect(abs(adapted.l - d65.0) < 0.001)
        #expect(abs(adapted.a - d65.1) < 0.001)
        #expect(abs(adapted.b - d65.2) < 0.001)
    }

    /// The made-up reading's D50 values, adapted, land within half a unit of its hex's own D65 conversion; read as
    /// D65 they would miss its a* by more than that.
    @Test func aReadingAdaptedLandsNearItsHex() throws {
        let hex = try #require(LabColor(srgbHex: "ece9df"))
        let reading = LabColor(l: 92.23, a: -0.10, b: 4.88)
        let adapted = reading.adaptedFromD50
        let distance = { (x: LabColor) in
            ((x.l - hex.l) * (x.l - hex.l) + (x.a - hex.a) * (x.a - hex.a) + (x.b - hex.b) * (x.b - hex.b))
                .squareRoot()
        }
        #expect(distance(adapted) < 0.5)
        #expect(abs(reading.a - hex.a) > 0.5)
    }
}
