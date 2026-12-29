import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("CatalogReader")
struct CatalogReaderTests {
    static let header =
        #"{"type":"header","formatVersion":1,"source":"example-furniture","termsVersion":"2026-12-01","complete":true,"terms":{"mayStoreProducts":true,"mayKeepPhotos":false,"mayKeepModels":false,"mayShowInApp":true,"refreshDays":7,"automatedAccess":"feed"}}"#

    static func product(
        _ id: String, source: String = "example-furniture", extra: String = "", width: String = "84 in"
    ) -> String {
        #"{"type":"product","source":"\#(source)","itemID":"\#(id)","name":"Example Sofa \#(id)","pageURL":"https://shop.example.com/p/\#(id)","dimensions":{"width":"\#(width)","depth":"37 in"}\#(extra)}"#
    }

    static func file(_ lines: [String]) -> Data { Data((lines.joined(separator: "\n") + "\n").utf8) }

    static func read(_ lines: [String]) -> CatalogReadResult {
        CatalogReader.read(file(lines), expectedSource: "example-furniture")
    }

    @Test func readsTheExampleFile() {
        let result = Self.read([
            Self.header, Self.product("EX-1"), Self.product("EX-2"),
            #"{"type":"delete","source":"example-furniture","itemID":"EX-0"}"#,
        ])
        #expect(result.problems.isEmpty)
        #expect(result.header?.source == "example-furniture")
        #expect(result.header?.terms.refreshDays == 7)
        #expect(result.products.map(\.itemID) == ["EX-1", "EX-2"])
        #expect(result.products.first?.dimensions?.width == "84 in")
        #expect(result.deletes == ["EX-0"])
    }

    @Test func oneBadLineCostsOneLine() {
        let result = Self.read([
            Self.header,
            Self.product("EX-1"),
            #"{"type":"product", broken"#,
            Self.product("EX-2", width: "84"),
            Self.product("EX-3", extra: #","colour":"red""#),
            Self.product("EX-4"),
        ])
        #expect(result.products.map(\.itemID) == ["EX-1", "EX-4"])
        #expect(result.problems.count == 3)
        #expect(result.problems[0].hasPrefix("Line 3:"))
        #expect(result.problems[1].hasPrefix("Line 4:"))
        #expect(result.problems[2].hasPrefix("Line 5:"))
        #expect(result.problems[2].contains("colour"))
    }

    /// A file a program or an earlier build wrote is read with a name of one line (decision 1980).
    @Test func aNamesControlCharactersAreDropped() throws {
        let line = Self.product("EX-1", extra: #","maker":"Example\u009b2J Co""#)
            .replacingOccurrences(of: "Example Sofa EX-1", with: #"Example\u001b[1A Sofa\n9. Another"#)
        let result = Self.read([Self.header, line])
        let product = try #require(result.products.first)
        #expect(product.name == "Example [1A Sofa 9. Another" && product.maker == "Example 2J Co")
    }

    @Test func aNewerFormatVersionReadsNothing() {
        let newer = Self.header.replacingOccurrences(of: "\"formatVersion\":1", with: "\"formatVersion\":2")
        let result = Self.read([newer, Self.product("EX-1")])
        #expect(result.header == nil)
        #expect(result.products.isEmpty)
        #expect(result.problems.count == 1)
        #expect(result.problems[0].contains("2"))
    }

    @Test func sourceIsForcedToTheExpectedOne() {
        let result = Self.read([Self.header, Self.product("EX-1", source: "other")])
        #expect(result.products.first?.source == "example-furniture")
        #expect(result.problems.count == 1)
        #expect(result.problems[0].contains("other"))
    }

    @Test func anOversizedLineIsSkipped() {
        let padding = String(repeating: "x", count: CatalogReader.maximumLineBytes + 1)
        let result = Self.read([
            Self.header, Self.product("EX-1", extra: #","description":"\#(padding)""#), Self.product("EX-2"),
        ])
        #expect(result.products.map(\.itemID) == ["EX-2"])
        #expect(result.problems.count == 1)
        #expect(result.problems[0].hasPrefix("Line 2:"))
    }

    @Test func aMissingHeaderReadsNothing() {
        let result = Self.read([Self.product("EX-1"), Self.header])
        #expect(result.header == nil)
        #expect(result.products.isEmpty)
        #expect(result.problems.count == 1)
    }

    @Test func duplicateItemIDsKeepTheFirst() {
        let first = Self.product("EX-1")
        let second = first.replacingOccurrences(of: "Example Sofa EX-1", with: "Example Sofa Again")
        let result = Self.read([Self.header, first, second])
        #expect(result.products.map(\.name) == ["Example Sofa EX-1"])
        #expect(result.problems.count == 1)
    }

    @Test func blankLinesCarriageReturnsAndABOMAreTolerated() {
        var text = "\u{FEFF}" + Self.header + "\r\n\r\n" + Self.product("EX-1") + "\r\n"
        text += "   \n"
        let result = CatalogReader.read(Data(text.utf8), expectedSource: "example-furniture")
        #expect(result.problems.isEmpty)
        #expect(result.products.count == 1)
    }
}
