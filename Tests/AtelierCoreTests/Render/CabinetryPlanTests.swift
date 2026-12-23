import Foundation
import Testing

@testable import AtelierCore

/// Cabinets on the plan: hung ones dashed, and one label per run (decision 1366).
struct CabinetryPlanTests {
    static let blueprint = PlanOptions(look: .blueprint)

    static func feature(
        _ id: String, _ kind: FixedFeature.Kind = .baseCabinet, x: Double, z: Double, width: Double = 0.6,
        depth: Double = 0.6, yaw: Double = 0, elevation: Double? = nil
    ) -> FixedFeature {
        FixedFeature(
            id: id, kind: kind,
            footprint: OrientedBox(center: Vec2(x: x, z: z), width: width, depth: depth, yawDegrees: yaw),
            height: 0.75, blocksFloor: kind.defaultBlocksFloor, elevation: elevation)
    }

    /// Base cabinets 0.6 m wide side by side on the top wall, from its left end.
    static func bases(_ count: Int) -> [FixedFeature] {
        (0..<count).map { feature("base-\($0 + 1)", x: 0.3 + 0.6 * Double($0), z: 0.3) }
    }

    /// Wall cabinets 0.6 m wide on the top wall, from its left end.
    static func hung(_ count: Int) -> [FixedFeature] {
        (0..<count).map {
            feature("upper-\($0 + 1)", .wallCabinet, x: 0.3 + 0.6 * Double($0), z: 0.15, depth: 0.3, elevation: 1.37)
        }
    }

    static let island = feature("island-1", .island, x: 2.5, z: 2.2, width: 1.8, depth: 0.9)

