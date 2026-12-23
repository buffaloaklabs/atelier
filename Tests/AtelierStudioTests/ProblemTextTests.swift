import AtelierCore
import Testing

@testable import AtelierStudio

/// Validation's and the importer's words in feet and inches (decision 1456).
struct ProblemTextTests {
    @Test func metersBecomeFeetAndInches() {
        #expect(
            ProblemText.inFeet("reaches into closet 'closet-1' by more than 0.02 m")
                == "reaches into closet 'closet-1' by more than \(Length.feetAndInches(0.02))")
        #expect(
            ProblemText.inFeet("is 1.93 m, below the top of opening 'door-6' (2.03 m); a closet's")
                == "is \(Length.feetAndInches(1.93)), below the top of opening 'door-6' "
                + "(\(Length.feetAndInches(2.03))); a closet's")
        #expect(ProblemText.inFeet("wall-2 made up, 3 more") == "wall-2 made up, 3 more")
    }

    @Test(arguments: [
        ("6 m", "19′ 8″"), ("moved -0.3 m.", "moved −1′ 0″."),
        ("a 3.05 m gap 1.22 m along", "a 10′ 0″ gap 4′ 0″ along"),
    ])
    func aLengthReadsWhereverItStands(text: String, expected: String) {
        #expect(ProblemText.inFeet(text) == expected)
    }

    /// No length: an area, another unit, no space, an ID's number, a number in parts, or no number.
    @Test(arguments: [
        "", " m", "covers 2.5 m²", "is 3 mm off", "is 3m wide", "wall-2 m", "wall2 m", "1.2.3 m", "1,200 m", "2-3 m",
        "1e-05 m", "at (1.20, 3.40)", "ends in 4", "ends in 4 ", "a dot. m",
    ])
    func everythingElseIsUnchanged(text: String) {
        #expect(ProblemText.inFeet(text) == text)
    }
}
