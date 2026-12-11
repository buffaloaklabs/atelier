import AtelierCore
import Testing

@testable import AtelierStudio

/// The built-in leg finishes and how a page's words name one (decision 542).
struct BuiltInFinishTests {
    @Test(arguments: [
        ("Walnut", "walnut"), ("White Oak", "white oak"), ("Natural oak legs", "oak"), ("Black Ash", "black ash"),
        ("Matte Black", "black metal"), ("black", "black metal"), ("Brushed brass", "brass"), ("WHITE", "white"),
    ])
    func longestWordsWin(text: String, name: String) {
        #expect(BuiltInFinish.match(text)?.name == name)
    }

    @Test(arguments: ["Made-Up Snow", "Teak-ish", "Oaken", "blackened", ""])
    func unknownFinishIsNotMatched(text: String) {
        #expect(BuiltInFinish.match(text) == nil)
    }

    @Test func everyFinishHasAColorInRange() {
        for finish in BuiltInFinish.all {
            #expect((0...100).contains(finish.color.l), "\(finish.name)")
        }
        #expect(BuiltInFinish.all.filter(\.isPlainColor).map(\.name) == ["white"])
    }
}
