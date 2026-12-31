import Foundation
import Testing

@testable import AtelierCore

/// `ProductDimensions`: a page's dimensions read by Core (decision 432).
struct ProductDimensionsTests {
    @Test func readsMixedFractions() throws {
        for text in ["18 1/8 \"", "18 1/8\"", "18-1/8\"", "18 1/8 in", "18⅛\"", "18 1/8''"] {
            let meters = try #require(ProductDimensions.length(text), "\(text)")
            #expect(abs(meters - 0.460375) < 1e-6, "\(text)")
        }
        #expect(ProductDimensions.length("45,5 cm").map { abs($0 - 0.455) < 1e-9 } == true)
        #expect(ProductDimensions.length("84\"").map { abs($0 - 2.1336) < 1e-9 } == true)
        #expect(ProductDimensions.length("7' 0\"").map { abs($0 - 2.1336) < 1e-9 } == true)
        #expect(ProductDimensions.length("eighteen inches") == nil)
    }

    @Test func readsQuantitativeValues() {
        #expect(ProductDimensions.length(value: 60, unitCode: "CMT") == 0.6)
        #expect(ProductDimensions.length(value: 30, unitCode: "INH").map { abs($0 - 0.762) < 1e-9 } == true)
        #expect(ProductDimensions.length(value: 600, unitCode: "MMT") == 0.6)
        #expect(ProductDimensions.length(value: 2, unitCode: "MTR") == 2)
        #expect(ProductDimensions.length(value: 2, unitCode: "KGM") == nil)
    }

    @Test func assignsByLetterInAnyOrder() throws {
        let wayfair = ProductDimensions.overall("32.3'' H X 65.8'' W X 32.3'' D")
        #expect(abs(try #require(wayfair.width) - 1.67132) < 1e-6)
        #expect(abs(try #require(wayfair.depth) - 0.82042) < 1e-6)
        #expect(abs(try #require(wayfair.height) - 0.82042) < 1e-6)
        let other = ProductDimensions.overall("30\"D x 60\"W x 34\"H")
        #expect(abs(try #require(other.width) - 1.524) < 1e-6)
        #expect(abs(try #require(other.depth) - 0.762) < 1e-6)
        #expect(abs(try #require(other.height) - 0.8636) < 1e-6)
        let words = ProductDimensions.overall("Width: 84 x Depth: 38 x Height: 33 in")
        #expect(abs(try #require(words.width) - 2.1336) < 1e-6)
        #expect(abs(try #require(words.height) - 0.8382) < 1e-6)
        let metric = ProductDimensions.overall("W 200 cm × D 90 cm × H 80 cm")
        #expect(metric.width == 2 && metric.depth == 0.9 && metric.height == 0.8)
    }

    @Test func unletteredRunYieldsNothing() {
        let run = ProductDimensions.overall("84 x 38 x 33 in")
        #expect(run.width == nil && run.depth == nil && run.height == nil)
    }

    /// Feet and inches together are one length in a run too (decision 1612).
    @Test(arguments: [
        "7'6\"W x 3'2\"D x 2'10\"H", "7' 6\" W x 3' 2\" D x 2' 10\" H", "7 ft 6 in W x 3 ft 2 in D x 2 ft 10 in H",
        "W 7'6\" x D 3'2\" x H 2'10\"", "Width: 7'-6\" x Depth: 3'-2\" x Height: 2'-10\"",
    ])
    func feetAndInchesAreOneLengthInARun(_ text: String) throws {
        for found in [ProductDimensions.overall(text), ProductDimensions.described(text)] {
            #expect(abs(try #require(found.width) - 2.286) < 1e-6, "\(text)")
            #expect(abs(try #require(found.depth) - 0.9652) < 1e-6, "\(text)")
            #expect(abs(try #require(found.height) - 0.8636) < 1e-6, "\(text)")
        }
    }

    /// Feet alone, and feet beside another length, are read as before.
    @Test func feetAloneAreStillFeet() throws {
        let feet = ProductDimensions.overall("7'W x 3'D x 30\"H")
        #expect(abs(try #require(feet.width) - 2.1336) < 1e-6)
        #expect(abs(try #require(feet.depth) - 0.9144) < 1e-6)
        #expect(abs(try #require(feet.height) - 0.762) < 1e-6)
        let mixed = ProductDimensions.described("7 ft wide, 38 in deep")
        #expect(abs(try #require(mixed.width) - 2.1336) < 1e-6)
        #expect(abs(try #require(mixed.depth) - 0.9652) < 1e-6)
    }

