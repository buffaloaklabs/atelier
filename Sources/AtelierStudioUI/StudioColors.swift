#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// How the window is drawn: the color scheme comes from `NSApp.appearance`; the two accessibility settings from the
    /// system unless a launch option forces them (decision 404). SwiftUI's `colorSchemeContrast` and
    /// `accessibilityReduceTransparency` cannot be set, so the studio's views read these instead.
    struct StudioAppearance: Equatable, Sendable {
        var increasedContrast: Bool
        var reduceTransparency: Bool

        /// The system's settings, each turned on when a launch option forces it.
        static func resolve(
            contrast: ColorSchemeContrast, reduceTransparency system: Bool, options: StudioLaunchOptions
        ) -> StudioAppearance {
            StudioAppearance(
                increasedContrast: options.increaseContrast || contrast == .increased,
                reduceTransparency: options.reduceTransparency || system)
        }
    }

    extension EnvironmentValues {
        @Entry var studioAppearance = StudioAppearance(increasedContrast: false, reduceTransparency: false)
    }
    /// The palette and the plan's theme resolved for the window's appearance (decision 406): every color the window
    /// draws, the chrome's from `StudioPalette` and the plan's from `PlanTheme`.
    struct StudioColors {
        let palette: StudioPalette
        let plan: PlanTheme

        static func resolve(colorScheme: ColorScheme, appearance: StudioAppearance) -> StudioColors {
            let dark = colorScheme == .dark
            return StudioColors(
                palette: .palette(dark: dark, increasedContrast: appearance.increasedContrast),
                plan: .blueprint(dark: dark, increasedContrast: appearance.increasedContrast))
        }

        static func color(_ color: PlanTheme.Color) -> Color {
            Color(
                .sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255,
                opacity: color.alpha)
        }

        var toolbar: Color { Self.color(palette.toolbar) }
        var sidebar: Color { Self.color(palette.sidebar) }
        var inspector: Color { Self.color(palette.inspector) }
        var card: Color { Self.color(palette.card) }
        var border: Color { Self.color(palette.border) }
        var text: Color { Self.color(palette.text) }
        var secondaryText: Color { Self.color(palette.secondaryText) }
        var accent: Color { Self.color(palette.accent) }
        var selection: Color { Self.color(palette.selection) }
        var selectionText: Color { Self.color(palette.selectionText) }
        var selectionSecondaryText: Color { Self.color(palette.selectionSecondaryText) }
        var hard: Color { Self.color(palette.hard) }
        var hardOnFill: Color { Self.color(palette.hardOnFill) }
        var soft: Color { Self.color(palette.soft) }
        var done: Color { Self.color(palette.done) }
        var problem: Color { Self.color(palette.problem) }
        var ringPass: Color { Self.color(palette.ringPass) }
        var ringSoft: Color { Self.color(palette.ringSoft) }
        var ringHard: Color { Self.color(palette.ringHard) }
        var ringTrack: Color { Self.color(palette.ringTrack) }
        var badge: Color { Self.color(palette.badge) }
        var scrim: Color { Self.color(palette.scrim) }
        var handleOutline: Color { Self.color(palette.handleOutline) }
        /// The app's tint: `chrome.selection`, never the accent, since SwiftUI draws white on the tint.
        var tint: Color { selection }
    }

    extension EnvironmentValues {
        @Entry var studioColors = StudioColors.resolve(
            colorScheme: .light, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
    }
#endif
