import Testing

@testable import AtelierCore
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

    /// A rule's ID reads as its name; one that is a plain word, part of a longer word or no rule's stays.
    @Test(arguments: [
        ("doorSwingClear fails, and", "“Door swing clear” fails, and"),
        ("breaks doorSwingClear, noOverlap; made", "breaks “Door swing clear”, “No overlapping items”; made"),
        ("clears containment for sofa-1", "clears containment for sofa-1"),
        ("made-up doorSwingClearly madeUpRule", "made-up doorSwingClearly madeUpRule"),
    ])
    func aRuleIsCalledByItsName(text: String, expected: String) {
        #expect(ProblemText.namingRules(text) == expected)
    }

    /// A length that rounds to 0 is not said to be 0 (decision 1547).
    @Test(arguments: [
        ("moved the bottom 0.004 m to the floor", "moved the bottom under ½″ to the floor"),
        ("0.0063 m", "under ½″"), ("-0.002 m", "under ½″"), ("0.0064 m", "0′ ½″"), ("0.000 m", "0′ 0″"),
    ])
    func aLengthTooShortToReadIsNotZero(text: String, expected: String) {
        #expect(ProblemText.inFeet(text) == expected)
    }

    /// The capture's own warnings, as the import view shows them: the end a length is measured from is named as the
    /// field beside it names it (decision 1546).
    @Test func aWarningNamesAWallsEndsAsTheFieldsDo() throws {
        let corners = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)]
        let walls = corners.indices.map {
            Wall(id: "wall-\($0 + 1)", start: corners[$0], end: corners[($0 + 1) % 4], height: 2.4)
        }
        func warnings(_ kind: Opening.Kind, x: Double, z: Double, width: Double, normal: Vec2) -> [String] {
            let observation = OpeningObservation(
                kind: kind, center: Point3(x: x, y: 1, z: z), width: width, height: 2, normal: normal,
                sourceID: "made-up")
            return OpeningProjector.project([observation], onto: walls).log.filter { $0.level == .warning }
                .map(\.message)
        }
        let along = Vec2(x: 0, z: 1)
        // `wall-2` runs along +x at z = 4, so someone inside facing it has its start on their right.
        let start = try #require(warnings(.window, x: 0.3, z: 4, width: 1, normal: along).first)
        #expect(start.hasPrefix("overhung the start of wall-2 by "))
        #expect(
            ProblemText.warning(start)
                == "overhung the right end of wall-2 by 0′ 8″; clipped. \(DoorText.wallSide)")
        let end = try #require(warnings(.window, x: 4.7, z: 4, width: 1, normal: along).first)
        #expect(ProblemText.warning(end).hasPrefix("overhung the left end of wall-2 by "))
        // A leaf standing open, square to `wall-2`.
        let leaf = try #require(warnings(.door, x: 2, z: 3.6, width: 0.8, normal: Vec2(x: 1, z: 0)).first)
        #expect(leaf.contains("from the wall's start"))
        let shown = ProblemText.warning(leaf)
        #expect(shown.contains("from the wall's right end, ") && shown.hasSuffix(DoorText.wallSide))
        #expect(!shown.contains("wall's start"))
        #expect(shown.contains("nearer the wall's right end and") || shown.contains("nearer the wall's left end and"))
    }

    @Test func theOtherWordsForAnEndAreReadToo() throws {
        // The warning as the capture writes it, which ends in a command-line option.
        let wall = Wall(id: "wall-2", start: Vec2(x: 0, z: 4), end: Vec2(x: 5, z: 4), height: 2.4)
        let gap = (from: Vec2(x: 1, z: 4), to: Vec2(x: 1.9, z: 4))
        let passage = try #require(CaptureAssembly.possiblePassages([gap], walls: [wall], openings: []).log.first)
        #expect(passage.message.hasSuffix("--passage wall-2:1.000:0.900"))
        #expect(
            ProblemText.warning(passage.message)
                == "possible passage: a gap between wall planes 3′ 3½″ from its right end, 2′ 11½″ wide was closed as "
                + "wall. \(DoorText.wallSide)")
        #expect(
            ProblemText.warning("the doorway would run past the wall's end, so it runs the other way")
                == "the doorway would run past the wall's left end, so it runs the other way. \(DoorText.wallSide)")
        // Neither end is meant, so none is named.
        for text in [
            "runs past the wall's end either way from the hinge", "Runs 1′ past the end of its wall; left out.",
        ] {
            #expect(ProblemText.warning(text) == text)
        }
    }
}