    /// A made-up room 5 m by 4 m.
    static func scene(_ features: [FixedFeature], options: PlanOptions = PlanOptions()) -> PlanScene {
        let room = makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)], fixedFeatures: features)
        return PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: options)
    }

    /// Four base cabinets with three wall cabinets over them, and an island.
    static func kitchen(_ options: PlanOptions = PlanOptions()) -> PlanScene {
        scene(hung(3) + bases(4) + [island], options: options)
    }

    /// Every text about a cabinet, its lines joined.
    static func labels(_ scene: PlanScene) -> [String] {
        scene.elements.compactMap { element in
            guard let lines = element.shape.textLines else { return nil }
            let text = lines.joined(separator: " ")
            return ["cabinet", "island", "shelving", "fireplace", "column", "built-in"]
                .contains(where: text.lowercased().contains) ? text : nil
        }
    }

    static func legend(_ scene: PlanScene) -> Bool {
        scene.elements.contains { $0.shape.textLines == ["overhead"] }
    }

    // MARK: The drawing

    @Test(arguments: PlanOptions.Look.allCases)
    func anOverheadCabinetIsDrawnDashedAboveTheFloorFeatures(look: PlanOptions.Look) throws {
        let scene = Self.kitchen(PlanOptions(look: look))
        let overhead = scene.elements(style: .featureOverhead).filter { $0.subject != nil }
        #expect(overhead.map(\.subject) == ["upper-1", "upper-2", "upper-3"])
        let styles = scene.elements.map(\.style)
        let lastFloor = try #require(styles.lastIndex(of: .feature))
        let first = try #require(styles.firstIndex(of: .featureOverhead))
        #expect(first == lastFloor + 1)
        #expect(first < (try #require(styles.firstIndex(of: .wall))))
        #expect(scene.unplacedLabels.isEmpty)
    }

    /// `CabinetRuns` counts it as hung too, and drawn solid it would hide the cabinets under it.
    @Test func aWallCabinetOfUnknownElevationIsDrawnOverhead() {
        let scene = Self.scene(Self.bases(1) + [Self.feature("upper-1", .wallCabinet, x: 0.3, z: 0.15, depth: 0.3)])
        #expect(scene.elements(style: .featureOverhead).contains { $0.subject == "upper-1" })
    }

    @Test func everyFootprintOfARunIsStillDrawn() {
        let drawn = Self.kitchen().elements(style: .feature).filter {
            if case .polygon = $0.shape { true } else { false }
        }
        #expect(drawn.map(\.subject) == ["base-1", "base-2", "base-3", "base-4", "island-1"])
    }

    @Test func noCabinetGetsAFrontMarker() {
        let tall = Self.feature("tall-1", .tallCabinet, x: 4.7, z: 0.3)
        let shelves = Self.feature("shelves-1", .shelving, x: 4.7, z: 3.7, yaw: 180)
        for options in [PlanOptions(), Self.blueprint] {
            let scene = Self.scene(Self.bases(2) + Self.hung(2) + [Self.island, tall, shelves], options: options)
            #expect(scene.elements(style: .itemFront).isEmpty)
        }
    }

    @Test func aFireplaceKeepsItsFrontMarker() {
        let fireplace = Self.feature("fireplace-1", .fireplace, x: 3, z: 0.3, width: 1.5)
        let scene = Self.scene(Self.bases(2) + [fireplace])
        #expect(scene.elements(style: .itemFront).map(\.subject) == ["fireplace-1", "fireplace-1"])
        #expect(Self.labels(scene).contains("FIREPLACE fireplace-1"))
    }

    // MARK: The labels

    @Test func aRunIsLabeledOnce() {
        let labels = Self.labels(Self.kitchen())
        #expect(labels.count == 2)
        #expect(labels.filter { $0.hasPrefix("BASE CABINETS ×4") }.count == 1)
        #expect(labels.contains { $0.hasSuffix(Length.feetAndInches(2.4)) })
    }

    @Test func anIslandIsLabeledAsAFeature() {
        #expect(Self.labels(Self.kitchen()).contains("ISLAND island-1"))
        #expect(Self.labels(Self.kitchen(Self.blueprint)).contains("ISLAND island-1"))
    }

    @Test func theBlueprintLabelGivesTheRunsLength() {
        let labels = Self.labels(Self.kitchen(Self.blueprint))
        #expect(labels.contains("base cabinets · \(Length.feetAndInches(2.4))"))
        #expect(labels.count == 2)
    }

    @Test func aRunOfWallCabinetsAloneIsLabeled() {
        let labels = Self.labels(Self.scene(Self.hung(3)))
        #expect(labels.count == 1)
        #expect(labels.first?.hasPrefix("WALL CABINETS ×3") == true)
    }

    @Test func aLoneCabinetIsLabeledAsAFeatureWithWallCabinetsOverItOrNot() {
        #expect(Self.labels(Self.scene(Self.bases(1))) == ["BASE CABINET base-1"])
        let pair = [0.15, 0.45].enumerated().map {
            Self.feature("upper-\($0 + 1)", .wallCabinet, x: $1, z: 0.15, width: 0.3, depth: 0.3, elevation: 1.37)
        }
        #expect(Self.labels(Self.scene(Self.bases(1) + pair)) == ["BASE CABINET base-1"])
        #expect(Self.labels(Self.scene(Self.hung(1))) == ["WALL CABINET upper-1"])
    }

    @Test func aMixedRunTakesTheKindMostHaveThenTheFirst() {
        let tall = Self.feature("tall-1", .tallCabinet, x: 1.5, z: 0.3)
        #expect(Self.labels(Self.scene([tall] + Self.bases(2))).first?.hasPrefix("BASE CABINETS ×3") == true)
        // On a tie the first in run order. The top wall runs from right to left, so the cabinet on the right is first.
        let onTheRight = Self.feature("tall-1", .tallCabinet, x: 0.9, z: 0.3)
        #expect(Self.labels(Self.scene([onTheRight] + Self.bases(1))).first?.hasPrefix("TALL CABINETS ×2") == true)
        let onTheLeft = Self.feature("tall-1", .tallCabinet, x: 0.3, z: 0.3)
        let base = Self.feature("base-1", x: 0.9, z: 0.3)
        #expect(Self.labels(Self.scene([onTheLeft, base])).first?.hasPrefix("BASE CABINETS ×2") == true)
    }

    @Test func anLShapedRunIsLabeledOnItsLongestLegAndNotOnTheFloor() throws {
        let leg = (0..<2).map {
            Self.feature("side-\($0 + 1)", x: 0.3, z: 0.9 + 0.6 * Double($0), yaw: 90)
        }
        let scene = Self.scene(Self.bases(4) + leg)
        let text = try #require(
            scene.texts(style: .label).first { $0.lines.first == "BASE CABINETS ×6" })
        let frame = try #require(scene.frame)
        let low = frame.scenePoint(Vec2(x: 0, z: 0))
        let high = frame.scenePoint(Vec2(x: 2.4, z: 0.6))
        #expect(
            PlanScene.Rect(minX: low.x, minY: low.y, maxX: high.x, maxY: high.y).contains(text.box))
        #expect(scene.unplacedLabels.isEmpty)
    }

    /// The wall cabinets' fronts lie along the middle of the base cabinets, where the label would go first.
    @Test(arguments: PlanOptions.Look.allCases)
    func noLineOfTheLabelLiesOnAWallCabinetsFront(look: PlanOptions.Look) throws {
        let scene = Self.kitchen(PlanOptions(look: look))
        let label = try #require(scene.labels(for: "run:base-4").first)
        let front = try #require(scene.frame).scenePoint(Vec2(x: 1, z: 0.3)).y
        let height = (label.box.maxY - label.box.minY) / Double(label.lines.count)
        for index in label.lines.indices {
            let middle = label.box.minY + (Double(index) + 0.5) * height
            #expect(abs(middle - front) > height * 0.35)
        }
    }

    /// Too narrow for the label, so it takes a leader, which a joint would hide.
    @Test func theLeaderOfARunStartsOnACabinetAndNotOnAJoint() throws {
        let side = (0..<4).map { Self.feature("side-\($0 + 1)", x: 0.3, z: 0.9 + 0.6 * Double($0), yaw: 90) }
        let scene = Self.scene(side)
        let frame = try #require(scene.frame)
        let dots = scene.elements.compactMap { element -> PlanScene.Point? in
            guard element.subject == "run:side-1", case .circle(let center, _) = element.shape else { return nil }
            return center
        }
        let dot = try #require(dots.first)
        #expect(
            side.map { frame.scenePoint($0.footprint.center) }.contains { hypot($0.x - dot.x, $0.y - dot.y) < 1e-6 })
        #expect(scene.unplacedLabels.isEmpty)
    }

    /// The IDs run against the order along the run.
    @Test(arguments: PlanOptions.Look.allCases)
    func aFreeStandingRunIsLabeledAcrossItsCabinetsWithTheirLength(look: PlanOptions.Look) throws {
        let row = (0..<5).map { Self.feature("base-\(5 - $0)", x: 1.3 + 0.6 * Double($0), z: 2) }
        let scene = Self.scene(row, options: PlanOptions(look: look))
        #expect(Self.labels(scene).count == 1)
        #expect(Self.labels(scene).first?.hasSuffix(Length.feetAndInches(3)) == true)
        let run = try #require(scene.elements.compactMap(\.subject).first { $0.hasPrefix("run:") })
        let label = try #require(scene.labels(for: run).first)
        let middle = try #require(scene.frame).scenePoint(Vec2(x: 2.5, z: 2))
        #expect(abs(label.box.center.x - middle.x) < 1 && abs(label.box.center.y - middle.y) < 1)
    }

    /// Two along the top wall and a peninsula of two into the room.
    @Test func aRunPartlyOnAWallGivesItsWholeLength() {
        let peninsula = [0.9, 1.5].enumerated().map { Self.feature("out-\($0 + 1)", x: 0.9, z: $1, yaw: 90) }
        let labels = Self.labels(Self.scene(Self.bases(2) + peninsula))
        #expect(labels.count == 1)
        #expect(labels.first?.hasPrefix("BASE CABINETS ×4") == true)
        #expect(labels.first?.hasSuffix(Length.feetAndInches(2.4)) == true)
    }

    /// Two rows back to back alternate along the run; the label is still across a whole row.
    @Test func aDoubleRowIsLabeledAcrossOneRow() throws {
        let rows = (0..<3).flatMap { index -> [FixedFeature] in
            let x = 1.5 + 0.6 * Double(index)
            return [Self.feature("a\(index)", x: x, z: 2.3), Self.feature("b\(index)", x: x, z: 1.7, yaw: 180)]
        }
        let scene = Self.scene(rows)
        let label = try #require(scene.labels(for: "run:a0").first)
        #expect(label.lines == ["BASE CABINETS ×6", Length.feetAndInches(1.8)])
        #expect(abs(label.box.center.x - (try #require(scene.frame)).scenePoint(Vec2(x: 2.1, z: 2)).x) < 1)
    }

    // MARK: The legend and the themes

    @Test func theLegendNamesOverheadOnlyWhenOneIsDrawn() {
        #expect(Self.legend(Self.kitchen()))
        #expect(!Self.legend(Self.scene(Self.bases(4) + [Self.island])))
        #expect(!Self.legend(Self.kitchen(PlanOptions(showLegend: false))))
    }

    @Test func everyThemeStylesTheOverheadClass() {
        for (name, theme) in BlueprintLookTests.everyTheme {
            let style = theme.style(.featureOverhead)
            #expect(style.stroke == theme.style(.feature).stroke, "\(name)")
            #expect(!style.dash.isEmpty, "\(name)")
            #expect(style.fill == nil, "\(name)")
        }
        let svg = SVGPlanWriter.svg(Self.kitchen())
        #expect(svg.contains("featureOverhead"))
        #expect(!SVGPlanWriter.svg(Self.scene(Self.bases(4))).contains("featureOverhead"))
    }
}
