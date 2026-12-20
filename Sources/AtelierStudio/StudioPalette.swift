import AtelierCore
import Foundation

/// The chrome's and the score ring's tokens (decision 406), light and dark, with Increase Contrast. Plan colors live
/// in `PlanTheme`; `hard`, `hardOnFill` and `soft` are read from the blueprint theme, so the two tables cannot drift,
/// and the import mode's `done` and `problem` are the accent and `hard`, a stated mapping rather than new hues.
public struct StudioPalette: Sendable, Equatable {
    public var toolbar, sidebar, inspector, card, border: PlanTheme.Color
    public var text, secondaryText, accent: PlanTheme.Color
    /// The app's tint: prominent buttons, checked toggles, a selected segment, the selected sidebar row. Never the
    /// accent, whose dark value carries white at 2.22:1.
    public var selection, selectionText, selectionSecondaryText: PlanTheme.Color
    public var hard, hardOnFill, soft, done, problem: PlanTheme.Color
    public var ringPass, ringSoft, ringHard, ringTrack: PlanTheme.Color
    /// The unselected gap badge's capsule: `chrome.border`'s plain value in every mode, since Increase Contrast's
    /// darker outline would carry the badge's text at under 4.5:1.
    public var badge: PlanTheme.Color
    /// Over a swatch outside the repeat's box, in the tile area and the correction view (decision 1190): black at
    /// 35%, 55% under Increase Contrast, so the box stands out more.
    public var scrim: PlanTheme.Color
    /// The outline of the correction view's corner handles, drawn on the accent over the swatch: white, and the
    /// darkest text under Increase Contrast in light, where a light swatch would wash white out.
    public var handleOutline: PlanTheme.Color

    public static func palette(dark: Bool, increasedContrast: Bool) -> StudioPalette {
        let plan = PlanTheme.blueprint(dark: dark, increasedContrast: increasedContrast)
        let hard = plan.style(.violation).stroke!
        let accent = PlanTheme.Color(hex: dark ? 0x6CB2FF : 0x0B63E5)
        return StudioPalette(
            toolbar: PlanTheme.Color(hex: dark ? 0x17202B : 0xF6F8FB),
            sidebar: PlanTheme.Color(hex: dark ? 0x121A24 : 0xEBF0F6),
            inspector: PlanTheme.Color(hex: dark ? 0x17202B : 0xF6F8FB),
            card: PlanTheme.Color(hex: dark ? 0x1F2A37 : 0xFFFFFF),
            border: PlanTheme.Color(
                hex: increasedContrast ? (dark ? 0x647C98 : 0x6F86A3) : (dark ? 0x2C3A4A : 0xD3DCE8)),
            text: PlanTheme.Color(hex: dark ? 0xE8EEF5 : 0x14273D),
            secondaryText: PlanTheme.Color(
                hex: increasedContrast ? (dark ? 0xC3D1E0 : 0x2E4560) : (dark ? 0x9DAEC2 : 0x4C617A)),
            accent: accent,
            selection: PlanTheme.Color(hex: dark ? 0x1F5FB8 : 0x0B63E5),
            selectionText: PlanTheme.Color(hex: 0xFFFFFF),
            selectionSecondaryText: PlanTheme.Color(hex: dark ? 0xD6E6FA : 0xE3EEFF),
            hard: hard,
            hardOnFill: plan.style(.violationTag).text!,
            soft: plan.style(.softViolation).stroke!,
            done: accent,
            problem: hard,
            ringPass: accent,
            ringSoft: PlanTheme.Color(hex: dark ? 0xFFC24D : 0xB86E00),
            ringHard: hard,
            ringTrack: PlanTheme.Color(hex: dark ? 0x2C3A4A : 0xD3DCE8),
            badge: PlanTheme.Color(hex: dark ? 0x2C3A4A : 0xD3DCE8),
            scrim: PlanTheme.Color(hex: 0x000000, alpha: increasedContrast ? 0.55 : 0.35),
            handleOutline: PlanTheme.Color(hex: increasedContrast && !dark ? 0x14273D : 0xFFFFFF))
    }

    /// A pair the contrast test checks: what is drawn, what it is drawn on, and the ratio it must reach.
    public struct Pair: Sendable {
        public var name: String
        public var foreground: PlanTheme.Color
        public var surface: PlanTheme.Color
        public var minimum: Double
    }

    /// Text reaches 4.5:1 on its surface, strokes and marks 3:1; under Increase Contrast, secondary text 7:1 and card
    /// outlines 3:1 (decision 406).
    public static let textMinimum = 4.5
    public static let markMinimum = 3.0
    public static let increasedSecondaryTextMinimum = 7.0

