import Testing

@testable import AtelierDesigner

struct ConventionsTests {
    @Test func promptTextStatesTheFrameInPlanTerms() {
        let text = Conventions.promptText
        for phrase in ["+x points right", "+z points down the page", "counterclockwise", "yaw 0", "meters"] {
            #expect(text.contains(phrase), "missing \(phrase)")
        }
    }
}
