import Foundation
import Testing

@testable import AtelierCore

/// A field mapping's `template` (decision 1100): placeholders, literal braces, and values encoded as a path segment.
@Suite("FieldTemplate")
struct FieldTemplateTests {
    @Test func aTemplateReadsItsPlaceholdersAndLiteralBraces() throws {
        let template = try FieldTemplate("https://shop.example.com/{{x}}/products/{handle}?v={variants[0].sku}")
        #expect(
            template.parts == [
                .literal("https://shop.example.com/{x}/products/"), .placeholder("handle"), .literal("?v="),
                .placeholder("variants[0].sku"),
            ])
        #expect(template.placeholders == ["handle", "variants[0].sku"])
        #expect(template.literalPrefix == "https://shop.example.com/{x}/products/")
    }

    @Test func unbalancedBracesAndEmptyPlaceholdersAreRefused() {
        for text in ["https://a.example.com/{handle", "https://a.example.com/}", "https://a.example.com/{a{b}}"] {
            #expect(throws: FieldTemplate.ParseError.unbalanced, "\(text)") { try FieldTemplate(text) }
        }
        #expect(throws: FieldTemplate.ParseError.emptyPlaceholder) { try FieldTemplate("https://a.example.com/{}") }
    }

    @Test func eachValueIsEncodedAsAPathSegment() throws {
        let template = try FieldTemplate("https://shop.example.com/products/{handle}")
        let values = [
            "oak-sofa": "oak-sofa", "a/b?c#d": "a%2Fb%3Fc%23d", "x@evil.example.com": "x%40evil.example.com",
            "50% off": "50%25%20off", "café": "caf%C3%A9", "a.b_c~d": "a.b_c~d",
        ]
        for (value, encoded) in values {
            #expect(template.filled { _ in value } == "https://shop.example.com/products/\(encoded)", "\(value)")
        }
    }

    @Test func aMissingValueOrADotSegmentFillsNothing() throws {
        let template = try FieldTemplate("https://shop.example.com/{a}/{b}")
        #expect(template.filled { $0 == "a" ? "x" : nil } == nil)
        #expect(template.filled { _ in ".." } == nil)
        #expect(template.filled { _ in "." } == nil)
        #expect(template.filled { $0 } == "https://shop.example.com/a/b")
    }
}
