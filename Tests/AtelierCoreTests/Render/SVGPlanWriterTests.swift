import Foundation
import Testing

@testable import AtelierCore

struct SVGPlanWriterTests {
    /// Every `good` layout, three broken ones whose violations the plan must show, and a TV mounted over a fireplace.
    static let goldenCases: [(room: String, variant: String)] = [
        ("bedroom-bay", "good"),
        ("bedroom-closet-shelves", "good"),
        ("bedroom-closet-shelves", "dresser-on-shelves"),
        ("bedroom-closets", "good"),
        ("bedroom-closets", "dresser-in-walk-in"),
        ("bedroom-rect", "good"),
        ("dining-cabinets", "good"),
        ("dining-french", "good"),
        ("dining-rect", "good"),
        ("living-dining-open", "good"),
        ("living-l-shaped", "good"),
        ("living-narrow", "good"),
        ("living-rect", "good"),
        ("office-small", "good"),
        ("living-rect", "chair-in-door-swing"),
        ("living-l-shaped", "armchair-in-notch"),
        ("living-dining-open", "sideboard-on-column"),
        ("living-l-shaped", "tv-over-fireplace"),
    ]

    private func fixtureScene(
        _ room: String, _ variant: String, look: PlanOptions.Look = .classic
    ) throws -> PlanScene {
        let validRoom = try fixtureCatalog.room(room)
        let layout = try fixtureCatalog.layout(room: room, variant: variant)
        let report = try fixtureReport(room, variant)
        return PlanSceneBuilder.build(
            room: validRoom, layout: layout, report: report, options: PlanOptions(look: look))
    }

    private func fixtureSVG(_ room: String, _ variant: String, look: PlanOptions.Look = .classic) throws -> String {
        SVGPlanWriter.svg(try fixtureScene(room, variant, look: look))
    }

    @Test func blueprintHaloRulesFollowTheClassRules() throws {
        let svg = try fixtureSVG("living-rect", "good", look: .blueprint)
        let label = try #require(svg.range(of: ".atelier-plan text.label{"))
        let halo = try #require(svg.range(of: ".atelier-plan text.on-floor{stroke:"))
        #expect(label.upperBound < halo.lowerBound)
        #expect(svg.contains("class=\"label on-floor\""))
        #expect(svg.contains("font-weight=\"500\""))
        #expect(svg.contains(SVGPlanWriter.monospacedFontFamily))
    }

    @Test func verticalTextIsWrittenRotated() {
        let scene = PlanScene(
            bounds: PlanScene.Size(width: 100, height: 100),
            elements: [
                PlanScene.Element(
                    .verticalText(
                        lines: ["wall-1"], position: PlanScene.Point(x: 30, y: 60), anchor: .start, fontSize: 10.5,
                        bold: false), style: .dimension, subject: "wall-1", halo: .ground)
            ], look: .blueprint)
        let svg = SVGPlanWriter.svg(scene)
        #expect(svg.contains("transform=\"rotate(-90 30 60)\""))
        #expect(svg.contains(">wall-1</text>"))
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
        #expect(svg.components(separatedBy: "<style>").count == 2)
        #expect(svg.contains("@media (prefers-color-scheme: dark)"))
        let scene = try fixtureScene("living-rect", "good")
        for style in Set(scene.elements.map(\.style)) {
            #expect(svg.contains(".\(style.rawValue)"), "no rule for \(style)")
        }
    }

    /// The selectors of every rule in the SVG's stylesheet, `@media` wrappers aside.
    private func selectors(_ svg: String) throws -> [String] {
        let start = try #require(svg.range(of: "<style>"))
        let end = try #require(svg.range(of: "</style>"))
        let css = svg[start.upperBound..<end.lowerBound]
        return css.split(separator: "}").flatMap { block -> [String] in
            guard let brace = block.lastIndex(of: "{") else { return [] }
            let head = block[..<brace].components(separatedBy: "{").last ?? ""
            return head.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }.filter { !$0.isEmpty }
    }

    @Test func everyStyleRuleIsScopedToThePlan() throws {
        let svg = try fixtureSVG("living-rect", "good")
        #expect(svg.hasPrefix("<svg xmlns=\"http://www.w3.org/2000/svg\" class=\"atelier-plan\""))
        let selectors = try selectors(svg)
        #expect(selectors.count > 20)
        for selector in selectors {
            #expect(selector.hasPrefix(".atelier-plan"), "\(selector)")
        }
    }

