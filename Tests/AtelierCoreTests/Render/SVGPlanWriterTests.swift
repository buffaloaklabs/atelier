import Foundation
import Testing

@testable import AtelierCore

struct SVGPlanWriterTests {
    /// Every `good` layout, plus three broken ones whose violations the plan must show.
    static let goldenCases: [(room: String, variant: String)] = [
        ("bedroom-rect", "good"),
        ("dining-rect", "good"),
        ("living-dining-open", "good"),
        ("living-l-shaped", "good"),
        ("living-rect", "good"),
        ("office-small", "good"),
        ("living-rect", "chair-in-door-swing"),
        ("living-l-shaped", "armchair-in-notch"),
        ("living-dining-open", "sideboard-on-column"),
    ]

    private func fixtureSVG(_ room: String, _ variant: String) throws -> String {
        let validRoom = try fixtureCatalog.room(room)
        let layout = try fixtureCatalog.layout(room: room, variant: variant)
        let report = RuleCatalog.standard.evaluate(room: validRoom, layout: layout)
        let scene = PlanSceneBuilder.build(room: validRoom, layout: layout, report: report, options: PlanOptions())
        return SVGPlanWriter.svg(scene)
    }

    @Test func svgIsDeterministic() throws {
        let first = try fixtureSVG("living-l-shaped", "good")
        let second = try fixtureSVG("living-l-shaped", "good")
        #expect(first == second)
    }

    @Test func coordinatesHaveAtMostTwoDecimals() throws {
        let svg = try fixtureSVG("living-rect", "good")
        let longDecimal = try Regex(#"\d\.\d{3,}"#)
        #expect(svg.firstMatch(of: longDecimal) == nil)
    }

    @Test func svgHasLightAndDarkThemesAndOneStyleBlock() throws {
        let svg = try fixtureSVG("living-rect", "good")
        #expect(svg.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\""))
        #expect(svg.components(separatedBy: "<style>").count == 2)
        #expect(svg.contains("@media (prefers-color-scheme: dark)"))
        for style in PlanScene.StyleClass.allCases {
            #expect(svg.contains(".\(style.rawValue)"), "no rule for \(style)")
        }
    }

    @Test func textIsEscaped() {
        let scene = PlanScene(
            bounds: PlanScene.Size(width: 10, height: 10),
            elements: [
                PlanScene.Element(
                    .text(
                        lines: ["a < b & \"c\""], position: .init(x: 1, y: 1), anchor: .start, fontSize: 10, bold: false
                    ),
                    style: .label)
            ])
        #expect(SVGPlanWriter.svg(scene).contains("a &lt; b &amp; &quot;c&quot;"))
    }

    @Test(arguments: goldenCases)
    func goldenSVGsMatch(_ room: String, _ variant: String) throws {
        let svg = try fixtureSVG(room, variant)
        let url = fixturesRoot.appendingPathComponent("expected").appendingPathComponent(room)
            .appendingPathComponent("\(variant).svg")
        if ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(svg.utf8).write(to: url, options: .atomic)
            return
        }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(svg == expected, "Plan for \(room)/\(variant) changed; see AGENTS.md to update goldens.")
    }
}
