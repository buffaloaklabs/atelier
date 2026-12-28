import AtelierCore
import AtelierStudio
import SwiftUI

/// How the window is drawn: the color scheme comes from `NSApp.appearance`; the two accessibility settings from the
/// system unless a launch option forces them (decision 404). SwiftUI's `colorSchemeContrast` and
/// `accessibilityReduceTransparency` cannot be set, so the studio's views read these instead.
package struct StudioAppearance: Equatable, Sendable {
    package var increasedContrast: Bool
    package var reduceTransparency: Bool

    package init(increasedContrast: Bool, reduceTransparency: Bool) {
        self.increasedContrast = increasedContrast
        self.reduceTransparency = reduceTransparency
    }
}

#if os(macOS)
    extension StudioAppearance {
        /// The system's settings, each turned on when a launch option forces it.
        static func resolve(
            contrast: ColorSchemeContrast, reduceTransparency system: Bool, options: StudioLaunchOptions
        ) -> StudioAppearance {
            StudioAppearance(
                increasedContrast: options.increaseContrast || contrast == .increased,
                reduceTransparency: options.reduceTransparency || system)
        }
    }
#endif

/// A question or popover a screenshot opens in place of a click: `--ask-removal` and `--show-closets`.
package enum LaunchQuestion: Sendable {
    case removal, closets
}

extension EnvironmentValues {
    @Entry package var studioAppearance = StudioAppearance(increasedContrast: false, reduceTransparency: false)
    /// What the items of the findings shown are called (decision 1887).
    @Entry package var itemNames = PlanItemNames()
    /// What a launch from the command line asks for once its view shows (decision 1819).
    @Entry package var launchQuestion: LaunchQuestion?
}

/// The palette and the plan's theme resolved for the window's appearance (decision 406): every color the window
/// draws, the chrome's from `StudioPalette` and the plan's from `PlanTheme`.
package struct StudioColors {
    let palette: StudioPalette
    let plan: PlanTheme

    package static func resolve(colorScheme: ColorScheme, appearance: StudioAppearance) -> StudioColors {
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

    package var toolbar: Color { Self.color(palette.toolbar) }
    package var sidebar: Color { Self.color(palette.sidebar) }
    package var inspector: Color { Self.color(palette.inspector) }
    package var card: Color { Self.color(palette.card) }
    package var border: Color { Self.color(palette.border) }
    package var text: Color { Self.color(palette.text) }
    package var secondaryText: Color { Self.color(palette.secondaryText) }
    package var accent: Color { Self.color(palette.accent) }
    package var selection: Color { Self.color(palette.selection) }
    package var selectionText: Color { Self.color(palette.selectionText) }
    package var selectionSecondaryText: Color { Self.color(palette.selectionSecondaryText) }
    package var hard: Color { Self.color(palette.hard) }
    package var hardOnFill: Color { Self.color(palette.hardOnFill) }
    package var soft: Color { Self.color(palette.soft) }
    package var done: Color { Self.color(palette.done) }
    package var problem: Color { Self.color(palette.problem) }
    package var ringPass: Color { Self.color(palette.ringPass) }
    package var ringSoft: Color { Self.color(palette.ringSoft) }
    package var ringHard: Color { Self.color(palette.ringHard) }
    package var ringTrack: Color { Self.color(palette.ringTrack) }
    package var badge: Color { Self.color(palette.badge) }
    package var scrim: Color { Self.color(palette.scrim) }
    package var handleOutline: Color { Self.color(palette.handleOutline) }
    /// The app's tint: `chrome.selection`, never the accent, since SwiftUI draws white on the tint.
    package var tint: Color { selection }
}

extension EnvironmentValues {
    @Entry package var studioColors = StudioColors.resolve(
        colorScheme: .light, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
}
