import Foundation
import Testing

@testable import AtelierCore

/// The blueprint look's themes and how the look reaches the scene and the writers (decision 405).
struct BlueprintLookTests {
    static let everyTheme: [(name: String, theme: PlanTheme)] = [
        ("light", .light), ("dark", .dark), ("blueprintLight", .blueprintLight), ("blueprintDark", .blueprintDark),
        ("blueprint light, increased contrast", .blueprint(dark: false, increasedContrast: true)),
        ("blueprint dark, increased contrast", .blueprint(dark: true, increasedContrast: true)),
    ]

    static let blueprintOnlyClasses: Set<PlanScene.StyleClass> = [
        .closetFloor, .closetWall, .ceilingFixture, .dimensionBreak, .violationTag, .softViolationTag, .selection,
    ]

    @Test func everyStyleClassHasAnEntryInEveryTheme() {
        for (name, theme) in Self.everyTheme {
            for styleClass in PlanScene.StyleClass.allCases {
                let style = theme.style(styleClass)
                #expect(
                    style.stroke != nil || style.fill != nil || style.text != nil, "\(name) has no \(styleClass)")
            }
        }
    }

    @Test func blueprintTokensAreTheBoards() throws {
        let light = PlanTheme.blueprintLight
        #expect(light.background == PlanTheme.Color(hex: 0xE8EEF6))
        #expect(light.style(.wall).stroke == PlanTheme.Color(hex: 0x1B3554))
        #expect(light.style(.item).fill == PlanTheme.Color(hex: 0xFFFFFF))
        #expect(light.style(.violation).fill == PlanTheme.Color(hex: 0xC4281B, alpha: 0.14))
        #expect(light.textHalo == 3.5)
        let dark = PlanTheme.blueprintDark
        #expect(dark.background == PlanTheme.Color(hex: 0x0F2740))
        #expect(dark.style(.label).text == PlanTheme.Color(hex: 0xF1F6FC))
        #expect(try #require(dark.grid).dot == PlanTheme.Color(hex: 0x96C4FF, alpha: 0.32))
        #expect(PlanTheme.light.grid == nil)
        #expect(PlanTheme.light.textHalo == PlanTheme.haloWidth)
    }

    @Test(arguments: [false, true])
    func increasedContrastChangesOnlyItsRows(dark: Bool) throws {
        let plain = dark ? PlanTheme.blueprintDark : PlanTheme.blueprintLight
        let strong = PlanTheme.blueprint(dark: dark, increasedContrast: true)
        let changed: Set<PlanScene.StyleClass> = [
            .dimension, .doorSwing, .label, .ruler, .rug, .ceilingFixture, .item, .raisedItem,
        ]
        for styleClass in PlanScene.StyleClass.allCases where !changed.contains(styleClass) {
            #expect(strong.style(styleClass) == plain.style(styleClass), "\(styleClass)")
        }
        let ink = try #require(plain.style(.dimension).text)
        for styleClass in [PlanScene.StyleClass.dimension, .doorSwing, .label, .ruler, .rug] {
            #expect(strong.style(styleClass).stroke == ink, "\(styleClass)")
            #expect(strong.style(styleClass).text == plain.style(styleClass).text, "\(styleClass)")
            #expect(strong.style(styleClass).lineWidth == plain.style(styleClass).lineWidth, "\(styleClass)")
        }
        #expect(strong.style(.ceilingFixture).stroke == plain.style(.label).text)
        #expect(strong.style(.item).lineWidth == 2)
        #expect(strong.style(.raisedItem).lineWidth == 1.5)
        #expect(strong.style(.item).stroke == plain.style(.item).stroke)
        let grid = try #require(plain.grid)
        let strongGrid = try #require(strong.grid)
        #expect(abs(strongGrid.dot.alpha - grid.dot.alpha * 0.6) < 1e-9)
        #expect(abs(strongGrid.plus.alpha - grid.plus.alpha * 0.6) < 1e-9)
        #expect(strong.background == plain.background)
    }

    @Test func classicScenesUseOnlyTheClassicClasses() {
        for (name, _, scene) in PlanSceneBuilderTests.everyFixtureScene {
            #expect(scene.look == .classic, "\(name)")
            let used = Set(scene.elements.map(\.style))
            #expect(
                used.isDisjoint(with: Self.blueprintOnlyClasses),
                "\(name): \(used.intersection(Self.blueprintOnlyClasses))")
        }
    }

    @Test func theLookReachesTheScene() throws {
        let room = try fixtureCatalog.room("living-rect")
        let scene = PlanSceneBuilder.build(
            room: room, layout: nil, report: nil, options: PlanOptions(look: .blueprint))
        #expect(scene.look == .blueprint)
        #expect(PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: PlanOptions()).look == .classic)
    }

    private func blueprintSVG(theme: PlanOptions.Theme) throws -> String {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        return SVGPlanWriter.svg(
            PlanSceneBuilder.build(
                room: room, layout: layout, report: try fixtureReport("living-rect", "good"),
                options: PlanOptions(theme: theme, look: .blueprint)))
    }

    @Test func aBlueprintSVGCarriesBothBlueprintThemes() throws {
        let svg = try blueprintSVG(theme: .automatic)
        let parts = svg.components(separatedBy: "@media (prefers-color-scheme: dark) {")
        #expect(parts.count == 2)
        #expect(parts[0].contains(".background{fill:#e8eef6}"))
        #expect(parts[1].contains(".background{fill:#0f2740}"))
    }

    @Test func aBlueprintSVGHonorsAFixedTheme() throws {
        let dark = try blueprintSVG(theme: .dark)
        #expect(dark.contains("#0f2740"))
        #expect(!dark.contains("#e8eef6"))
        #expect(!dark.contains("prefers-color-scheme"))
        let light = try blueprintSVG(theme: .light)
        #expect(light.contains("#e8eef6"))
        #expect(!light.contains("#0f2740"))
    }

    @Test func theRasterizerDrawsClassicScenesInClassicLight() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let classic = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        #expect(CGPlanRasterizer.png(classic, dark: true) == CGPlanRasterizer.png(classic, dark: false))
        let blueprint = PlanSceneBuilder.build(
            room: room, layout: layout, report: nil, options: PlanOptions(look: .blueprint))
        #expect(CGPlanRasterizer.png(blueprint, dark: true) != CGPlanRasterizer.png(blueprint, dark: false))
    }
}
