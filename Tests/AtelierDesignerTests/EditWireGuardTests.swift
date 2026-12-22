import Foundation
import Testing

@testable import AtelierDesigner

/// The parser's wire holds no number: lengths reach Core as the owner's words (decision 1203).
struct EditWireGuardTests {
    private static let wireFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/AtelierDesigner/Wire/EditRequestWire.swift")

    @Test func theWireHoldsNoNumber() throws {
        let source = try String(contentsOf: Self.wireFile, encoding: .utf8)
        let code = Self.strippingComments(source)
        #expect(code.contains("struct EditWire"))
        for word in ["Double", "Float", "Int", "UInt", "Decimal", "CGFloat"] {
            let pattern = try Regex("\\b\(word)\\b")
            #expect(code.firstMatch(of: pattern) == nil, "EditRequestWire.swift names \(word)")
        }
    }

    @Test func everyFieldIsText() {
        let wire = EditWire(
            type: "move", itemID: "a", direction: "left", targetID: "b", distance: "c", turn: "half", resize: "size",
            width: "d", depth: "e", height: "f", sizeWords: ["g"], priceCeiling: "h", otherWords: ["i"], kind: "j",
            zoneID: "k", pieceID: "l", profileID: "m", purpose: "n", scope: "item", scopeID: "o")
        let children = Array(Mirror(reflecting: wire).children)
        #expect(children.count == 20)
        for child in children {
            let value = child.value
            let isText = value is String || value is String? || value is [String]?
            #expect(isText, "\(child.label ?? "?") is \(type(of: value))")
        }
        let request = EditRequestWire(edits: [wire], question: "p")
        for child in Mirror(reflecting: request).children {
            #expect(child.value is [EditWire] || child.value is String?, "\(child.label ?? "?")")
        }
    }

    /// The source with `//` line comments and `/* */` block comments removed, string literals kept.
    static func strippingComments(_ source: String) -> String {
        var result = ""
        var index = source.startIndex
        var inString = false
        while index < source.endIndex {
            let rest = source[index...]
            if !inString, rest.hasPrefix("//") {
                index = rest.firstIndex(of: "\n") ?? source.endIndex
                continue
            }
            if !inString, rest.hasPrefix("/*"), let end = rest.range(of: "*/") {
                index = end.upperBound
                continue
            }
            let character = source[index]
            if character == "\"" { inString.toggle() }
            result.append(character)
            index = source.index(after: index)
        }
        return result
    }
}
