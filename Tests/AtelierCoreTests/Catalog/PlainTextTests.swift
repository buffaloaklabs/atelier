import Testing

@testable import AtelierCore

/// Text from outside made safe to print (decision 1980).
struct PlainTextTests {
    @Test func oneLineHoldsNoControlCharacter() {
        #expect(PlainText.oneLine("Example  Sofa, 84\"") == "Example  Sofa, 84\"")
        #expect(PlainText.oneLine("Example \r\n\t Sofa") == "Example Sofa")
        #expect(PlainText.oneLine("\u{1B}[2KExample\u{7F}\u{9B}Sofa\u{2028}") == "[2KExample Sofa")
        #expect(PlainText.oneLine("\u{1B}\u{07}").isEmpty)
        #expect(PlainText.oneLine("👩‍🎨 Sofa\nCo") == "👩‍🎨 Sofa Co")
    }

    @Test func aTerminalIsGivenLinesAndTabsAlone() {
        #expect(PlainText.forTerminal("a\tb\nc") == "a\tb\nc")
        #expect(PlainText.forTerminal("a\u{1B}[1Ab\r\nc\u{9B}d") == "a [1Ab \nc d")
    }
}