    @Test func themeOptionPicksTheStylesheet() throws {
        let room = try fixtureCatalog.room("office-small")
        func svg(_ theme: PlanOptions.Theme) -> String {
            SVGPlanWriter.svg(
                PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: PlanOptions(theme: theme)))
        }
        let light = svg(.light)
        let dark = svg(.dark)
        let automatic = svg(.automatic)
        #expect(!light.contains("prefers-color-scheme") && !dark.contains("prefers-color-scheme"))
        #expect(automatic.contains("@media (prefers-color-scheme: dark)"))
        #expect(light.contains(PlanTheme.light.background.css) && !light.contains(PlanTheme.dark.background.css))
        #expect(dark.contains(PlanTheme.dark.background.css) && !dark.contains(PlanTheme.light.background.css))
        #expect(try selectors(dark).allSatisfy { $0.hasPrefix(".atelier-plan") })
    }

    /// Every rule of the stylesheet as (selector list, declarations), `@media` wrappers aside.
    private func rules(_ svg: String) throws -> [(selector: String, body: String)] {
        let start = try #require(svg.range(of: "<style>"))
        let end = try #require(svg.range(of: "</style>"))
        return svg[start.upperBound..<end.lowerBound].split(separator: "}").compactMap { block in
            guard let brace = block.lastIndex(of: "{") else { return nil }
            let head = block[..<brace].components(separatedBy: "{").last ?? ""
            return (head.trimmingCharacters(in: .whitespacesAndNewlines), String(block[block.index(after: brace)...]))
        }
    }

    @Test func everyTextRuleCarriesTheHaloInBothThemes() throws {
        let svg = try fixtureSVG("living-rect", "chair-in-door-swing")
        let textRules = try rules(svg).filter { $0.selector.contains(" text.") }
        let classes = Set(textRules.map(\.selector))
        #expect(textRules.count == 2 * classes.count, "one text rule per class in each theme")
        #expect(!textRules.isEmpty)
        for rule in textRules {
            #expect(rule.body.contains("stroke-width:3px"), "\(rule.selector)")
            #expect(rule.body.contains("paint-order:stroke"), "\(rule.selector)")
            #expect(rule.body.contains("stroke-dasharray:none"), "\(rule.selector)")
        }
    }

    @Test func eachThemeUsesItsOwnLineWidths() {
        var heavy = PlanTheme.dark
        heavy.styles[.wall]?.lineWidth = 9
        let lightRules = SVGPlanWriter.colorRules(PlanTheme.light, [.wall], [])
        let heavyRules = SVGPlanWriter.colorRules(heavy, [.wall], [])
        #expect(lightRules.contains { $0.contains(".wall{") && $0.contains("stroke-width:6px") })
        #expect(heavyRules.contains { $0.contains(".wall{") && $0.contains("stroke-width:9px") })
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

    @Test func contractTextIsEscapedEndToEnd() {
        let room = makeRoom(outline: rectangle(width: 4, depth: 4).vertices)
        var layout = makeLayout(items: [makeItem(id: "a<b&\"c\"", width: 1.5, depth: 1.5)])
        layout.name = "Tom & Jerry's <best> \"plan\""
        let svg = SVGPlanWriter.svg(
            PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions()))
        #expect(svg.contains("data-id=\"a&lt;b&amp;&quot;c&quot;\""))
        #expect(svg.contains("a&lt;b&amp;&quot;c&quot;</"))
        #expect(svg.contains("Tom &amp; Jerry's &lt;best&gt; &quot;plan&quot;"))
        #expect(!svg.contains("a<b"))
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

    /// The studio's blueprint look of the same cases, beside each classic golden (decision 405).
    @Test(arguments: goldenCases)
    func goldenBlueprintSVGsMatch(_ room: String, _ variant: String) throws {
        let svg = try fixtureSVG(room, variant, look: .blueprint)
        let url = fixturesRoot.appendingPathComponent("expected").appendingPathComponent(room)
            .appendingPathComponent("\(variant).blueprint.svg")
        if ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" {
            try Data(svg.utf8).write(to: url, options: .atomic)
            return
        }
        let expected = try String(contentsOf: url, encoding: .utf8)
        #expect(
            svg == expected,
            "Blueprint plan for \(room)/\(variant) changed; rewrite with ATELIER_UPDATE_GOLDENS=1 and look at the PNGs."
        )
    }
}
