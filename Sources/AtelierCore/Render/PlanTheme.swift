import Foundation

/// The colors and line styles of each `PlanScene.StyleClass`. The SVG writer emits both themes; the rasterizer draws
/// with `light` only, so the picture a model sees never depends on a viewer's appearance setting. Public, read-only,
/// so a native view draws the renderer's own styles (decision 254).
public struct PlanTheme: Sendable {
    /// An sRGB color: 0–255 channels and an alpha from 0 to 1.
    public struct Color: Sendable, Equatable {
        public internal(set) var red: Int
        public internal(set) var green: Int
        public internal(set) var blue: Int
        public internal(set) var alpha: Double = 1

        init(_ hex: Int, alpha: Double = 1) {
            self.red = (hex >> 16) & 0xFF
            self.green = (hex >> 8) & 0xFF
            self.blue = hex & 0xFF
            self.alpha = alpha
        }

        var css: String {
            alpha >= 1
                ? String(format: "#%02x%02x%02x", red, green, blue)
                : String(format: "rgba(%d,%d,%d,%.2f)", red, green, blue, alpha)
        }
    }

    /// How one style class is drawn, in scene units.
    public struct Style: Sendable {
        public internal(set) var stroke: Color?
        public internal(set) var lineWidth: Double = 1
        public internal(set) var dash: [Double] = []
        /// The fill of polygons and circles; lines are never filled.
        public internal(set) var fill: Color?
        /// The color of text drawn in this style.
        public internal(set) var text: Color?
    }

    public internal(set) var background: Color
    var styles: [PlanScene.StyleClass: Style]

    public func style(_ styleClass: PlanScene.StyleClass) -> Style {
        styles[styleClass] ?? Style()
    }

    /// Width of the background-colored halo drawn behind text so it reads over lines.
    public static let haloWidth = 3.0

    public static let light = PlanTheme(
        background: Color(0xFFFFFF),
        styles: [
            .floor: Style(fill: Color(0xF6F3EC)),
            .wall: Style(stroke: Color(0x1C1C1C), lineWidth: 6),
            .opening: Style(stroke: Color(0x1C1C1C), lineWidth: 2),
            .doorSwing: Style(stroke: Color(0x5F6670), lineWidth: 1, dash: [4, 3]),
            .window: Style(stroke: Color(0x1F6FB2), lineWidth: 1.5),
            .feature: Style(stroke: Color(0x6B5B45), lineWidth: 1.5, fill: Color(0xD8CFBF)),
            .item: Style(stroke: Color(0x2F3B4A), lineWidth: 1.5, fill: Color(0xE4ECF4)),
            .raisedItem: Style(
                stroke: Color(0x2F3B4A), lineWidth: 1.2, dash: [5, 3], fill: Color(0xC9D6E3, alpha: 0.55)),
            .itemFront: Style(stroke: Color(0x2F3B4A), lineWidth: 3, fill: Color(0x2F3B4A)),
            .rug: Style(stroke: Color(0xB39B74), lineWidth: 1, dash: [2, 2], fill: Color(0xEFE2CB)),
            .label: Style(stroke: Color(0x4A5563), lineWidth: 0.8, fill: Color(0x4A5563), text: Color(0x111827)),
            .dimension: Style(stroke: Color(0x7A828C), lineWidth: 0.8, text: Color(0x4A5563)),
            .clearance: Style(
                stroke: Color(0x2E8B57, alpha: 0.8), lineWidth: 1, dash: [3, 3], fill: Color(0x2E8B57, alpha: 0.10)),
            .walkway: Style(stroke: Color(0x1F6FD1, alpha: 0.8), lineWidth: 3, dash: [7, 5]),
            .violation: Style(
                stroke: Color(0xD62828), lineWidth: 3, fill: Color(0xD62828, alpha: 0.24), text: Color(0xB91C1C)),
            .softViolation: Style(
                stroke: Color(0xD97706), lineWidth: 1.5, dash: [5, 3], fill: Color(0xF59E0B, alpha: 0.14),
                text: Color(0x92400E)),
            .axis: Style(stroke: Color(0x333A44), lineWidth: 1.5, fill: Color(0x333A44), text: Color(0x333A44)),
            .scaleBar: Style(stroke: Color(0x333A44), lineWidth: 1, fill: Color(0x333A44), text: Color(0x333A44)),
            .ruler: Style(stroke: Color(0xA3AAB4), lineWidth: 0.8, text: Color(0x7D8590)),
        ])

    public static let dark = PlanTheme(
        background: Color(0x15181D),
        styles: [
            .floor: Style(fill: Color(0x21262E)),
            .wall: Style(stroke: Color(0xE8EAED), lineWidth: 6),
            .opening: Style(stroke: Color(0xE8EAED), lineWidth: 2),
            .doorSwing: Style(stroke: Color(0x9AA3AE), lineWidth: 1, dash: [4, 3]),
            .window: Style(stroke: Color(0x6CB4F0), lineWidth: 1.5),
            .feature: Style(stroke: Color(0xC2B294), lineWidth: 1.5, fill: Color(0x4A4336)),
            .item: Style(stroke: Color(0xC5D0DC), lineWidth: 1.5, fill: Color(0x2C3746)),
            .raisedItem: Style(
                stroke: Color(0xC5D0DC), lineWidth: 1.2, dash: [5, 3], fill: Color(0x3A4A5E, alpha: 0.55)),
            .itemFront: Style(stroke: Color(0xC5D0DC), lineWidth: 3, fill: Color(0xC5D0DC)),
            .rug: Style(stroke: Color(0x9C8763), lineWidth: 1, dash: [2, 2], fill: Color(0x3B3326)),
            .label: Style(stroke: Color(0xAAB3BF), lineWidth: 0.8, fill: Color(0xAAB3BF), text: Color(0xF1F3F5)),
            .dimension: Style(stroke: Color(0x8A939E), lineWidth: 0.8, text: Color(0xC0C7CF)),
            .clearance: Style(
                stroke: Color(0x5FC98E, alpha: 0.8), lineWidth: 1, dash: [3, 3], fill: Color(0x5FC98E, alpha: 0.12)),
            .walkway: Style(stroke: Color(0x6AB0F7, alpha: 0.85), lineWidth: 3, dash: [7, 5]),
            .violation: Style(
                stroke: Color(0xFF5A5A), lineWidth: 3, fill: Color(0xFF5A5A, alpha: 0.27), text: Color(0xFF7B7B)),
            .softViolation: Style(
                stroke: Color(0xF5A524), lineWidth: 1.5, dash: [5, 3], fill: Color(0xF5A524, alpha: 0.16),
                text: Color(0xFBBF24)),
            .axis: Style(stroke: Color(0xD5DAE0), lineWidth: 1.5, fill: Color(0xD5DAE0), text: Color(0xD5DAE0)),
            .scaleBar: Style(stroke: Color(0xD5DAE0), lineWidth: 1, fill: Color(0xD5DAE0), text: Color(0xD5DAE0)),
            .ruler: Style(stroke: Color(0x5E6772), lineWidth: 0.8, text: Color(0x939CA7)),
        ])
}