    /// A comma before three digits groups thousands of millimeters; before meters it is a decimal mark, since no
    /// page gives thousands of those (decision 1612).
    @Test func aThousandsCommaIsNotCut() throws {
        for text in ["1,200 mm W x 800 mm D x 750 mm H", "W 1,200 x D 800 x H 750 mm"] {
            let found = ProductDimensions.overall(text)
            #expect(found.width == 1.2 && found.depth == 0.8 && found.height == 0.75, "\(text)")
        }
        #expect(ProductDimensions.described("1,200 mm wide, 800 mm deep").width == 1.2)
        #expect(ProductDimensions.length("1,250 m") == 1.25)
        #expect(ProductDimensions.length("0,535 m") == 0.535)
        // Ten meters, longer than any product read, not a centimeter.
        #expect(ProductDimensions.length("1,005 cm") == nil)
        #expect(ProductDimensions.length("45,5 cm").map { abs($0 - 0.455) < 1e-9 } == true)
    }

    @Test func refusesOverSixMeters() {
        #expect(ProductDimensions.length("7 m") == nil)
        #expect(ProductDimensions.length("300\"") == nil)
        #expect(ProductDimensions.length(value: 700, unitCode: "CMT") == nil)
        #expect(ProductDimensions.length("0 in") == nil)
    }
}

/// The line forms of decisions 1090 and 1091: one labeled length to a line, and an unlettered plan size.
struct ProductDimensionsLineFormTests {
    @Test func aLabeledLengthIsOneAxisWithItsUnit() {
        #expect(ProductDimensions.labeledLength("Height (in): 28½") == "28.5 in H")
        #expect(ProductDimensions.labeledLength("Width (cm): 210") == "210 cm W")
        #expect(ProductDimensions.labeledLength("Depth: 38\"") == "38 in D")
        #expect(ProductDimensions.labeledLength("38\" D") == "38 in D")
        // A note of what the size was taken with is passed over; the seat's stays the seat's (decision 1611).
        #expect(ProductDimensions.labeledLength("Width (with 2 arms): 30\"") == "30 in W")
        #expect(ProductDimensions.labeledLength("Height (with back cushions) (in): 34") == "34 in H")
        #expect(ProductDimensions.labeledLength("Seat height (with cushion): 18\"") == nil)
        // A part's length, another measure, no unit or a whole run are not one labeled length.
        #expect(ProductDimensions.labeledLength("Seat Height (in): 18") == nil)
        #expect(ProductDimensions.labeledLength("Weight (lbs): 300.5") == nil)
        #expect(ProductDimensions.labeledLength("Height: 28") == nil)
        #expect(ProductDimensions.labeledLength("84\" W x 38\" D") == nil)
    }

    @Test func anUnletteredPairIsReadInThePagesOrder() throws {
        let mat = try #require(ProductDimensions.unletteredPair("24\" x 36\", 1\"D, 6 lbs."))
        #expect(abs(mat.first - 24 * 0.0254) < 1e-9 && abs(mat.second - 36 * 0.0254) < 1e-9)
        let rug = try #require(ProductDimensions.unletteredPair("Size: 5 x 8 ft"))
        #expect(abs(rug.first - 5 * 0.3048) < 1e-9 && abs(rug.second - 8 * 0.3048) < 1e-9)
        let metric = try #require(ProductDimensions.unletteredPair("160 x 230 cm"))
        #expect(abs(metric.second - 2.3) < 1e-9)
    }

