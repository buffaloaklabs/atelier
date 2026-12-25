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
        ("a couple of inches", 0.0508),
        ("a couple feet", 0.6096),
        ("6¼ inches", 0.15875),
        ("8 ¾ inches", 0.22225),
    ])
    func spelledLengthsAreRead(text: String, meters: Double) throws {
        let parsed = try #require(LengthWords.parse(text), "\(text)")
        #expect(abs(parsed - meters) < 1e-9, "\(text)")
    }

    /// A step says how much more; a size does not take these (decision 1203).
    @Test(arguments: [
        ("another foot", 0.3048),
        ("a foot more", 0.3048),
        ("another 3 inches", 0.0762),
        ("another two feet", 0.6096),
        ("3 more inches", 0.0762),
        ("one more foot", 0.3048),
        ("another half a foot", 0.1524),
        ("another couple of inches", 0.0508),
        ("a couple more inches", 0.0508),
        ("six inches further", 0.1524),
        ("Another foot.", 0.3048),
        ("two feet", 0.6096),
        ("a full foot", 0.3048),
        ("2ft more", 0.6096),
    ])
    func aStepReadsHowMuchMore(text: String, meters: Double) throws {
        let parsed = try #require(LengthWords.parseStep(text), "\(text)")
        #expect(abs(parsed - meters) < 1e-9, "\(text)")
    }

    @Test(arguments: ["another", "another one", "more", "a few more inches", "another way", ""])
    func aStepWithNoLengthIsNone(text: String) {
        #expect(LengthWords.parseStep(text) == nil, "\(text)")
    }

    @Test(arguments: ["another foot", "3 more inches"])
    func aSizeDoesNotReadHowMuchMore(text: String) {
        #expect(LengthWords.parse(text) == nil, "\(text)")
    }

    @Test(arguments: [
        "a few inches", "a few more inches", "a few feet", "a bit more", "A little more.", "a little further",
        "slightly more", "several inches", "more", "a little bit farther",
    ])
    func moreOfAVagueAmountIsVague(text: String) {
        #expect(LengthWords.isVague(text), "\(text)")
        #expect(LengthWords.parseStep(text) == nil, "\(text)")
    }

    @Test func aRequestSaysAVagueAmountOrNot() {
        for text in ["Move the sofa a bit left", "a few more inches", "Slightly to the right, please", "a little more"]
        {
            #expect(LengthWords.saysVagueAmount(text), "\(text)")
        }
        for text in ["Move the sofa left", "do the same", "a foot", "the little table"] {
            #expect(!LengthWords.saysVagueAmount(text), "\(text)")
        }
    }

    /// A length, not only a number, stands in the words.
    @Test func aRequestStatesALengthOrNot() {
        for text in [
            "Move the sofa 2 feet left", "make it 8' wide", "another foot", "3 more inches", "a couple of inches",
            "2ft left", "10cm", "a full foot", "a half-inch back", "8½ inches", "half a foot", "one foot", "2.5 m back",
        ] {
            #expect(LengthWords.statesLength(text), "\(text)")
        }
        for text in [
            "", "Move armchair-1 in front of the sofa", "a few inches", "the left one", "under $300",
            "Move armchair-2 a bit", "the 2 chairs", #"Move "armchair 2" left"#,
        ] {
            #expect(!LengthWords.statesLength(text), "\(text)")
        }
    }

    @Test(arguments: [
        ("Make the dresser a foot wider", "a foot", true), ("6 inches narrower", "6 inches", true),
        ("another foot", "a foot", true), ("3 more inches deep", "3 inches", true), ("2' taller", "2'", true),
        ("2ft wider", "2ft", true), ("6in wider", "6in", true),
        ("Make the dresser wider by a foot", "a foot", true),
        ("Make the dresser 5 feet wide", "5 feet", false), ("make it longer, 8 feet", "8 feet", false),
        ("wider", "8 feet", false), ("a foot wide", "a foot", false),
        ("Make another rug 8 feet wide", "8 feet", false), ("Make the rug 8 feet by 5 feet", "5 feet", false),
        ("Make the rug 8 feet wide and move the sofa another foot left", "8 feet", false),
        ("Make it 6 inches narrower and 8 feet long", "6 inches", true),
        ("Take 6 inches off the width", "6 inches", true), ("Increase the width by 6 inches", "6 inches", true),
        ("Increase the width to 6 feet", "6 feet", false),
    ])
    func aRequestAddsToASizeOrNot(request: String, length: String, adds: Bool) {
        #expect(LengthWords.addsToASize(request, length: length) == adds, "\(request)")
    }

    @Test(arguments: [
        ("Make the dresser 6 inches narrower", SizeChange(width: -0.1524)),
        ("6 inches wider", SizeChange(width: 0.1524)), ("a foot taller", SizeChange(height: 0.3048)),
        ("Make it wider by a foot", SizeChange(width: 0.3048)),
        ("another 3 inches deeper", SizeChange(depth: 0.0762)), ("3 more inches deep", SizeChange(depth: 0.0762)),
        ("6 inches narrower and 3 inches deeper", SizeChange(width: -0.1524, depth: 0.0762)),
        ("one foot and six inches wider", SizeChange(width: 0.4572)),
        ("Take 6 inches off the width", SizeChange(width: -0.1524)),
        ("Add 2 inches to the height", SizeChange(height: 0.0508)),
        ("Reduce the depth by 2 inches", SizeChange(depth: -0.0508)), ("2\" lower", SizeChange(height: -0.0508)),
        ("6in shallower", SizeChange(depth: -0.1524)), ("Widen it by a couple of inches", SizeChange(width: 0.0508)),
        ("Make the 6-foot sofa 6 inches narrower", SizeChange(width: -0.1524)),
        ("Make dresser-1 6 inches narrower, then move the sofa 2 feet left", SizeChange(width: -0.1524)),
        ("The armchair is 6 inches too wide", SizeChange(width: -0.1524)),
        ("6 inches narrower than now", SizeChange(width: -0.1524)),
        ("Make it 6 inches narrower but keep the depth", SizeChange(width: -0.1524)),
        ("Make it 6 in. narrower", SizeChange(width: -0.1524)), ("6 inches or so narrower", SizeChange(width: -0.1524)),
        ("about 6 inches narrower", SizeChange(width: -0.1524)), ("wider by about 6 inches", SizeChange(width: 0.1524)),
        ("a foot and a half narrower", SizeChange(width: -0.4572)), ("1 1/2 feet wider", SizeChange(width: 0.4572)),
        ("Add 6 inches of width to the sofa", SizeChange(width: 0.1524)),
        ("Bring the sofa's width down by 6 inches", SizeChange(width: -0.1524)),
        ("Make the sofa 6-inch narrower", SizeChange(width: -0.1524)),
        ("Make the sofa 6-inches narrower", SizeChange(width: -0.1524)),
        ("Make the tall bookcase 6 inches narrower", SizeChange(width: -0.1524)),
        ("Make the wide dresser 6 inches lower", SizeChange(height: -0.1524)),
        ("Widen the narrow table by 3 inches", SizeChange(width: 0.0762)),
        ("Make the 8 foot sofa 6 inches wider", SizeChange(width: 0.1524)),
    ])
    func aSizeChangeIsRead(request: String, change: SizeChange) throws {
        let read = try #require(LengthWords.sizeChange(in: request), "\(request)")
        for side in [\SizeChange.width, \.depth, \.height] {
            switch (read[keyPath: side], change[keyPath: side]) {
            case (nil, nil): break
            case (let a?, let b?): #expect(abs(a - b) < 1e-9, "\(request)")
            default: Issue.record("\(request): \(read)")
            }
        }
    }

    /// No side, two sides or two directions for one length, or no change at all.
    @Test(arguments: [
        "another foot", "6 inches longer", "6 inches shorter", "6 inches bigger", "narrower", "5 feet wide",
        "6 inches narrower and 2 inches narrower", "6 inches wider or taller", "",
        "6 inches narrower and a foot longer", "Add 6 inches to the width and depth",
        "Make the sofa 6 inches wider than the rug",
        "Make the sofa narrower than the rug by 6 inches", "Make the sofa wider by 6 inches than the rug",
        "Make the sofa 6 inches less wide than the rug", "3 inches lower than the sofa",
        "Make the rug a foot wider on all sides", "Add 6 inches to the sofa",
        "Make the sofa wider and deeper by 6 inches", "6 inches wider on each side", "6 inches wider on both sides",
        "6 to 8 inches narrower", "6 or 8 inches narrower", "6-8 inches narrower", "between 6 and 8 inches narrower",
        "6 inches slimmer", "Lower the coffee table 2 inches",
    ])
    func aSizeChangeCoreCannotTellIsNone(request: String) {
        #expect(LengthWords.sizeChange(in: request) == nil, "\(request)")
    }

    /// Every one says how much a side changes, though Core cannot always tell which side: none is the size itself.
    @Test(arguments: [
        "6 in. narrower", "6 inches or so narrower", "a foot and a half narrower", "Add 6 inches of width to the sofa",
        "Make the sofa's width 6 inches less", "6 inches slimmer", "Trim the desk's depth 3 inches",
        "Lower the coffee table 2 inches", "Bring the sofa's width down by 6 inches", "6 inches wider on each side",
    ])
    func aChangeIsNeverTheSizeItself(request: String) {
        #expect(LengthWords.addsToASize(request), "\(request)")
    }

    @Test(arguments: [
        ("about 2 feet", 0.6096), ("a foot and a half", 0.4572), ("two and a half feet", 0.762),
        ("1 1/2 feet", 0.4572), ("roughly 6 inches", 0.1524), ("18”", 0.4572),
        ("1/2 inch", 0.0127), ("two feet or so", 0.6096), ("6 in.", 0.1524),
    ])
    func aLengthAsPeopleSayItIsRead(text: String, meters: Double) throws {
        let read = try #require(LengthWords.parse(text), "\(text)")
        #expect(abs(read - meters) < 1e-9, "\(text): \(read)")
    }

    /// A move's length is not the size's, whatever stands beside it.
    @Test(arguments: [
        "Make it smaller and move it to 2 feet from the wall", "Make it smaller and move it up to 2 feet left",
        "Move the lamp to 2 feet from the tall bookcase and make the sofa smaller",
        "Move the lamp 2 feet from the lower shelf and make the sofa smaller",
    ])
    func aMoveKeepsItsLengthBesideASize(request: String) {
        #expect(LengthWords.statesLength(LengthWords.withoutSizeClauses(request)), "\(request)")
    }

    @Test func aSizeWithALimitIsTheSize() {
        for text in ["no more than 7 feet wide", "less than 7 feet wide"] {
            #expect(!LengthWords.addsToASize(text) && LengthWords.statesASizeItself(text), "\(text)")
        }
    }

    @Test func aHyphenatedStepIsRead() throws {
        #expect(abs(try #require(LengthWords.parseStep("6-inch")) - 0.1524) < 1e-9)
    }

    /// Only a request that is about the last one repeats it.
    @Test(arguments: [
        "Move the sofa toward the wall. Do it gently", "Make the sofa face the window again and move it left",
    ])
    func againAboutSomethingElseIsNotTheSame(request: String) {
        #expect(!LengthWords.asksForTheSame(request), "\(request)")
    }

    @Test func aTadIsVague() {
        for text in ["a tad", "a tiny bit", "a hair"] {
            #expect(LengthWords.isVague(text) && LengthWords.saysVagueAmount("Move it \(text) left"), "\(text)")
        }
    }

    /// A length that describes an item is not how far it moves.
    @Test func anItemsOwnSizeIsLeftOut() {
        for text in [
            "Move the 6-foot sofa left", "Do the same to the six-foot sofa", "Move the 8 foot sofa left",
            "Move the 8' sofa left",
            "Move the 8-foot-wide sofa left",
        ] {
            #expect(!LengthWords.statesLength(LengthWords.withoutItemSizes(text)), "\(text)")
        }
        for text in [
            "Half-inch back", "a 2-foot nudge", "Make it 6-inch narrower", "Move this 1 foot over",
            "Make this 2 ft wide", "Move the 6-foot sofa 2 feet left",
            "2 feet left",
        ] {
            #expect(LengthWords.statesLength(LengthWords.withoutItemSizes(text)), "\(text)")
        }
    }

    @Test func aRequestNamesAnEditOrOnlyAnswers() {
        for text in ["Move the lamp left", "please nudge it", "Make the sofa smaller"] {
            #expect(LengthWords.namesAnEdit(text), "\(text)")
        }
        for text in ["armchair-2", "the left one", "2ft", "a bit", "the lamp by the window"] {
            #expect(!LengthWords.namesAnEdit(text), "\(text)")
        }
    }

    @Test func aRequestAsksForTheSameAgainOrNot() {
        for text in [
            "Do the same to armchair-1", "do the same", "And the same for the chair", "Same again", "again", "Ditto",
            "the same distance with the lamp", "Move the armchair just as far", "Do that again",
            "Same as before", "Same.", "same move for the lamp", "the same way", "one more time",
            "do that to the armchair too",
        ] {
            #expect(LengthWords.asksForTheSame(text), "\(text)")
        }
        for text in [
            "Move it to the same wall as the sofa", "Move it as far left as possible", "Move the sofa left",
            "at the same distance from the wall as the sofa", "against the wall", "the same side of the room",
        ] {
            #expect(!LengthWords.asksForTheSame(text), "\(text)")
        }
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
            "back an inch", "half a foot toward the window", "a couple of inches", "a couple feet", "another foot",
            "another couple of inches", "one more foot",
            "fifteen inches", "Half-inch back", "Move armchair-1 3 inches",
        ] {
            #expect(LengthWords.holdsNumber(text), "\(text)")
        }
        for text in [
            "", "Move the sofa a bit left", "Move the sofa left", "make the dresser wider", "a chair by the window",
            "half the size", "Move armchair-1 closer to the table", "on foot", "a few chairs", "a few feet",
            "a few more inches", "Move the round one left", "another way",
        ] {
            #expect(!LengthWords.holdsNumber(text), "\(text)")
        }
    }
}
