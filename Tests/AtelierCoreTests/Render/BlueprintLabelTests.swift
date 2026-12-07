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
        // armchair-1 stands partly on rug-1, its label over both.
        let chair = Self.texts(scene, "armchair-1")
        #expect(chair.first?.halo == .item)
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
    static let knownUnplaced: [String: [String]] = [:]

    @Test func everyBlueprintFixtureLabelIsPlacedCleanly() {
        #expect(
            Self.everyBlueprintScene.count
                == fixtureCatalog.rooms().reduce(0) { $0 + 1 + fixtureCatalog.layouts(forRoom: $1).count })
        for (name, scene) in Self.everyBlueprintScene {
            #expect(scene.unplacedLabels == Self.knownUnplaced[name] ?? [], "\(name): \(scene.unplacedLabels)")
        }
    }

    // MARK: Walls and openings (decision 408)

    /// The center of a text element's box.
    static func center(_ element: PlanScene.Element, in scene: PlanScene) -> PlanScene.Point? {
        switch element.shape {
        case .text(let lines, let position, let anchor, let fontSize, _):
            let box = PlanScene.textBox(
                lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: scene.look == .blueprint)
            return PlanScene.Point(x: (box.minX + box.maxX) / 2, y: (box.minY + box.maxY) / 2)
        case .verticalText(let lines, let position, let anchor, let fontSize, _):
            let box = PlanScene.verticalTextBox(
                lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: scene.look == .blueprint)
            return PlanScene.Point(x: (box.minX + box.maxX) / 2, y: (box.minY + box.maxY) / 2)
        default: return nil
        }
    }

    /// The wall's dimension line: the longest `.dimension` polyline with its subject.
    static func dimensionLine(_ scene: PlanScene, _ wall: String) -> (PlanScene.Point, PlanScene.Point)? {
        scene.elements.compactMap { element -> (PlanScene.Point, PlanScene.Point)? in
            guard element.style == .dimension, element.subject == wall, case .polyline(let points) = element.shape,
                points.count == 2
            else { return nil }
            return (points[0], points[1])
        }.max { hypot($0.1.x - $0.0.x, $0.1.y - $0.0.y) < hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    static func distance(_ point: PlanScene.Point, toLine line: (PlanScene.Point, PlanScene.Point)) -> Double {
        let (a, b) = line
        let dx = b.x - a.x
        let dy = b.y - a.y
        return abs(dy * (point.x - a.x) - dx * (point.y - a.y)) / hypot(dx, dy)
    }

    @Test func aWallLabelRidesItsDimensionLine() throws {
        let scene = try Self.scene("living-rect", "good")
        let line = try #require(Self.dimensionLine(scene, "wall-4"))
        let texts = Self.texts(scene, "wall-4")
        #expect(texts.count == 2)
        let id = try #require(texts.first { $0.shape.textLines == ["wall-4"] })
        let length = try #require(texts.first { $0.shape.textLines != ["wall-4"] })
        #expect(id.style == .dimension)
        #expect(length.style == .label)
        if case .text(_, _, _, _, let bold) = length.shape { #expect(bold) } else { Issue.record("not text") }
        for text in [id, length] {
            let center = try #require(Self.center(text, in: scene))
            #expect(Self.distance(center, toLine: line) < 0.5)
        }
        let breaks = scene.elements.filter { $0.style == .dimensionBreak && $0.subject == "wall-4" }
        #expect(breaks.count == 1)
        if case .polygon(let points) = breaks.first?.shape {
            let minX = points.map(\.x).min()!
            let maxX = points.map(\.x).max()!
            for text in [id, length] {
                let center = try #require(Self.center(text, in: scene))
                #expect(center.x > minX && center.x < maxX)
            }
        }
    }

    @Test func aVerticalWallsLabelIsTurned() throws {
        let scene = try Self.scene("living-rect", "good")
        let texts = Self.texts(scene, "wall-1")
        #expect(texts.count == 2)
        for text in texts {
            guard case .verticalText = text.shape else {
                Issue.record("wall-1's label is not turned: \(text.shape)")
                continue
            }
        }
    }

    @Test func anAngledWallFallsBackOutside() throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        let scene = try Self.scene("bedroom-bay", nil)
        let angled = room.walls.filter { SceneBuilder.orientation(of: $0.segment.direction) == .angled }
        #expect(!angled.isEmpty)
        for wall in angled {
            let texts = Self.texts(scene, wall.id)
            #expect(texts.count == 1, "\(wall.id)")
            #expect(texts.first?.shape.textLines == [wall.id, Length.feetAndInches(wall.length)])
            if case .text = texts.first?.shape {} else { Issue.record("\(wall.id) is not horizontal text") }
            #expect(!scene.elements.contains { $0.style == .dimensionBreak && $0.subject == wall.id })
        }
    }

    @Test func aShortWallFallsBackOutside() throws {
        // A 0.5 m jog: its dimension line, 50 scene units, is shorter than the pair plus 12.
        let outline = [
            Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 2, z: 3), Vec2(x: 2, z: 3.5),
            Vec2(x: 0, z: 3.5),
        ]
        let room = try makeRoom(outline: outline).validated()
        let short = try #require(room.walls.first { abs($0.length - 0.5) < 1e-9 })
        let scene = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: Self.blueprint)
        let texts = Self.texts(scene, short.id)
        #expect(texts.count == 1)
        #expect(texts.first?.shape.textLines == [short.id, Length.feetAndInches(short.length)])
        #expect(!scene.elements.contains { $0.style == .dimensionBreak && $0.subject == short.id })
    }

    @Test func theDimensionLineIsFortyFiveCentimetersOut() throws {
        let scene = try Self.scene("living-rect", nil)
        let line = try #require(Self.dimensionLine(scene, "wall-4"))
        // wall-4 runs along z = 0 at the top of the room; its line is 0.45 m above.
        let wallZ = scene.frame!.scenePoint(Vec2(x: 0, z: 0)).y
        #expect(abs((wallZ - line.0.y) - 0.45 * scene.frame!.pixelsPerMeter) < 1e-6)
        let classic = PlanSceneBuilder.build(
            room: try fixtureCatalog.room("living-rect"), layout: nil, report: nil, options: PlanOptions())
        let classicLine = try #require(Self.dimensionLine(classic, "wall-4"))
        #expect(abs((wallZ - classicLine.0.y) - 0.15 * classic.frame!.pixelsPerMeter) < 1e-6)
    }

    @Test func anOpeningLabelCarriesItsWidth() throws {
        var opening = Opening(
            id: "door-1", kind: .door, wallID: "wall-1", offset: 0, width: 0.9144, sillHeight: 0, height: 2)
        #expect(SceneBuilder.openingText(opening) == "door-1 · 3′ 0″")
        opening.id = "entry"
        #expect(SceneBuilder.openingText(opening) == "DOOR entry · 3′ 0″")
    }

    @Test func theKindWordIsDroppedWhenTheIDSaysIt() throws {
        let scene = try Self.scene("living-rect", nil)
        let window = try #require(Self.texts(scene, "window-1").first?.shape.textLines?.first)
        #expect(window.hasPrefix("window-1 · "))
        let closet = Opening(
            id: "closet-1", kind: .closetDoor, wallID: "wall-1", offset: 0, width: 0.6096, sillHeight: 0, height: 2)
        #expect(SceneBuilder.openingText(closet) == "closet-1 · 2′ 0″")
        let passage = Opening(
            id: "arch", kind: .passage, wallID: "wall-1", offset: 0, width: 0.6096, sillHeight: 0, height: 2)
        #expect(SceneBuilder.openingText(passage) == "PASSAGE arch · 2′ 0″")
    }

    @Test func anOpeningLabelSitsBetweenTheWallAndTheDimensionLine() throws {
        let scene = try Self.scene("living-rect", nil)
        let room = try fixtureCatalog.room("living-rect")
        let door = try #require(room.openings.first { $0.id == "door-1" })
        let wall = try #require(room.walls.first { $0.id == door.wallID })
        let line = try #require(Self.dimensionLine(scene, wall.id))
        let text = try #require(Self.texts(scene, "door-1").first)
        let center = try #require(Self.center(text, in: scene))
        let wallLine = (scene.frame!.scenePoint(wall.start), scene.frame!.scenePoint(wall.end))
        let fromWall = Self.distance(center, toLine: wallLine)
        let fromLine = Self.distance(center, toLine: line)
        let ppm = scene.frame!.pixelsPerMeter
        #expect(abs(fromWall - 0.2 * ppm) < 1e-6)
        #expect(abs(fromLine - 0.25 * ppm) < 1e-6)
        #expect(text.style == .dimension)
    }

    @Test func classicWallLabelsAreUnchanged() throws {
        let scene = PlanSceneBuilder.build(
            room: try fixtureCatalog.room("living-rect"), layout: nil, report: nil, options: PlanOptions())
        let texts = Self.texts(scene, "wall-4")
        #expect(texts.count == 1)
        #expect(texts.first?.shape.textLines == ["wall-4", "14′ 0″"])
        #expect(texts.first?.style == .label)
        #expect(!scene.elements.contains { $0.style == .dimensionBreak })
        #expect(Self.texts(scene, "door-1").first?.shape.textLines == ["DOOR door-1"])
    }

    @Test func theBreakIsDrawnAfterTheLinesAndBeforeTheText() throws {
        let scene = try Self.scene("living-rect", "good")
        let elements = scene.elements
        let lastLine = try #require(elements.lastIndex { $0.style == .dimension && $0.shape.textLines == nil })
        let firstBreak = try #require(elements.firstIndex { $0.style == .dimensionBreak })
        let lastBreak = try #require(elements.lastIndex { $0.style == .dimensionBreak })
        let firstPair = try #require(elements.firstIndex { $0.subject == "wall-4" && $0.shape.textLines != nil })
        #expect(lastLine < firstBreak)
        #expect(lastBreak < firstPair)
    }

    @Test func theLabelHelpersReadTurnedText() throws {
        let scene = try Self.scene("living-rect", "good")
        #expect(scene.labels(for: "wall-1").count == 2)
    }

    @Test func turnedTextBoxesAreTallerThanWide() {
        let box = PlanScene.verticalTextBox(
            lines: ["wall-1"], at: PlanScene.Point(x: 50, y: 50), anchor: .start, fontSize: 10.5, monospaced: true)
        #expect(box.maxY - box.minY > box.maxX - box.minX)
        // Anchored at its start, a turned text runs up the page from its position.
        #expect(abs(box.maxY - 50) < 1e-9)
    }

    // MARK: Items (decision 409)

    /// Whether the scene draws a leader for `subject`: a `.label` polyline with its subject.
    static func hasLeader(_ scene: PlanScene, _ subject: String) -> Bool {
        scene.elements.contains { element in
            guard element.style == .label, element.subject == subject, case .polyline = element.shape else {
                return false
            }
            return true
        }
    }

    @Test func aSmallItemsLabelSitsBesideItWithoutALeader() throws {
        let scene = try Self.scene("living-rect", "good")
        for item in ["plant-1", "coffee-table-1"] {
            #expect(Self.texts(scene, item).count == 1, "\(item)")
            #expect(!Self.hasLeader(scene, item), "\(item)")
        }
    }

    @Test func aCrowdedSmallItemStillGetsALeader() throws {
        // living-rect/good's side table stands between the sofa, the armchair, the plant and the wall, with a lamp
        // on it: no spot beside it is clear.
        let scene = try Self.scene("living-rect", "good")
        #expect(Self.hasLeader(scene, "side-table-1"))
        #expect(Self.hasLeader(scene, "table-lamp-1"))
    }

    @Test func theInsideRuleIsTwoFeet() throws {
        let room = try makeRoom(outline: rectangle(width: 4, depth: 4).vertices).validated()
        let chair = makeItem(id: "chair-1", width: 1.2, depth: 0.55, position: Vec2(x: 2, z: 2))
        let layout = try makeLayout(items: [chair], roomID: room.id).validated(in: room)
        let classic = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        let blueprint = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: Self.blueprint)
        let box = chair.footprint.corners.map { classic.frame!.scenePoint($0) }
        let inside = { (scene: PlanScene) -> Bool in
            guard let label = Self.texts(scene, "chair-1").first, let center = Self.center(label, in: scene) else {
                return false
            }
            return center.x > box.map(\.x).min()! && center.x < box.map(\.x).max()!
                && center.y > box.map(\.y).min()! && center.y < box.map(\.y).max()!
        }
        #expect(inside(classic))
        #expect(!inside(blueprint))
        #expect(!Self.hasLeader(blueprint, "chair-1"))
    }

    @Test func theBlueprintFrontMarkerIsTheTriangle() throws {
        let scene = try Self.scene("living-rect", "good")
        let fronts = scene.elements.filter { $0.style == .itemFront }
        #expect(!fronts.isEmpty)
        for front in fronts {
            if case .polygon = front.shape {} else { Issue.record("a front marker that is not the triangle: \(front)") }
        }
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        #expect(fronts.count == layout.items.filter(\.kind.hasFront).count)
    }

    @Test func theCeilingLightIsAFixtureSymbol() throws {
        let blueprint = try Self.scene("living-rect", "good")
        let symbol = blueprint.elements.filter { $0.subject == "ceiling-light-1" && $0.shape.textLines == nil }
            .filter { $0.style != .label }
        #expect(symbol.count == 3)
        #expect(symbol.allSatisfy { $0.style == .ceilingFixture })
        let classic = try Self.scene("living-rect", "good", options: PlanOptions())
        let classicSymbol = classic.elements.filter {
            $0.subject == "ceiling-light-1" && $0.shape.textLines == nil && $0.style != .label
        }
        #expect(classicSymbol.allSatisfy { $0.style == .raisedItem })
    }
}
