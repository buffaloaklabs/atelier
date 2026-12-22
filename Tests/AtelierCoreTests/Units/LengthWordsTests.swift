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

    /// A model's length counts only when the owner's request holds a number (decision 1203).
    @Test func aRequestHoldsANumberOrNot() {
        for text in [
            "Move the sofa 2 feet left", "make it 8' wide", "Move it six inches", "Move it a foot left",
            "back an inch", "half a foot toward the window", "a couple of inches", "a few feet", "a couple feet",
            "fifteen inches", "Half-inch back", "Move armchair-1 3 inches",
        ] {
            #expect(LengthWords.holdsNumber(text), "\(text)")
        }
        for text in [
            "", "Move the sofa a bit left", "Move the sofa left", "make the dresser wider", "a chair by the window",
            "half the size", "Move armchair-1 closer to the table", "on foot", "a few chairs",
        ] {
            #expect(!LengthWords.holdsNumber(text), "\(text)")
        }
    }
}
