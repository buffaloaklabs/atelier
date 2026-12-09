import Foundation

/// Writes a `PlanScene` as a standalone SVG document: the debug view and the plan in eval reports.
///
/// The output is deterministic: coordinates have at most two decimals, elements keep the scene's order, and one
/// `<style>` block keyed by style class and scoped under `rootClass` carries the scene's theme: light, dark, or light
/// with dark under `prefers-color-scheme`.
public enum SVGPlanWriter {
    public static let fontFamily = "-apple-system, 'Helvetica Neue', Helvetica, Arial, sans-serif"
    /// The blueprint look's font: monospaced, at weight 500 (decision 407).
    public static let monospacedFontFamily = "ui-monospace, 'SF Mono', Menlo, monospace"

    /// The class on the `<svg>` element. Every style rule is scoped under it, so an SVG inlined into an HTML page (the
    /// eval report) styles only itself.
    public static let rootClass = "atelier-plan"

    public static func svg(_ scene: PlanScene) -> String {
        let width = number(scene.bounds.width)
        let height = number(scene.bounds.height)
        var lines: [String] = []
        let font =
            scene.look == .blueprint
            ? "font-family=\"\(monospacedFontFamily)\" font-weight=\"500\"" : "font-family=\"\(fontFamily)\""
        lines.append(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"\(rootClass)\" width=\"\(width)\" "
                + "height=\"\(height)\" viewBox=\"0 0 \(width) \(height)\" \(font)>")
        // Rules only for the classes this plan draws, and text rules only for the classes it writes text in.
        let classes = PlanScene.StyleClass.allCases.filter { styleClass in
            scene.elements.contains { $0.style == styleClass }
        }
        let textClasses = Set(
            scene.elements.compactMap { element -> PlanScene.StyleClass? in
                element.shape.textLines == nil ? nil : element.style
            })
        let halos = PlanScene.HaloSurface.allCases.filter { surface in
            scene.elements.contains { $0.halo == surface }
        }
        lines.append("<style>")
        lines += structureRules()
        switch scene.theme {
        case .automatic:
            lines += colorRules(
                PlanTheme.theme(for: scene.look, dark: false).scalingTextHalo(by: scene.textScale), classes,
                textClasses, halos)
            lines.append("@media (prefers-color-scheme: dark) {")
            lines += colorRules(
                PlanTheme.theme(for: scene.look, dark: true).scalingTextHalo(by: scene.textScale), classes, textClasses,
                halos)
            lines.append("}")
        case .light:
            lines += colorRules(
                PlanTheme.theme(for: scene.look, dark: false).scalingTextHalo(by: scene.textScale), classes,
                textClasses, halos)
        case .dark:
            lines += colorRules(
                PlanTheme.theme(for: scene.look, dark: true).scalingTextHalo(by: scene.textScale), classes, textClasses,
                halos)
        }
        lines.append("</style>")
        lines.append("<rect class=\"background\" x=\"0\" y=\"0\" width=\"\(width)\" height=\"\(height)\"/>")
        for element in scene.elements {
            lines.append(markup(element))
        }
        lines.append("</svg>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Rules that do not depend on the theme: which shapes are filled, and how lines join.
    static func structureRules() -> [String] {
        let root = ".\(rootClass)"
        return [
            "\(root) polyline,\(root) path{fill:none;stroke-linejoin:round}",
            "\(root) polygon,\(root) circle{fill:none;stroke-linejoin:round}",
            "\(root) text{stroke-linejoin:round}",
        ]
    }

    /// One theme's rules: each class's stroke, line width and dashes, the fills of filled classes, and text with a
    /// halo in the background color. The halo lives in `.atelier-plan text.<class>`, which outranks
    /// `.atelier-plan .<class>`, so text keeps its halo width rather than the class's line width.
    static func colorRules(
        _ theme: PlanTheme,
        _ classes: [PlanScene.StyleClass],
        _ textClasses: Set<PlanScene.StyleClass>,
        _ halos: [PlanScene.HaloSurface] = []
    ) -> [String] {
        let root = ".\(rootClass)"
        let background = theme.background.css
        var rules = ["\(root) .background{fill:\(background)}"]
        for styleClass in classes {
            let style = theme.style(styleClass)
            let name = styleClass.rawValue
            var stroke =
                "\(root) .\(name){stroke:\(style.stroke?.css ?? "none");stroke-width:\(number(style.lineWidth))px"
            if !style.dash.isEmpty {
                stroke += ";stroke-dasharray:\(style.dash.map(number).joined(separator: " "))"
            }
            rules.append(stroke + "}")
            if let fill = style.fill {
                rules.append("\(root) polygon.\(name),\(root) circle.\(name){fill:\(fill.css)}")
            }
            if textClasses.contains(styleClass), let text = style.text ?? style.stroke {
                rules.append(
                    "\(root) text.\(name){fill:\(text.css);stroke:\(background);"
                        + "stroke-width:\(number(theme.textHalo))px;stroke-dasharray:none;paint-order:stroke}")
            }
        }
        // A blueprint text's halo takes the surface beneath it. After every class rule, so equal specificity resolves
        // to the halo.
        for surface in halos {
            let halo = theme.halo(on: surface).map(\.css) ?? "none"
            rules.append("\(root) text.on-\(surface.rawValue){stroke:\(halo)}")
        }
        return rules
    }

    static func markup(_ element: PlanScene.Element) -> String {
        var attributes = "class=\"\(element.style.rawValue)"
        if let halo = element.halo { attributes += " on-\(halo.rawValue)" }
        attributes += "\""
        if let subject = element.subject {
            attributes += " data-id=\"\(escaped(subject))\""
        }
        switch element.shape {
        case .polyline(let points):
            return "<polyline \(attributes) points=\"\(pointList(points))\"/>"
        case .polygon(let points):
            return "<polygon \(attributes) points=\"\(pointList(points))\"/>"
        case .circle(let center, let radius):
            return
                "<circle \(attributes) cx=\"\(number(center.x))\" cy=\"\(number(center.y))\" r=\"\(number(radius))\"/>"
        case .arc(let center, let radius, let startDegrees, let sweepDegrees):
            let start = PlanScene.arcPoint(center: center, radius: radius, degrees: startDegrees)
            let end = PlanScene.arcPoint(center: center, radius: radius, degrees: startDegrees + sweepDegrees)
            // A positive sweep turns counterclockwise on the page, which is SVG's sweep flag 0 (y points down).
            let largeArc = abs(sweepDegrees) > 180 ? 1 : 0
            let sweepFlag = sweepDegrees > 0 ? 0 : 1
            let r = number(radius)
            return "<path \(attributes) d=\"M \(number(start.x)) \(number(start.y)) "
                + "A \(r) \(r) 0 \(largeArc) \(sweepFlag) \(number(end.x)) \(number(end.y))\"/>"
        case .text(let lines, let position, let anchor, let fontSize, let bold):
            return textMarkup(attributes, lines, position, anchor, fontSize, bold, turned: false)
        case .verticalText(let lines, let position, let anchor, let fontSize, let bold):
            return textMarkup(attributes, lines, position, anchor, fontSize, bold, turned: true)
        }
    }

    /// A `<text>`, turned a quarter turn counterclockwise about its position when `turned` (decision 408).
    static func textMarkup(
        _ attributes: String, _ lines: [String], _ position: PlanScene.Point, _ anchor: PlanScene.TextAnchor,
        _ fontSize: Double, _ bold: Bool, turned: Bool
    ) -> String {
        do {
            var text = "<text \(attributes) x=\"\(number(position.x))\""
            // One line needs no `<tspan>`: its baseline goes on the `<text>` itself.
            if lines.count == 1 {
                let baseline = PlanScene.baseline(line: 0, of: 1, centerY: position.y, fontSize: fontSize)
                text += " y=\"\(number(baseline))\""
            }
            text += " font-size=\"\(number(fontSize))\""
            if anchor != .start { text += " text-anchor=\"\(anchor.rawValue)\"" }
            if bold { text += " font-weight=\"bold\"" }
            if turned { text += " transform=\"rotate(-90 \(number(position.x)) \(number(position.y)))\"" }
            text += ">"
            if lines.count == 1 {
                return text + escaped(lines[0]) + "</text>"
            }
            for (index, line) in lines.enumerated() {
                let baseline = PlanScene.baseline(
                    line: index, of: lines.count, centerY: position.y, fontSize: fontSize)
                text += "<tspan x=\"\(number(position.x))\" y=\"\(number(baseline))\">\(escaped(line))</tspan>"
            }
            return text + "</text>"
        }
    }

    static func pointList(_ points: [PlanScene.Point]) -> String {
        points.map { "\(number($0.x)),\(number($0.y))" }.joined(separator: " ")
    }

    /// `value` with at most two decimals and no trailing zeros, and never `-0`.
    static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == 0 { return "0" }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    static func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.append(character)
            }
        }
        return result
    }
}
