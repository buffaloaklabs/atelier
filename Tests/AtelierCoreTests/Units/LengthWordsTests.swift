import AtelierCore
import Testing

struct LengthWordsTests {
    @Test(arguments: [
        ("six inches", 0.1524),
        ("a foot", 0.3048),
        ("half a meter", 0.5),
        ("2 feet", 0.6096),
        ("8 in.", 0.2032),
        ("an inch", 0.0254),
        ("Twelve inches", 0.3048),
        ("two feet six inches", 0.762),
        ("50 centimeters", 0.5),
        ("3'", 0.9144),
    ])
    func spelledLengthsAreRead(text: String, meters: Double) throws {
        let parsed = try #require(LengthWords.parse(text), "\(text)")
        #expect(abs(parsed - meters) < 1e-9, "\(text)")
    }

    @Test func vagueAmountsMeanTheDefaultStep() {
        for text in ["a bit", "a little", "slightly", "a touch", "a smidge", "A bit.", "  a little bit "] {
            #expect(LengthWords.isVague(text), "\(text)")
            #expect(LengthWords.parse(text) == nil, "\(text)")
        }
        for text in ["a foot", "six inches", "far", ""] {
            #expect(!LengthWords.isVague(text), "\(text)")
        }
    }

    @Test func nonsenseIsNotALength() {
        for text in [
            "towards", "13 bananas", "a", "half", "", "six", "thirteen inches", "a bit", "fifty centimeters",
            "eight-inch",
        ] {
            #expect(LengthWords.parse(text) == nil, "\(text)")
        }
    }
}
