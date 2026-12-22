import Foundation
import Testing

@testable import AtelierCore

/// Closets and the items in them, drawn in the blueprint look and left out of the classic one (decision 1318).
struct ClosetDrawingTests {
    static let blueprint = PlanOptions(look: .blueprint)
    /// 3 m along wall-2 and 2 m across it.
    static let label = "closet-1 · 9′ 10″ × 6′ 6½″"

    /// The hall's own dresser, against wall-1, and `dresser-9` in the closet: inside it at x = 7.895, through its far
    /// wall at x = 8.0, a hard containment failure.
    static func layout(closetDresserX: Double? = 7.895) -> Layout {
        var roomDresser = ClosetSamples.dresser(at: Vec2(x: 3, z: 2.775))
        roomDresser.id = "dresser-1"
        roomDresser.name = "dresser-1"
        roomDresser.yawDegrees = 180
        let closetDresser = closetDresserX.map { ClosetSamples.dresser(at: Vec2(x: $0, z: 1.5)) }
        return makeLayout(items: [roomDresser] + [closetDresser].compactMap { $0 }, roomID: "hall")
    }

    static func scene(
        _ room: Room = ClosetSamples.hallWithCloset(), _ layout: Layout? = nil, options: PlanOptions = blueprint
    ) -> PlanScene {
        PlanSceneBuilder.build(
            room: room, layout: layout, report: layout.map { RuleCatalog.standard.evaluate(room: room, layout: $0) },
            options: options)
    }

    /// The hall with one closet behind its north wall (z = 0), 0.6 m deep and 1.8 m wide, through a sliding door.
    static func hallWithNorthCloset() throws -> Room {
        var room = ClosetSamples.hall()
        room.openings.append(
            Opening(
                id: "door-8", kind: .closetDoor, wallID: "wall-3", offset: 2.5, width: 1.2, sillHeight: 0,
                height: 2.03, swing: DoorSwing(style: .sliding)))
        room.closets = [
            Closet(
                id: "closet-1",
                outline: [Vec2(x: 2, z: -0.12), Vec2(x: 3.8, z: -0.12), Vec2(x: 3.8, z: -0.72), Vec2(x: 2, z: -0.72)],
                ceilingHeight: 2.44, openingIDs: ["door-8"])
        ]
        return try room.validated()
    }

    static func box(_ points: [PlanScene.Point]) -> PlanScene.Rect {
        PlanScene.Rect(
            minX: points.map(\.x).min() ?? 0, minY: points.map(\.y).min() ?? 0, maxX: points.map(\.x).max() ?? 0,
            maxY: points.map(\.y).max() ?? 0)
    }

    static func polygons(_ scene: PlanScene, _ style: PlanScene.StyleClass) -> [[PlanScene.Point]] {
        scene.elements.compactMap { element in
            guard element.style == style, case .polygon(let points) = element.shape else { return nil }
            return points
        }
    }

