#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    struct StudioColorsTests {
        private let plain = StudioAppearance(increasedContrast: false, reduceTransparency: false)

        @Test func darkSchemeResolvesTheDarkPalette() {
            let colors = StudioColors.resolve(colorScheme: .dark, appearance: plain)
            #expect(colors.palette.card == PlanTheme.Color(hex: 0x1F2A37))
            #expect(colors.plan.background == PlanTheme.Color(hex: 0x0F2740))
            let light = StudioColors.resolve(colorScheme: .light, appearance: plain)
            #expect(light.palette.card == PlanTheme.Color(hex: 0xFFFFFF))
            #expect(light.plan.background == PlanTheme.Color(hex: 0xE8EEF6))
        }

        @Test func increasedContrastResolvesItsVariants() {
            let strong = StudioColors.resolve(
                colorScheme: .light, appearance: StudioAppearance(increasedContrast: true, reduceTransparency: false))
            #expect(strong.palette == .palette(dark: false, increasedContrast: true))
            #expect(strong.plan.style(.item).lineWidth == 2)
        }

        @Test func theTintIsTheSelectionColor() {
            for scheme in [ColorScheme.light, .dark] {
                let colors = StudioColors.resolve(colorScheme: scheme, appearance: plain)
                #expect(colors.tint == StudioColors.color(colors.palette.selection))
                #expect(colors.tint != StudioColors.color(colors.palette.accent) || scheme == .light)
            }
        }
    }
#endif
