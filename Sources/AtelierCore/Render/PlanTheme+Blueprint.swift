import Foundation

/// The blueprint look's themes (decision 405): the studio's plans, from the design generator's `TH['P', …]` tables,
/// with the derived tokens the boards leave open. Models and eval reports never see them; they keep `light`.
extension PlanTheme {
    /// The blueprint look in light mode: a pale blue ground, a white item fill and navy ink.
    public static let blueprintLight = blueprint(Palette.light)

    /// The blueprint look in dark mode: a deep blue ground, blue item fills and pale ink.
    public static let blueprintDark = blueprint(Palette.dark)

    /// The blueprint theme for a mode, under Increase Contrast when `increasedContrast`: the dimension lines, door
    /// swings, leaders, rulers and rug outlines take the dimension text's color, the ceiling fixture the label's, item
    /// outlines are heavier, and the grid recedes to 60 % of its alpha.
    public static func blueprint(dark: Bool, increasedContrast: Bool) -> PlanTheme {
        let palette = dark ? Palette.dark : Palette.light
        guard increasedContrast else { return dark ? blueprintDark : blueprintLight }
        var theme = blueprint(palette)
        let ink = palette.dimensionText
        for styleClass in [PlanScene.StyleClass.dimension, .doorSwing, .ruler, .rug] {
            theme.styles[styleClass]?.stroke = ink
        }
        theme.styles[.label]?.stroke = ink
        theme.styles[.label]?.fill = ink
        theme.styles[.ceilingFixture]?.stroke = palette.label
        theme.styles[.item]?.lineWidth = 2
        theme.styles[.raisedItem]?.lineWidth = 1.5
        if let grid = theme.grid {
            theme.grid = Grid(
                dot: grid.dot.withAlpha(grid.dot.alpha * 0.6), plus: grid.plus.withAlpha(grid.plus.alpha * 0.6))
        }
        return theme
    }

    /// The theme a look draws in: the classic `light` or `dark`, which Increase Contrast leaves alone, or the
    /// blueprint theme for the mode.
    public static func theme(for look: PlanOptions.Look, dark: Bool, increasedContrast: Bool = false) -> PlanTheme {
        switch look {
        case .classic: dark ? .dark : .light
        case .blueprint: blueprint(dark: dark, increasedContrast: increasedContrast)
        }
    }

    /// The tokens one mode of the blueprint look is built from.
    struct Palette {
        var ground, floor, wall, dimensionLine, dimensionText, itemFill, itemStroke, label, secondaryLabel: Color
        var rugFill, rugStroke, hard, hardFill, hardOnTag, soft, softFill, selection, selectionFill: Color
        var featureFill, clearance, walkway, gridDot, gridPlus: Color
        var clearanceFillAlpha: Double

        static let light = Palette(
            ground: Color(hex: 0xE8EEF6), floor: Color(hex: 0xF2F6FB), wall: Color(hex: 0x1B3554),
            dimensionLine: Color(hex: 0x5F7FA2), dimensionText: Color(hex: 0x3F5C7D), itemFill: Color(hex: 0xFFFFFF),
            itemStroke: Color(hex: 0x2C4C6E), label: Color(hex: 0x1B3554), secondaryLabel: Color(hex: 0x3F5C7D),
            rugFill: Color(hex: 0xDCE7F5), rugStroke: Color(hex: 0x5F7FA2), hard: Color(hex: 0xC4281B),
            hardFill: Color(hex: 0xC4281B, alpha: 0.14), hardOnTag: Color(hex: 0xFFFFFF), soft: Color(hex: 0x8F5600),
            softFill: Color(hex: 0xD68A00, alpha: 0.22), selection: Color(hex: 0x0B63E5),
            selectionFill: Color(hex: 0xDCE8FC), featureFill: Color(hex: 0xD3DCE8), clearance: Color(hex: 0x1F8A70),
            walkway: Color(hex: 0x0B63E5, alpha: 0.8), gridDot: Color(hex: 0x2463B4, alpha: 0.34),
            gridPlus: Color(hex: 0x2463B4, alpha: 0.60), clearanceFillAlpha: 0.10)