    /// Every pair of the plan's contrast table, the plan's colors from `PlanTheme.blueprint(dark:increasedContrast:)`
    /// and the chrome's from `palette(dark:increasedContrast:)`.
    public static func pairs(dark: Bool, increasedContrast: Bool) -> [Pair] {
        let plan = PlanTheme.blueprint(dark: dark, increasedContrast: increasedContrast)
        let palette = palette(dark: dark, increasedContrast: increasedContrast)
        func color(_ styleClass: PlanScene.StyleClass, _ part: KeyPath<PlanTheme.Style, PlanTheme.Color?>)
            -> PlanTheme.Color
        {
            plan.style(styleClass)[keyPath: part]!
        }
        let label = color(.label, \.text)
        let secondaryLabel = color(.axis, \.text)
        let dimensionText = color(.dimension, \.text)
        let ground = plan.background
        let floor = color(.floor, \.fill)
        let itemFill = color(.item, \.fill)
        let rugFill = color(.rug, \.fill)
        let featureFill = color(.feature, \.fill)
        let selectionFill = color(.selection, \.fill)
        let hard = color(.violation, \.stroke)
        let soft = color(.softViolation, \.stroke)
        let hardOverItem = color(.violation, \.fill).composited(over: itemFill)
        let softOverItem = color(.softViolation, \.fill).composited(over: itemFill)
        var pairs: [Pair] = []
        func add(
            _ name: String, _ foreground: PlanTheme.Color, on surfaces: [(String, PlanTheme.Color)], _ minimum: Double
        ) {
            for (surfaceName, surface) in surfaces {
                pairs.append(
                    Pair(name: "\(name) on \(surfaceName)", foreground: foreground, surface: surface, minimum: minimum))
            }
        }
        let text = textMinimum
        let mark = markMinimum
        // The plan.
        add(
            "plan.label", label,
            on: [
                ("plan.item.fill", itemFill), ("plan.selection.fill", selectionFill), ("plan.floor", floor),
                ("plan.ground", ground), ("plan.rug.fill", rugFill), ("plan.feature.fill", featureFill),
                ("plan.failure.hard.fill over the item", hardOverItem),
                ("plan.failure.soft.fill over the item", softOverItem),
            ], text)
        add(
            "plan.label.secondary", secondaryLabel,
            on: [("plan.rug.fill", rugFill), ("plan.floor", floor), ("plan.ground", ground)], text)
        add("plan.dimension.text", dimensionText, on: [("plan.ground", ground), ("plan.floor", floor)], text)
        add("plan.failure.hard.onTag", color(.violationTag, \.text), on: [("plan.failure.hard", hard)], text)
        add(
            "plan.failure.soft (the soft tag's text)", color(.softViolationTag, \.text),
            on: [("plan.floor", color(.softViolationTag, \.fill))], text)
        add("plan.failure.hard", hard, on: [("plan.floor", floor), ("plan.ground", ground)], text)
        add(
            "plan.item.stroke", color(.item, \.stroke), on: [("plan.item.fill", itemFill), ("plan.floor", floor)], mark)
        add(
            "plan.wall", color(.wall, \.stroke),
            on: [("plan.ground", ground), ("plan.floor", floor), ("plan.feature.fill", featureFill)], mark)
        add(
            "plan.selection", color(.selection, \.stroke),
            on: [("plan.floor", floor), ("plan.selection.fill", selectionFill)], mark)
        add(
            "plan.dimension.line", color(.dimension, \.stroke), on: [("plan.ground", ground), ("plan.floor", floor)],
            mark)
        add("plan.rug.stroke", color(.rug, \.stroke), on: [("plan.floor", floor), ("plan.rug.fill", rugFill)], mark)
        add("plan.clearance", color(.clearance, \.stroke), on: [("plan.floor", floor)], mark)
        add("plan.walkway", color(.walkway, \.stroke), on: [("plan.floor", floor)], mark)
        add(
            "the ceiling fixture's stroke", color(.ceilingFixture, \.stroke),
            on: [
                ("plan.item.fill", itemFill), ("plan.rug.fill", rugFill), ("plan.floor", floor),
            ], mark)
        add("a failing item's outline", color(.violation, \.stroke), on: [("plan.floor", floor)], mark)
        // The import mode's marks on the plan and labels on a card.
        add("status.done (a mark)", palette.done, on: [("plan.floor", floor)], mark)
        add("status.soft (a mark)", palette.soft, on: [("plan.floor", floor)], mark)
        add("status.problem (a mark)", palette.problem, on: [("plan.floor", floor)], mark)
        add("status.done (a label)", palette.done, on: [("chrome.card", palette.card)], text)
        add("status.soft (a label)", palette.soft, on: [("chrome.card", palette.card)], text)
        add("status.problem (a label)", palette.problem, on: [("chrome.card", palette.card)], text)
        // The chrome.
        add(
            "chrome.selection.text (on the tint)", palette.selectionText, on: [("chrome.selection", palette.selection)],
            text)
        add(
            "chrome.selection.secondary (the selected row's badge and symbols)", palette.selectionSecondaryText,
            on: [("chrome.selection", palette.selection)], text)
        add(
            "chrome.text.secondary", palette.secondaryText,
            on: [
                ("chrome.toolbar", palette.toolbar), ("chrome.sidebar", palette.sidebar), ("chrome.card", palette.card),
                ("chrome.inspector", palette.inspector),
            ], increasedContrast ? increasedSecondaryTextMinimum : text)
        add("chrome.text.secondary (the gap badge)", palette.secondaryText, on: [("chrome.badge", palette.badge)], text)
        add(
            "chrome.text", palette.text,
            on: [
                ("chrome.sidebar", palette.sidebar), ("chrome.card", palette.card), ("chrome.toolbar", palette.toolbar),
            ], text)
        add(
            "chrome.accent", palette.accent,
            on: [
                ("chrome.card", palette.card), ("chrome.inspector", palette.inspector),
                ("chrome.sidebar", palette.sidebar),
            ], text)
        add("status.hard", palette.hard, on: [("chrome.card", palette.card)], text)
        add("status.soft", palette.soft, on: [("chrome.card", palette.card)], text)
        add("status.hard.onFill (the INVALID badge)", palette.hardOnFill, on: [("status.hard", palette.hard)], text)
        add("ring.pass", palette.ringPass, on: [("chrome.card", palette.card)], mark)
        add("ring.soft", palette.ringSoft, on: [("chrome.card", palette.card)], mark)
        add("ring.hard", palette.ringHard, on: [("chrome.card", palette.card)], mark)
        if increasedContrast {
            add(
                "chrome.border (a card's outline)", palette.border,
                on: [
                    ("chrome.card", palette.card), ("chrome.inspector", palette.inspector),
                    ("chrome.sidebar", palette.sidebar),
                ], mark)
        }
        return pairs
    }
}
