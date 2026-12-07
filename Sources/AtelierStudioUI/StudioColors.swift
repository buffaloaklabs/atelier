#if os(macOS)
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
#endif