        static let dark = Palette(
            ground: Color(hex: 0x0F2740), floor: Color(hex: 0x133050), wall: Color(hex: 0xD6E6F7),
            dimensionLine: Color(hex: 0x6F93B8), dimensionText: Color(hex: 0xA9C4E0), itemFill: Color(hex: 0x2B5C8F),
            itemStroke: Color(hex: 0xC6DCF4), label: Color(hex: 0xF1F6FC), secondaryLabel: Color(hex: 0xA9C4E0),
            rugFill: Color(hex: 0x1B4470), rugStroke: Color(hex: 0x7FA3C8), hard: Color(hex: 0xFF7A6E),
            hardFill: Color(hex: 0xFF7A6E, alpha: 0.22), hardOnTag: Color(hex: 0x2A0A06), soft: Color(hex: 0xFFC24D),
            softFill: Color(hex: 0xFFC24D, alpha: 0.22), selection: Color(hex: 0xFFFFFF),
            selectionFill: Color(hex: 0x3370B2), featureFill: Color(hex: 0x1E3A5C), clearance: Color(hex: 0x5FD3B0),
            walkway: Color(hex: 0x6CB2FF, alpha: 0.85), gridDot: Color(hex: 0x96C4FF, alpha: 0.32),
            gridPlus: Color(hex: 0x96C4FF, alpha: 0.60), clearanceFillAlpha: 0.12)
    }

    static func blueprint(_ p: Palette) -> PlanTheme {
        PlanTheme(
            background: p.ground,
            styles: [
                .floor: Style(fill: p.floor),
                .closetFloor: closetFloor(ground: p.ground, floor: p.floor),
                .closetWall: closetWall(p.wall),
                .wall: Style(stroke: p.wall, lineWidth: PlanScene.wallThickness),
                .opening: Style(stroke: p.wall, lineWidth: 2.25),
                .doorSwing: Style(stroke: p.dimensionLine, lineWidth: 1, dash: [4, 3]),
                .window: Style(stroke: p.wall, lineWidth: 1.2),
                .feature: Style(stroke: p.wall, lineWidth: 1.5, fill: p.featureFill),
                .featureOverhead: featureOverhead(p.wall),
                .item: Style(stroke: p.itemStroke, lineWidth: 1.5, fill: p.itemFill),
                .raisedItem: Style(
                    stroke: p.itemStroke, lineWidth: 1.2, dash: [5, 3], fill: p.itemFill.withAlpha(0.55)),
                .itemFront: Style(stroke: p.itemStroke, lineWidth: 1, fill: p.itemStroke),
                .rug: Style(stroke: p.rugStroke, lineWidth: 1.25, dash: [5, 4], fill: p.rugFill),
                .label: Style(stroke: p.dimensionLine, lineWidth: 1, fill: p.dimensionLine, text: p.label),
                .dimension: Style(stroke: p.dimensionLine, lineWidth: 1, text: p.dimensionText),
                .clearance: Style(
                    // Opaque: at the board's 0.8 the light stroke is 2.89:1 on the floor (decision 406).
                    stroke: p.clearance, lineWidth: 1, dash: [3, 3],
                    fill: p.clearance.withAlpha(p.clearanceFillAlpha)),
                .walkway: Style(stroke: p.walkway, lineWidth: 3, dash: [7, 5]),
                .violation: Style(stroke: p.hard, lineWidth: 2.5, fill: p.hardFill, text: p.hard),
                .softViolation: Style(stroke: p.soft, lineWidth: 1.5, dash: [5, 3], fill: p.softFill, text: p.soft),
                .axis: Style(
                    stroke: p.secondaryLabel, lineWidth: 1.5, fill: p.secondaryLabel, text: p.secondaryLabel),
                .scaleBar: Style(
                    stroke: p.secondaryLabel, lineWidth: 1, fill: p.secondaryLabel, text: p.secondaryLabel),
                .ruler: Style(stroke: p.dimensionLine, lineWidth: 0.8, text: p.dimensionText),
                .ceilingFixture: Style(stroke: p.secondaryLabel, lineWidth: 1.25),
                .dimensionBreak: Style(fill: p.ground),
                .violationTag: Style(stroke: p.hard, lineWidth: 1.5, fill: p.hard, text: p.hardOnTag),
                .softViolationTag: Style(stroke: p.soft, lineWidth: 1.5, dash: [4, 2.5], fill: p.floor, text: p.soft),
                .selection: Style(stroke: p.selection, lineWidth: 2, fill: p.selectionFill),
            ],
            grid: Grid(dot: p.gridDot, plus: p.gridPlus),
            textHalo: 3.5)
    }
}