    /// A run of two or three unlettered lengths in the page's order, after an optional label (decision 1197).
    @Test func anUnletteredRunOfTwoOrThreeIsRead() throws {
        let three = try #require(ProductDimensions.unletteredRun("Framed: 24 x 36 x 1.5 in"))
        #expect(three.count == 3)
        #expect(abs(three[0] - 24 * 0.0254) < 1e-9 && abs(three[2] - 1.5 * 0.0254) < 1e-9)
        let two = try #require(ProductDimensions.unletteredRun("61 x 91.4 cm"))
        #expect(two.count == 2 && abs(two[1] - 0.914) < 1e-9)
        let mixed = try #require(ProductDimensions.unletteredRun("24\" x 36\" x 1.5\", 4 lbs."))
        #expect(mixed.count == 3)
        #expect(ProductDimensions.unletteredRun("24\"W x 36\"H") == nil)
        #expect(ProductDimensions.unletteredRun("24 x 36 x 2") == nil)
        #expect(ProductDimensions.unletteredRun("24 x 36 x 2 x 4 in") == nil)
        // The pair reader still refuses three.
        #expect(ProductDimensions.unletteredPair("24 x 36 x 1.5 in") == nil)
    }

    @Test func aLetteredTripleOrUnitlessRunIsNoPair() {
        #expect(ProductDimensions.unletteredPair("24\"W x 36\"L") == nil)
        #expect(ProductDimensions.unletteredPair("84 x 38 x 33 in") == nil)
        #expect(ProductDimensions.unletteredPair("24 x 36") == nil)
        #expect(ProductDimensions.unletteredPair("W: 19.69 x H: 21.65") == nil)
    }

    private static func inches(_ text: String) -> [Double?] {
        let found = ProductDimensions.overall(text)
        return [found.width, found.depth, found.height].map { $0.map { (($0 / 0.0254) * 100).rounded() / 100 } }
    }

