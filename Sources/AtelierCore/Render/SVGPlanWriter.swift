import Foundation

/// Writes a `PlanScene` as a standalone SVG document: the debug view and the plan in eval reports.
///
/// The output is deterministic: coordinates have at most two decimals, elements keep the scene's order, and one
/// `<style>` block keyed by style class carries a light theme and a dark one under `prefers-color-scheme`.
public enum SVGPlanWriter {
    public static let fontFamily = "-apple-system, 'Helvetica Neue', Helvetica, Arial, sans-serif"

    public static func svg(_ scene: PlanScene) -> String {
        let width = number(scene.bounds.width)
        let height = number(scene.bounds.height)
        var lines: [String] = []
        lines.append(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\(width)\" height=\"\(height)\" "
                + "viewBox=\"0 0 \(width) \(height)\" font-family=\"\(fontFamily)\">")
        lines.append("<style>")
        lines += rules(PlanTheme.light).map { "  \($0)" }
        lines.append("  @media (prefers-color-scheme: dark) {")
        lines += rules(PlanTheme.dark).map { "    \($0)" }
        lines.append("  }")
        lines.append("</style>")
        lines.append("<rect class=\"background\" x=\"0\" y=\"0\" width=\"\(width)\" height=\"\(height)\"/>")
        for element in scene.elements {
            lines.append(markup(element))
        }
        lines.append("</svg>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// The CSS rules of one theme, one per line.
    static func rules(_ theme: PlanTheme) -> [String] {
        var rules = [
            ".background { fill: \(theme.background.css); }",
            "polyline, path { fill: none; stroke-linejoin: round; }",
            "polygon, circle { stroke-linejoin: round; }",
            "text { stroke-linejoin: round; paint-order: stroke; }",
        ]
        // The halo: text is stroked in the background color under its fill. `text.<class>` outranks `.<class>`.
        let halo =
            "stroke: \(theme.background.css); stroke-width: \(number(PlanTheme.haloWidth))px; stroke-dasharray: none;"
        for styleClass in PlanScene.StyleClass.allCases {
            let style = theme.style(styleClass)
            var stroke = "stroke: \(style.stroke?.css ?? "none"); stroke-width: \(number(style.lineWidth))px;"
            if !style.dash.isEmpty {
                stroke += " stroke-dasharray: \(style.dash.map(number).joined(separator: " "));"
            }
            rules.append(".\(styleClass.rawValue) { \(stroke) }")
            rules.append(
                "polygon.\(styleClass.rawValue), circle.\(styleClass.rawValue) { fill: \(style.fill?.css ?? "none"); }")
            if let text = style.text ?? style.stroke {
                rules.append("text.\(styleClass.rawValue) { fill: \(text.css); \(halo) }")
            }
        }
        return rules
    }

    static func markup(_ element: PlanScene.Element) -> String {
        var attributes = "class=\"\(element.style.rawValue)\""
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
            let start = arcPoint(center: center, radius: radius, degrees: startDegrees)
            let end = arcPoint(center: center, radius: radius, degrees: startDegrees + sweepDegrees)
            // A positive sweep turns counterclockwise on the page, which is SVG's sweep flag 0 (y points down).
            let largeArc = abs(sweepDegrees) > 180 ? 1 : 0
            let sweepFlag = sweepDegrees > 0 ? 0 : 1
            let r = number(radius)
            return "<path \(attributes) d=\"M \(number(start.x)) \(number(start.y)) "
                + "A \(r) \(r) 0 \(largeArc) \(sweepFlag) \(number(end.x)) \(number(end.y))\"/>"
        case .text(let lines, let position, let anchor, let fontSize, let bold):
            var text = "<text \(attributes) x=\"\(number(position.x))\" font-size=\"\(number(fontSize))\""
            text += " text-anchor=\"\(anchor.rawValue)\""
            if bold { text += " font-weight=\"bold\"" }
            text += ">"
            for (index, line) in lines.enumerated() {
                let baseline = PlanScene.baseline(
                    line: index, of: lines.count, centerY: position.y, fontSize: fontSize)
                text += "<tspan x=\"\(number(position.x))\" y=\"\(number(baseline))\">\(escaped(line))</tspan>"
            }
            return text + "</text>"
        }
    }

    static func arcPoint(center: PlanScene.Point, radius: Double, degrees: Double) -> PlanScene.Point {
        let radians = degrees * .pi / 180
        return PlanScene.Point(x: center.x + sin(radians) * radius, y: center.y + cos(radians) * radius)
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
