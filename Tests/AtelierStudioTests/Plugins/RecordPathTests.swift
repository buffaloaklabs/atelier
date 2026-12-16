import Foundation
import Testing

@testable import AtelierStudio

@Suite("RecordPath and RecordTree")
struct RecordPathTests {
    static func json(_ text: String) throws -> RecordTree { try RecordTree.json(Data(text.utf8)) }
    static func xml(_ text: String) throws -> RecordTree { try RecordTree.xml(Data(text.utf8)) }
    static func read(_ path: String, _ tree: RecordTree) throws -> [String] {
        try RecordPath(path).strings(in: tree)
    }

    @Test func pathsParseToSteps() throws {
        #expect(try RecordPath("a.b[0].c[*]").steps == [.name("a"), .name("b"), .index(0), .name("c"), .all])
        #expect(try RecordPath("item.@id").steps == [.name("item"), .attribute("id")])
        #expect(try RecordPath("[*]").steps == [.all])
        #expect(try RecordPath("").steps.isEmpty)
        #expect(try RecordPath("g:price").steps == [.name("g:price")])
    }

    @Test func badPathsAreRefused() {
        let bad = [
            "a..b", "a.", ".a", "a[", "a[x]", "a[*]x", "@id.name", "a.@", "a[0]@b", "a b", "a{b}",
            String(repeating: "a", count: 201), (0..<13).map { "n\($0)" }.joined(separator: "."),
        ]
        for text in bad {
            #expect(throws: RecordPath.Problem.self, "\(text.prefix(30))") { _ = try RecordPath(text) }
        }
    }

    @Test func jsonReadsNamesIndexesAndEveryElement() throws {
        let tree = try Self.json(
            """
            {"data": {"items": [{"id": 1, "tags": ["a", "b"], "price": 12.5, "ok": true, "gone": null},
                                 {"id": 2, "tags": "solo"}]}}
            """)
        #expect(try Self.read("data.items[*].id", tree) == ["1", "2"])
        #expect(try Self.read("data.items[1].id", tree) == ["2"])
        #expect(try Self.read("data.items[*].tags[*]", tree) == ["a", "b", "solo"])
        #expect(try Self.read("data.items.price", tree) == ["12.5"])
        #expect(try Self.read("data.items[0].ok", tree) == ["true"])
        #expect(try Self.read("data.items[0].gone", tree) == [])
        #expect(try Self.read("data.items[5].id", tree) == [])
        #expect(try Self.read("data.nothing", tree) == [])
        #expect(try RecordPath("data.items[*]").nodes(in: tree).count == 2)
    }