    /// A number in the words before a length is not the length (decision 2020).
    @Test(
        arguments: [
            ("65-Inch TV Stand: 70\"W x 16\"D x 24\"H", [70, 16, 24]),
            ("3-Seat Sofa: 84\"W x 38\"D x 34\"H", [84, 38, 34]),
            ("6-Drawer: 60\"W x 18\"D x 34\"H", [60, 18, 34]),
            ("Set of 2: 24\"W x 36\"H", [24, nil, 36]),
            ("Set of 2 - 24\"W x 36\"H", [24, nil, 36]),
            ("Size 1 Width: 30\" x Depth: 20\"", [30, 20, nil]),
            ("Width: 84 x Depth: 38 x Height: 33 in", [84, 38, 33]),
        ] as [(String, [Double?])])
    func theLengthIsTheNumberBesideItsLetter(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// One length in two units, or a range, is read by its first number, as before (decision 2020).
    @Test(
        arguments: [
            ("84\" (213 cm) W x 38\" (97 cm) D", [84, 38, nil]), ("40\"W x 28\"-45\"H", [40, nil, 28]),
            ("56.7\"W x 34 / 35.8\"H", [56.7, nil, 34]),
        ] as [(String, [Double?])])
    func twoUnitsAndRangesReadTheirFirstNumber(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// A part's length in the middle of a run is passed over (decision 2020).
    @Test(
        arguments: [
            ("Width: 30\", Seat Height: 18\", Depth: 32\", Height: 34\"", [30, 32, 34]),
            ("30\"W x 32\"D, Seat: 20\"W x 18\"D x 17\"H", [30, 32, nil]),
            ("30\"W x 32\"D x 18\" Seat Height x 34\"H", [30, 32, 34]),
            ("Set of 2 Seat Cushions: 24\"W x 22\"D", [nil, nil, nil]),
        ] as [(String, [Double?])])
    func aPartsLengthInARunIsPassedOver(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// Lengths with no unit take the one their line states for them all, in parentheses or in words (decision 2145).
    @Test(
        arguments: [
            ("Size (in.): 11.8 (width) x 23.6 (Height) x 25.2 (Length)", [11.8, 25.2, 23.6]),
            ("Dimensions (in): 30 W x 20 D x 10 H", [30, 20, 10]),
            ("Dimensions in inches: 84W x 38D x 33H", [84, 38, 33]), ("84W x 38D x 33H (in)", [84, 38, 33]),
            ("Dimensions in inches (W x D x H): 84 x 38 x 33", [84, 38, 33]),
            ("Dimensions (W x D x H) (in): 84 x 38 x 33", [84, 38, 33]),
            ("Size (cm): 25.4 (width) x 50.8 (height)", [10, nil, 20]),
            ("Dimensions in millimeters: 254W x 508D", [10, 20, nil]),
            ("Dimensions (in.): 25.4 cm W x 50.8 cm D", [10, 20, nil]),
        ] as [(String, [Double?])])
    func aUnitStatedForTheLineIsItsLengths(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// Two stated units, or none, say nothing, and what stands before the statement is not measured in it.
    @Test(
        arguments: [
            ("Dimensions (in/cm): 30W x 20D x 10H", [nil, nil, nil]),
            ("Dimensions (in): 30W x 20D (cm): 76W x 50D", [nil, nil, nil]), ("30W x 20D x 10H", [nil, nil, nil]),
            ("Dimensions (W x D x H): 84 x 38 x 33", [nil, nil, nil]),
            ("Max. 60W bulb, Size (in): 12W x 20H", [12, nil, 20]),
            ("Max. 60 W bulb; Size (in): 12 W x 20 H", [12, nil, 20]),
            ("Overall (in): 84W x 38D x 33H, Seat Height (in): 18H", [84, 38, 33]),
        ] as [(String, [Double?])])
    func aStatedUnitGoesNoFurtherThanItsLengths(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// Two lengths with a slash between them are no fraction, and neither is read; a ruler's fraction is, and so is a
    /// length that starts with its point (decision 2145).
    @Test(
        arguments: [
            ("42\"D x 42/60\"W x 30\"H", [nil, 42, 30]), ("12/20\"D x 42\"W x 78\"H", [42, nil, 78]),
            ("3/4\"D x 20 5/8\"W x 2/3\"H", [20.63, 0.75, 0.67]),
            ("5'7\" w | 7'11\" L | .39\" h | 19.8 lbs.", [67, 95, 0.39]), ("30.5\"W x .5\"D", [30.5, 0.5, nil]),
        ] as [(String, [Double?])])
    func twoLengthsAreNoFraction(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }

    /// Lengths beside a pair, an abbreviation, a bulb's watts or a package's note keep their own (decision 2145).
    @Test(
        arguments: [
            ("34/35.8\"H x 20\"W", [20, nil, nil]), ("42/60 1/2\"W x 30\"D", [nil, 30, nil]),
            ("Set of 2 42/60\"W x 30\"D", [nil, 30, nil]), ("Seats 4 (42/60\"W x 36\"D)", [nil, 36, nil]),
            ("W: 42/60\" x D: 30\"", [nil, 30, nil]), ("Approx.30\"W x 20\"D", [30, 20, nil]),
            ("H.30\" x W.24\"", [24, nil, 30]), ("20\"W x.5\"H", [20, nil, 0.5]),
            ("Dimensions (W x D x H) (packaged): 40 x 20 x 8 in", [nil, nil, nil]),
            ("Dimensions (W x D x H) (in inches): 84 x 38 x 33", [84, 38, 33]),
            ("Dimensions (in): 26H x 15D, 9W LED", [nil, 15, 26]),
            ("Dimensions (in): 26H x 15D, 60W bulb", [nil, 15, 26]),
            ("Max 60W bulb. Size (in): 20H x 12D", [nil, 12, 20]), ("30W, 20D, 15H (in), 60W max", [30, 20, 15]),
            ("Size (in): 12 W x 12 D x 18 H, 6 ft cord", [12, 12, 18]),
            ("84\"W x 38\"D, seat height (in): 18", [84, 38, nil]),
            ("Size (in): 20 H x 12 D, 12 W LED, 6 ft cord", [nil, 12, 20]),
            ("Size (in): 12W x 20H, 6 ft cord", [12, nil, 20]), ("Size (in): 26H x 15D, 2 x 60W", [nil, 15, 26]),
            ("24/26/30\"H x 20\"W", [20, nil, nil]), ("30/36/42\"W x 20\"D", [nil, 20, nil]),
            ("W 42/60\" H 30\"", [nil, nil, 30]), ("20 6/8\"W x 30\"D", [20.75, 30, nil]),
            ("30W, 20D, 15H (in), 12 lbs", [30, 20, 15]),
        ] as [(String, [Double?])])
    func whatStandsBesideALengthIsNotIt(_ text: String, _ expected: [Double?]) {
        #expect(Self.inches(text) == expected, "\(text): \(Self.inches(text))")
    }
}
