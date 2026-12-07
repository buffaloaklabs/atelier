import Foundation
import Testing

@testable import AtelierCore

/// The blueprint look's labels: monospaced text, halos in the surface beneath (decision 407), and the label
/// treatment of later decisions.
struct BlueprintLabelTests {
    static let blueprint = PlanOptions(look: .blueprint)

    static func scene(
        _ room: String, _ variant: String?, withReport: Bool = true, options: PlanOptions = blueprint
    ) throws -> PlanScene {
        let validRoom = try fixtureCatalog.room(room)
        let layout = try variant.map { try fixtureCatalog.layout(room: room, variant: $0) }
        let report = try withReport ? variant.map { try fixtureReport(room, $0) } : nil
        return PlanSceneBuilder.build(room: validRoom, layout: layout, report: report, options: options)
    }

    /// Every fixture room, bare and with each of its layouts and their reports, in the blueprint look.
    static let everyBlueprintScene: [(name: String, scene: PlanScene)] = {
        fixtureCatalog.rooms().flatMap { room -> [(String, PlanScene)] in
            guard let bare = try? scene(room, nil) else { return [] }
            return [(room, bare)]
                + fixtureCatalog.layouts(forRoom: room).compactMap { variant in
                    (try? scene(room, variant)).map { ("\(room)/\(variant)", $0) }
                }
        }
    }()

    /// The text elements whose subject is `subject`.
    static func texts(_ scene: PlanScene, _ subject: String) -> [PlanScene.Element] {
        scene.elements.filter { element in
            element.subject == subject && element.shape.textLines != nil
        }
    }

    @Test func blueprintTextIsMeasuredMonospaced() {
        let box = PlanScene.textBox(
            lines: ["coffee-table-1"], at: PlanScene.Point(x: 0, y: 0), anchor: .start, fontSize: 10.5,
            monospaced: true)
        #expect(abs((box.maxX - box.minX) - 14 * 0.62 * 10.5) < 1e-9)
    }

    @Test func classicTextIsMeasuredAsBefore() {
        let point = PlanScene.Point(x: 3, y: 4)
        #expect(
            PlanScene.textBox(lines: ["coffee-table-1"], at: point, anchor: .middle, fontSize: 10)
                == PlanScene.textBox(
                    lines: ["coffee-table-1"], at: point, anchor: .middle, fontSize: 10, monospaced: false))
        #expect(
            PlanScene.estimatedWidth("coffee-table-1", fontSize: 10)
                < PlanScene.estimatedWidth("coffee-table-1", fontSize: 10, monospaced: true))
    }

    @Test func aLabelOutsideTheRoomHasAGroundHalo() throws {
        let scene = try Self.scene("living-rect", "good")
        let walls = Self.texts(scene, "wall-4")
        #expect(!walls.isEmpty)
        for element in walls { #expect(element.halo == .ground) }
    }

    @Test func aLeaderLabelOnTheFloorHasAFloorHalo() throws {
        let scene = try Self.scene("living-rect", "good")
        let halos = scene.elements.filter { $0.style == .label && $0.shape.textLines != nil }.compactMap(\.halo)
        #expect(halos.contains(.floor))
    }

    @Test func aLabelOnTheRugHasARugHalo() throws {
        let scene = try Self.scene("living-rect", "good")
        let rug = Self.texts(scene, "rug-1")
        #expect(rug.count == 1)
        #expect(rug.first?.halo == .rug)
    }

    @Test func aFeatureLabelHasAFeatureHalo() throws {
        let fixtures = Self.everyBlueprintScene.filter { $0.name.hasPrefix("living-l-shaped") }
        let inside = fixtures.flatMap { fixture in
            fixture.scene.elements.filter { $0.subject == "fireplace-1" && $0.shape.textLines != nil }
        }
        #expect(!inside.isEmpty)
        #expect(inside.contains { $0.halo == .feature })
    }

    @Test func anItemOnARugHasAnItemHalo() throws {
        let scene = try Self.scene("living-rect", "good")
        let table = Self.texts(scene, "coffee-table-1")
        #expect(table.first?.halo == .item)
    }

    @Test func aClassicSceneHasNoHalo() {
        for (name, _, scene) in PlanSceneBuilderTests.everyFixtureScene {
            #expect(scene.elements.allSatisfy { $0.halo == nil }, "\(name)")
        }
    }

    @Test func everyBlueprintTextHasAHalo() {
        for (name, scene) in Self.everyBlueprintScene {
            let texts = scene.elements.filter { $0.shape.textLines != nil }
            #expect(texts.allSatisfy { $0.halo != nil }, "\(name)")
        }
    }

    /// The labels the blueprint look does not yet place cleanly at Core's default options, by fixture: a ratchet
    /// that must match exactly, so a change that places one removes its entry (decision 407). Later label work
    /// (decisions 408 to 410) is meant to empty it.
    static let knownUnplaced: [String: [String]] = [
        "bedroom-bay": ["closet-1"],
        "bedroom-bay/armchair-blocks-bay-window": ["closet-1"],
        "bedroom-bay/dresser-before-closet": ["closet-1"],
        "bedroom-bay/good": ["closet-1"],
    ]

    @Test func everyBlueprintFixtureLabelIsPlacedCleanly() {
        #expect(
            Self.everyBlueprintScene.count
                == fixtureCatalog.rooms().reduce(0) { $0 + 1 + fixtureCatalog.layouts(forRoom: $1).count })
        for (name, scene) in Self.everyBlueprintScene {
            #expect(scene.unplacedLabels == Self.knownUnplaced[name] ?? [], "\(name): \(scene.unplacedLabels)")
        }
    }
}