    @Test func aSingleValueReadsLikeAnArray() throws {
        let tree = try Self.json(#"{"a": {"b": "x"}}"#)
        #expect(try Self.read("a[*].b[*]", tree) == ["x"])
        #expect(try Self.read("a[0].b[0]", tree) == ["x"])
        #expect(try Self.read("a[1].b", tree) == [])
    }

    @Test func xmlRepeatedAndSingleChildrenReadTheSame() throws {
        let tree = try Self.xml(
            """
            <catalog><product id="A1"><name>Sofa</name><images><image>1.jpg</image><image>2.jpg</image></images></product>
            <product id="A2"><name>Chair</name><images><image>3.jpg</image></images></product></catalog>
            """)
        #expect(try Self.read("catalog.product[*].name", tree) == ["Sofa", "Chair"])
        #expect(try Self.read("catalog.product[*].@id", tree) == ["A1", "A2"])
        #expect(try Self.read("catalog.product[*].images.image[*]", tree) == ["1.jpg", "2.jpg", "3.jpg"])
        #expect(try Self.read("catalog.product[1].images.image", tree) == ["3.jpg"])
    }

    @Test func xmlTextBesideAttributesIsHashText() throws {
        let tree = try Self.xml(#"<r><price currency="USD">12.00</price><g:size>big</g:size><e/></r>"#)
        #expect(try Self.read("r.price", tree) == ["12.00"])
        #expect(try Self.read("r.price.@currency", tree) == ["USD"])
        #expect(try Self.read("r.g:size", tree) == ["big"])
        #expect(try Self.read("r.e", tree) == [""])
        let cdata = try Self.xml("<r><d><![CDATA[a < b]]></d></r>")
        #expect(try Self.read("r.d", cdata) == ["a < b"])
    }

    @Test func aDocumentTypeOrEntityIsRefused() {
        let bomb = """
            <?xml version="1.0"?><!DOCTYPE r [<!ENTITY a "aaaaaaaaaa"><!ENTITY b "&a;&a;&a;&a;">]><r>&b;</r>
            """
        let external = #"<?xml version="1.0"?><!DOCTYPE r [<!ENTITY x SYSTEM "file:///etc/passwd">]><r>&x;</r>"#
        for text in [bomb, external, "<!doctype r><r/>", "<r><!ENTITY a 'b'></r>"] {
            #expect(throws: RecordTree.Problem.self, "\(text.prefix(40))") { _ = try Self.xml(text) }
        }
    }

    @Test func malformedAndTooDeepDocumentsAreRefused() {
        #expect(throws: RecordTree.Problem.self) { _ = try Self.xml("<a><b></a>") }
        #expect(throws: RecordTree.Problem.self) { _ = try Self.xml("not xml") }
        #expect(throws: RecordTree.Problem.self) { _ = try Self.json("{not json") }
        let deepXML = String(repeating: "<a>", count: 80) + String(repeating: "</a>", count: 80)
        #expect(throws: RecordTree.Problem.self) { _ = try Self.xml(deepXML) }
        let deepJSON = String(repeating: "[", count: 80) + String(repeating: "]", count: 80)
        #expect(throws: RecordTree.Problem.self) { _ = try Self.json(deepJSON) }
    }

    @Test func aNonUTF8DocumentIsRefusedWhateverItDeclares() {
        let bomb = #"<?xml version="1.0"?><!DOCTYPE r [<!ENTITY a "aaaaaaaa">]><r>&a;&a;&a;</r>"#
        func utf16(_ text: String, littleEndian: Bool, bom: Bool) -> Data {
            var data = Data(bom ? (littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF]) : [])
            for unit in text.utf16 {
                let bytes = [UInt8(unit >> 8), UInt8(unit & 0xFF)]
                data.append(contentsOf: littleEndian ? bytes.reversed() : bytes)
            }
            return data
        }
        let cases: [Data] = [
            utf16(bomb, littleEndian: true, bom: true), utf16(bomb, littleEndian: false, bom: true),
            utf16(bomb, littleEndian: true, bom: false), utf16(bomb, littleEndian: false, bom: false),
            utf16("<r><a>1</a></r>", littleEndian: true, bom: true),
            Data(#"<?xml version="1.0" encoding="UTF-16"?><r/>"#.utf8),
            Data(#"<?xml version='1.0' encoding='ISO-8859-1'?><r/>"#.utf8),
            Data([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x3C]),
        ]
        for data in cases {
            #expect(throws: RecordTree.Problem.self, "\(data.prefix(12).map { $0 })") { _ = try RecordTree.xml(data) }
        }
        #expect(throws: Never.self) {
            _ = try RecordTree.xml(Data(#"<?xml version="1.0" encoding="UTF-8"?><r/>"#.utf8))
        }
        #expect(throws: Never.self) {
            _ = try RecordTree.xml(Data(#"<?xml version="1.0" encoding="us-ascii"?><r/>"#.utf8))
        }
        #expect(throws: Never.self) { _ = try RecordTree.xml(Data([0xEF, 0xBB, 0xBF] + Array("<r>é</r>".utf8))) }
    }

    @Test func aHundredThousandSiblingsReadInLinearTime() throws {
        let text = "<r>" + String(repeating: "<i>x</i>", count: 100_000) + "</r>"
        let clock = ContinuousClock()
        var tree: RecordTree?
        let elapsed = try clock.measure { tree = try Self.xml(text) }
        #expect(elapsed < .seconds(5), "\(elapsed)")
        #expect(try Self.read("r.i", try #require(tree)).count == 100_000)
    }
}