    static func textBox(_ element: PlanScene.Element) -> PlanScene.Rect? {
        switch element.shape {
        case .text(let lines, let position, let anchor, let size, _):
            PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: size, monospaced: true)
        case .verticalText(let lines, let position, let anchor, let size, _):
            PlanScene.verticalTextBox(lines: lines, at: position, anchor: anchor, fontSize: size, monospaced: true)
        default: nil
        }
    }

    static func closetBox(_ scene: PlanScene, _ closet: Closet) throws -> PlanScene.Rect {
        let frame = try #require(scene.frame)
        return box(closet.outline.map(frame.scenePoint))
    }

    // MARK: The classic look

    @Test(arguments: [7.895, 8.0])
    func theClassicSceneIgnoresClosetsAndTheirItems(closetDresserX: Double) throws {
        let room = ClosetSamples.hallWithCloset()
        var bare = room
        bare.closets = nil
        let layout = Self.layout(closetDresserX: closetDresserX)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        #expect(report.isValid == (closetDresserX < 7.9))
        for clearances in PlanOptions.ClearanceDisplay.allCases {
            // Without the title, whose verdict and score stay the whole layout's (decision 1317).
            let options = PlanOptions(showClearances: clearances, showTitle: false)
            let drawn = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: options)
            let expected = Self.scene(bare, Self.layout(closetDresserX: nil), options: options)
            #expect(drawn == expected, "\(clearances)")
            #expect(SVGPlanWriter.svg(drawn) == SVGPlanWriter.svg(expected), "\(clearances)")
        }

        func isVerdict(_ element: PlanScene.Element) -> Bool {
            element.shape.textLines?.first?.contains("soft score") == true
        }
        let titled = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        let expected = Self.scene(bare, Self.layout(closetDresserX: nil), options: PlanOptions())
        #expect(titled.elements.filter { !isVerdict($0) } == expected.elements.filter { !isVerdict($0) })
        let verdict = try #require(titled.elements.first(where: isVerdict)?.shape.textLines?.first)
        #expect(verdict.hasPrefix(report.isValid ? "VALID" : "INVALID, fails Inside the room"))
        #expect(verdict.hasSuffix(String(format: "%.2f", report.softScore)))
    }

    // MARK: The blueprint look

    @Test func theBlueprintSceneDrawsTheClosetAndItsItem() throws {
        let room = ClosetSamples.hallWithCloset()
        let closet = try #require(room.closet("closet-1"))
        let scene = Self.scene(room, Self.layout())
        let frame = try #require(scene.frame)
        let corners = closet.outline.map(frame.scenePoint)
        #expect(Self.polygons(scene, .closetFloor) == [corners])
        #expect(Self.polygons(scene, .closetWall) == [corners])
        #expect(scene.elements.filter { $0.style == .closetWall }.count == 1)
        let label = try #require(scene.elements.first { $0.shape.textLines == [Self.label] })
        #expect(label.halo == .closetFloor)
        let labelBox = try #require(Self.textBox(label))
        #expect(try Self.closetBox(scene, closet).contains(labelBox))
        let item = try #require(scene.elements.first { $0.style == .item && $0.subject == "dresser-9" })
        guard case .polygon(let points) = item.shape else {
            Issue.record("The closet's dresser is not a polygon.")
            return
        }
        #expect(try Self.closetBox(scene, closet).expanded(by: 1e-6).contains(Self.box(points)))
        #expect(scene.elements.contains { $0.style == .itemFront && $0.subject == "dresser-9" })
    }

    @Test func aClosetItemsHardFailureIsDrawnInTheCloset() throws {
        let room = ClosetSamples.hallWithCloset()
        let closet = try #require(room.closet("closet-1"))
        let scene = Self.scene(room, Self.layout(closetDresserX: 8.0))
        let closetBox = try Self.closetBox(scene, closet)
        let outline = try #require(
            scene.elements.first { $0.style == .violation && $0.subject == "dresser-9" })
        guard case .polygon(let points) = outline.shape else {
            Issue.record("The failing dresser's outline is not a polygon.")
            return
        }
        let center = Self.box(points).center
        #expect(closetBox.minX < center.x && center.x < closetBox.maxX)
        #expect(closetBox.minY < center.y && center.y < closetBox.maxY)
        let name = RuleCatalog.displayName(of: "containment")
        #expect(
            scene.elements.contains {
                $0.style == .violationTag && $0.subject == "dresser-9"
                    && $0.shape.textLines?.first?.hasPrefix(name) == true
            })
        #expect(scene.unplacedLabels.isEmpty, "\(scene.unplacedLabels)")
    }

    @Test func theFrameGrowsToHoldTheClosetInBlueprintOnly() {
        let room = ClosetSamples.hallWithCloset()
        var bare = room
        bare.closets = nil
        let classic = PlanOptions()
        #expect(Self.scene(room, options: classic).bounds == Self.scene(bare, options: classic).bounds)
        let grown = Self.scene(room).bounds
        let plain = Self.scene(bare).bounds
        #expect(abs(grown.width - plain.width - 212) < 1e-6)
        #expect(grown.height == plain.height)
        // The top ruler spans the closet too.
        let numbers = Self.scene(room).elements.filter { $0.style == .ruler }.compactMap(\.shape.textLines)
        #expect(numbers.contains(["8"]))
    }

    @Test func aClosetBehindTheNorthWallMovesTheOrigin() throws {
        let room = try Self.hallWithNorthCloset()
        let scene = Self.scene(room)
        let frame = try #require(scene.frame)
        #expect(frame.origin == Vec2(x: 0, z: -0.72))
        #expect(frame == PlanFrame(room: room, options: Self.blueprint))
        for corner in try #require(room.closets?.first).outline + room.outline {
            #expect(frame.roomPoint(frame.scenePoint(corner)).distance(to: corner) < 1e-9)
            let drawn = frame.scenePoint(corner)
            #expect(drawn.x >= 0 && drawn.y >= 0 && drawn.x <= scene.bounds.width && drawn.y <= scene.bounds.height)
        }
        #expect(PlanFrame(room: room, options: PlanOptions()).origin == .zero)
    }

    @Test func theClosetFloorIsDrawnUnderTheWalls() throws {
        let scene = Self.scene(ClosetSamples.hallWithCloset(), Self.layout())
        let styles = scene.elements.map(\.style)
        let floor = try #require(styles.firstIndex(of: .floor))
        #expect(styles[floor + 1] == .closetFloor)
        let closetWall = try #require(styles.firstIndex(of: .closetWall))
        #expect(closetWall < (try #require(styles.firstIndex(of: .wall))))
        #expect((try #require(styles.firstIndex(of: .item))) < closetWall)
    }

    @Test func theWallsDimensionClearsItsCloset() throws {
        let scene = Self.scene()
        let frame = try #require(scene.frame)
        // Behind wall-2 the closet ends at x = 8.12; its line runs 0.45 m past that, the others where they always do.
        let line = try #require(BlueprintLabelTests.dimensionLine(scene, "wall-2"))
        #expect(abs(line.0.x - frame.scenePoint(Vec2(x: 8.57, z: 0)).x) < 1e-6)
        #expect(abs(line.1.x - line.0.x) < 1e-6)
        let other = try #require(BlueprintLabelTests.dimensionLine(scene, "wall-3"))
        #expect(abs(other.0.y - frame.scenePoint(Vec2(x: 0, z: -0.45)).y) < 1e-6)
        let edge = frame.scenePoint(Vec2(x: 8.12, z: 0)).x
        let texts = scene.elements.filter { $0.subject == "wall-2" && $0.shape.textLines != nil }
        #expect(texts.count == 2)
        #expect(texts.compactMap(Self.textBox).allSatisfy { $0.minX > edge })
        // With no dimension lines, the wall's ID clears the closet too.
        let bare = Self.scene(options: PlanOptions(showDimensions: false, look: .blueprint))
        let id = try #require(bare.elements.first { $0.shape.textLines == ["wall-2"] })
        #expect(try #require(Self.textBox(id)).minX > edge)
    }

    @Test func noLabelIsUnplaced() throws {
        for scene in [
            Self.scene(), Self.scene(ClosetSamples.hallWithCloset(), Self.layout()),
            Self.scene(ClosetSamples.hallWithCloset(), Self.layout(closetDresserX: 8.0)),
            Self.scene(try Self.hallWithNorthCloset(), Self.layout(closetDresserX: nil)),
        ] {
            #expect(scene.unplacedLabels.isEmpty, "\(scene.unplacedLabels)")
        }
    }

    @Test func aDoorsLabelStaysOutOfItsClosetsOutline() throws {
        let room = try Self.hallWithNorthCloset()
        let scene = Self.scene(room)
        let closetBox = try Self.closetBox(scene, try #require(room.closet("closet-1")))
        let door = try #require(scene.elements.first { $0.subject == "door-8" && $0.shape.textLines != nil })
        #expect(closetBox.contains(try #require(Self.textBox(door))))
        #expect(door.shape.textLines == ["door-8 · 3′ 11″"])
        // Two doors into one closet are both labeled inside it.
        let hall = Self.scene(ClosetSamples.hallWithCloset(), Self.layout())
        let hallCloset = try Self.closetBox(hall, ClosetSamples.hallCloset())
        for id in ["door-6", "door-7"] {
            let label = try #require(hall.elements.first { $0.subject == id && $0.shape.textLines != nil })
            #expect(hallCloset.contains(try #require(Self.textBox(label))), "\(id)")
        }
    }

    @Test func aClosetsLeaderStartsOnItsFloor() throws {
        var room = try Self.hallWithNorthCloset()
        room.closets?[0].name = "Made-up linen closet"
        var rack = ClosetSamples.dresser(at: Vec2(x: 2.9, z: -0.495))
        rack.yawDegrees = 0
        let scene = Self.scene(room, makeLayout(items: [rack], roomID: "hall"))
        let dot = try #require(
            scene.elements.compactMap { element -> PlanScene.Point? in
                guard element.subject == "closet-1", case .circle(let center, _) = element.shape else { return nil }
                return center
            }.first)
        let start = try #require(scene.frame).roomPoint(dot)
        #expect(try #require(room.closets?.first).polygon.contains(start))
        #expect(!rack.footprint.shape.contains(start))
    }

    @Test func aNamedClosetIsLabeledByItsName() {
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].name = "Linen closet"
        let texts = Self.scene(room).elements.compactMap(\.shape.textLines).flatMap { $0 }
        #expect(texts.contains("Linen closet · 9′ 10″ × 6′ 6½″"))
        #expect(!texts.contains { $0.contains("closet-1") })
    }

    // MARK: The themes

    @Test func theClosetStylesComeFromTheFloorAndTheWall() throws {
        for (name, theme) in BlueprintLookTests.everyTheme {
            let floor = try #require(theme.style(.floor).fill)
            let closet = try #require(theme.style(.closetFloor).fill)
            for channel in [\PlanTheme.Color.red, \.green, \.blue] {
                let middle = Double(floor[keyPath: channel] + theme.background[keyPath: channel]) / 2
                #expect(abs(Double(closet[keyPath: channel]) - middle) <= 0.5, "\(name)")
            }
            #expect(theme.halo(on: .closetFloor) == closet, "\(name)")
            let wall = theme.style(.closetWall)
            #expect(wall.stroke == theme.style(.wall).stroke, "\(name)")
            #expect(abs(wall.lineWidth - theme.style(.wall).lineWidth * 0.6) < 1e-9, "\(name)")
            #expect(wall.fill == nil, "\(name)")
        }
    }
}
