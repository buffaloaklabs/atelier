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
}
