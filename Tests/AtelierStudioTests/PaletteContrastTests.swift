import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The contrast table of the blueprint redesign, held as a test (decision 406): every pair the studio draws reaches
/// its target in light, dark and both under Increase Contrast.
struct PaletteContrastTests {
    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func everyPairMeetsItsTarget(dark: Bool, increasedContrast: Bool) {
        let pairs = StudioPalette.pairs(dark: dark, increasedContrast: increasedContrast)
        #expect(pairs.count > 50)
        for pair in pairs {
            let ratio = pair.foreground.contrast(with: pair.surface)
            #expect(
                ratio >= pair.minimum,
                "\(dark ? "dark" : "light")\(increasedContrast ? ", increased contrast" : ""): \(pair.name) is \(String(format: "%.2f", ratio)), under \(pair.minimum)"
            )
        }
    }

    @Test(arguments: [false, true])
    func thePairsCoverEveryTextAndStrokeToken(dark: Bool) {
        let plan = PlanTheme.blueprint(dark: dark, increasedContrast: false)
        let palette = StudioPalette.palette(dark: dark, increasedContrast: false)
        let foregrounds = StudioPalette.pairs(dark: dark, increasedContrast: false).map(\.foreground)
        let tokens: [(String, PlanTheme.Color?)] = [
            ("label", plan.style(.label).text), ("label2", plan.style(.ceilingFixture).stroke),
            ("dimension text", plan.style(.dimension).text), ("hard", plan.style(.violation).stroke),
            ("hardOnTag", plan.style(.violationTag).text), ("soft", plan.style(.softViolation).stroke),
            ("itemStroke", plan.style(.item).stroke), ("wall", plan.style(.wall).stroke),
            ("select", plan.style(.selection).stroke), ("dim", plan.style(.dimension).stroke),
            ("rugStroke", plan.style(.rug).stroke), ("clearance", plan.style(.clearance).stroke),
            ("walkway", plan.style(.walkway).stroke), ("text", palette.text), ("secondaryText", palette.secondaryText),
            ("accent", palette.accent), ("selectionText", palette.selectionText),
            ("selectionSecondaryText", palette.selectionSecondaryText), ("ringPass", palette.ringPass),
            ("ringSoft", palette.ringSoft), ("ringHard", palette.ringHard),
        ]
        for (name, token) in tokens {
            #expect(token.map(foregrounds.contains) == true, "\(name) is in no pair")
        }
    }

    @Test(arguments: [false, true])
    func statusColorsAreThePlans(dark: Bool) {
        let plan = PlanTheme.blueprint(dark: dark, increasedContrast: false)
        let palette = StudioPalette.palette(dark: dark, increasedContrast: false)
        #expect(palette.hard == plan.style(.violation).stroke)
        #expect(palette.hardOnFill == plan.style(.violationTag).text)
        #expect(palette.soft == plan.style(.softViolation).stroke)
        #expect(palette.done == palette.accent)
        #expect(palette.problem == palette.hard)
        #expect(palette.ringHard == palette.hard)
        #expect(palette.ringPass == palette.accent)
    }

    @Test(arguments: [false, true])
    func whiteOnTheSelectionReadsAndOnTheDarkAccentWouldNot(dark: Bool) {
        let palette = StudioPalette.palette(dark: dark, increasedContrast: false)
        let white = PlanTheme.Color(hex: 0xFFFFFF)
        #expect(white.contrast(with: palette.selection) >= 4.5)
        if dark {
            // Why the tint is not the accent: white on #6CB2FF is 2.22:1.
            #expect(white.contrast(with: palette.accent) < 4.5)
        }
    }

    @Test(arguments: [false, true])
    func increasedContrastChangesOnlySecondaryTextBorderAndTileMarks(dark: Bool) {
        let plain = StudioPalette.palette(dark: dark, increasedContrast: false)
        var strong = StudioPalette.palette(dark: dark, increasedContrast: true)
        #expect(strong.secondaryText != plain.secondaryText)
        #expect(strong.border != plain.border)
        #expect(strong.scrim != plain.scrim)
        strong.secondaryText = plain.secondaryText
        strong.border = plain.border
        // The tile area's scrim and the correction view's handle outline (decision 1190).
        strong.scrim = plain.scrim
        strong.handleOutline = plain.handleOutline
        #expect(strong == plain)
    }

    @Test func theIncreasedContrastValuesAreThePlans() {
        let light = StudioPalette.palette(dark: false, increasedContrast: true)
        let dark = StudioPalette.palette(dark: true, increasedContrast: true)
        #expect(light.secondaryText == PlanTheme.Color(hex: 0x2E4560))
        #expect(dark.secondaryText == PlanTheme.Color(hex: 0xC3D1E0))
        #expect(light.border == PlanTheme.Color(hex: 0x6F86A3))
        #expect(dark.border == PlanTheme.Color(hex: 0x647C98))
    }

    /// The tile area's scrim and the correction view's handle outline (decision 1190): the scrim darker and the
    /// light handle outline dark under Increase Contrast.
    @Test func theTileMarksHaveIncreasedContrastVariants() {
        for dark in [false, true] {
            let plain = StudioPalette.palette(dark: dark, increasedContrast: false)
            let increased = StudioPalette.palette(dark: dark, increasedContrast: true)
            #expect(plain.scrim == PlanTheme.Color(hex: 0x000000, alpha: 0.35))
            #expect(increased.scrim == PlanTheme.Color(hex: 0x000000, alpha: 0.55))
            #expect(plain.handleOutline == PlanTheme.Color(hex: 0xFFFFFF))
        }
        let light = StudioPalette.palette(dark: false, increasedContrast: true)
        let dark = StudioPalette.palette(dark: true, increasedContrast: true)
        #expect(light.handleOutline == PlanTheme.Color(hex: 0x14273D))
        #expect(dark.handleOutline == PlanTheme.Color(hex: 0xFFFFFF))
    }
}
