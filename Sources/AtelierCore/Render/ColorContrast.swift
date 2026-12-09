import Foundation

/// WCAG 2 contrast on the plan's colors (decision 406), so a test can hold every token pair the studio draws to its
/// target. An alpha color is composited over its surface first, as the screen shows it.
extension PlanTheme.Color {
    /// This color over an opaque `surface`, as the screen shows it; each channel rounded to the nearest step.
    public func composited(over surface: PlanTheme.Color) -> PlanTheme.Color {
        func mix(_ top: Int, _ bottom: Int) -> Int {
            Int((Double(top) * alpha + Double(bottom) * (1 - alpha)).rounded())
        }
        return PlanTheme.Color(
            hex: mix(red, surface.red) << 16 | mix(green, surface.green) << 8 | mix(blue, surface.blue))
    }

    /// WCAG 2 relative luminance of the color's sRGB channels (alpha ignored; composite first).
    public var relativeLuminance: Double {
        func linear(_ channel: Int) -> Double {
            let value = Double(channel) / 255
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2 contrast ratio, from 1 to 21, with this color composited over `surface` first.
    public func contrast(with surface: PlanTheme.Color) -> Double {
        let foreground = composited(over: surface).relativeLuminance
        let background = surface.relativeLuminance
        return (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
    }
}
