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
        // Its two doorways leave two lines of the outline (decision 1435).
        #expect(Self.polygons(scene, .closetWall).isEmpty)
        #expect(scene.elements.filter { $0.style == .closetWall && $0.subject == "closet-1" }.count == 2)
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
        // And its line crosses no other label.
        let line = try #require(
            scene.elements.compactMap { element -> Segment? in
                guard element.subject == "closet-1", case .polyline(let points) = element.shape, points.count == 2
                else { return nil }
                return Segment(a: Vec2(x: points[0].x, z: points[0].y), b: Vec2(x: points[1].x, z: points[1].y))
            }.first)
        for element in scene.elements where element.subject != "closet-1" {
            guard let box = Self.textBox(element) else { continue }
            #expect(!LabelPlacer.crosses(line, box), "\(element.shape)")
        }
    }

    /// The second place for a door's label: beyond the closet, when what stands inside leaves no spot.
    @Test func aDoorsLabelGoesBeyondAFullCloset() throws {
        let room = try Self.hallWithNorthCloset()
        var shelves = ClosetSamples.dresser(at: Vec2(x: 2.9, z: -0.42))
        shelves.size = ItemSize(width: 1.7, depth: 0.56, height: 0.8)
        shelves.yawDegrees = 0
        let scene = Self.scene(room, makeLayout(items: [shelves], roomID: "hall"))
        let frame = try #require(scene.frame)
        let door = try #require(scene.elements.first { $0.subject == "door-8" && $0.shape.textLines != nil })
        let box = try #require(Self.textBox(door))
        // Centered 0.2 m past the closet's far face, short of the wall's dimension line.
        #expect(abs(frame.roomPoint(box.center).z - -0.92) < 1e-6)
        #expect(box.maxY < frame.scenePoint(Vec2(x: 0, z: -0.72)).y)
        #expect(box.minY > frame.scenePoint(Vec2(x: 0, z: -1.17)).y)
        #expect(!scene.unplacedLabels.contains("door-8"))
    }

    /// A room that wraps three sides of a closet: the closet stands in a bay, so past it from either of the bay's side
    /// walls is the room again.
    @Test(arguments: [true, false])
    func aClosetInABayPushesNothingIntoTheRoom(showDimensions: Bool) throws {
        let outline = [
            Vec2(x: 0, z: 4), Vec2(x: 6, z: 4), Vec2(x: 6, z: -0.1), Vec2(x: 4.1, z: -0.1), Vec2(x: 4.1, z: 0.7),
            Vec2(x: 1.9, z: 0.7), Vec2(x: 1.9, z: -0.1), Vec2(x: 0, z: -0.1),
        ]
        var room = ClosetSamples.hall()
        room.outline = outline
        room.walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.44)
        }
        room.openings = [
            Opening(id: "door-1", kind: .door, wallID: "wall-1", offset: 1, width: 0.9, sillHeight: 0, height: 2.03),
            Opening(
                id: "door-2", kind: .closetDoor, wallID: "wall-5", offset: 0.5, width: 1.2, sillHeight: 0,
                height: 2.03, swing: DoorSwing(style: .sliding)),
        ]
        room.closets = [
            Closet(
                id: "closet-1",
                outline: [Vec2(x: 2, z: 0), Vec2(x: 2, z: 0.6), Vec2(x: 4, z: 0.6), Vec2(x: 4, z: 0)],
                ceilingHeight: 2.44, openingIDs: ["door-2"])
        ]
        room = try room.validated()
        let scene = Self.scene(room, options: PlanOptions(showDimensions: showDimensions, look: .blueprint))
        let frame = try #require(scene.frame)
        let wallIDs = Set(room.walls.map(\.id))
        var checked = 0
        for element in scene.elements where wallIDs.contains(element.subject ?? "") {
            let shape: ConvexShape
            if case .polyline(let points) = element.shape, element.style == .dimension, points.count == 2 {
                let ends = points.map(frame.roomPoint)
                let middle = (ends[0] + ends[1]) * 0.5
                // A tick may stand on the outline where a line ends at a corner, but nothing is inside it.
                let isInside =
                    room.outlinePolygon.contains(middle)
                    && room.outlinePolygon.distanceToBoundary(from: middle) > 1e-6
                #expect(!isInside, "\(element.subject ?? ""): line at \(ends)")
                checked += 1
                continue
            } else if let box = Self.textBox(element) {
                shape = ConvexShape(vertices: box.corners.map(frame.roomPoint))
            } else {
                continue
            }
            #expect(!room.outlinePolygon.overlaps(shape), "\(element.subject ?? ""): \(element.shape)")
            checked += 1
        }
        #expect(checked >= room.walls.count)
        // The wall with the closet's door still clears it: 0.7 m to the closet's far face, and 0.45 m more.
        if showDimensions {
            let line = try #require(BlueprintLabelTests.dimensionLine(scene, "wall-5"))
            #expect(abs(frame.roomPoint(line.0).z - -0.45) < 1e-6)
        }
    }

    @Test func aNamedClosetIsLabeledByItsName() {
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].name = "Linen closet"
        let texts = Self.scene(room).elements.compactMap(\.shape.textLines).flatMap { $0 }
        #expect(texts.contains("Linen closet · 9′ 10″ × 6′ 6½″"))
        #expect(!texts.contains { $0.contains("closet-1") })
    }

    // MARK: The outline's doorways (decision 1435)

    /// Each line drawn of the closet's outline, in room meters.
    static func outlineLines(_ scene: PlanScene, _ closetID: String) throws -> [[Vec2]] {
        let frame = try #require(scene.frame)
        return try scene.elements.filter { $0.style == .closetWall && $0.subject == closetID }.map { element in
            guard case .polyline(let points) = element.shape else {
                throw OutlineError.closed
            }
            return points.map(frame.roomPoint)
        }
    }

    enum OutlineError: Error { case closed }

    static func isDrawn(_ point: Vec2, on lines: [[Vec2]]) -> Bool {
        lines.contains { line in
            zip(line, line.dropFirst()).contains { Segment(a: $0, b: $1).distance(to: point) < 0.01 }
        }
    }

    static func expectLine(_ line: [Vec2], _ expected: [Vec2], sourceLocation: SourceLocation = #_sourceLocation) {
        let matches = line.count == expected.count && zip(line, expected).allSatisfy { $0.distance(to: $1) < 1e-6 }
        #expect(matches, "\(line)", sourceLocation: sourceLocation)
    }

    /// An L-shaped room with a closet in its notch, 0.1 m behind the two walls that meet there: `closetDoor-1` leads
    /// into the closet's south face and `passage-1` into its west one.
    static func roomWithNotchCloset(doorOffset: Double = 0.5, passageOffset: Double = 0.6) throws -> Room {
        let outline = [
            Vec2(x: 0, z: 4), Vec2(x: 6, z: 4), Vec2(x: 6, z: 2), Vec2(x: 4, z: 2), Vec2(x: 4, z: 0), Vec2(x: 0, z: 0),
        ]
        var room = ClosetSamples.hall()
        room.outline = outline
        room.walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.44)
        }
        room.openings = [
            Opening(id: "door-1", kind: .door, wallID: "wall-1", offset: 1, width: 0.9, sillHeight: 0, height: 2.03),
            Opening(
                id: "closetDoor-1", kind: .closetDoor, wallID: "wall-3", offset: doorOffset, width: 0.8,
                sillHeight: 0, height: 2.03, swing: DoorSwing(style: .sliding)),
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-4", offset: passageOffset, width: 0.8, sillHeight: 0,
                height: 2.03),
        ]
        room.closets = [
            Closet(
                id: "closet-1",
                outline: [Vec2(x: 4.1, z: 1.9), Vec2(x: 6, z: 1.9), Vec2(x: 6, z: 0), Vec2(x: 4.1, z: 0)],
                ceilingHeight: 2.44, openingIDs: ["closetDoor-1", "passage-1"])
        ]
        return try room.validated()
    }

    @Test func theOutlineIsOpenAtItsDoorway() throws {
        // closet-1 is behind wall-3 (x = 3.66), its face at x = 3.774, its door from z = 2.14 to 3.66.
        let room = try fixtureCatalog.room("bedroom-closets")
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let lines = try Self.outlineLines(Self.scene(room, layout), "closet-1")
        #expect(lines.count == 1)
        #expect(!Self.isDrawn(Vec2(x: 3.774, z: 2.9), on: lines))
        // It turns in to the wall line on both sides, and draws every corner.
        for point in [
            Vec2(x: 3.66, z: 2.14), Vec2(x: 3.66, z: 3.66), Vec2(x: 3.774, z: 2.14), Vec2(x: 3.774, z: 3.66),
        ] + (try #require(room.closet("closet-1"))).outline {
            #expect(lines.joined().contains { $0.distance(to: point) < 1e-6 }, "\(point)")
        }
        #expect(lines.first?.count == 8)
    }

    @Test func twoDoorsOnOneFaceLeaveTheWallBetweenThem() throws {
        // door-6 is from z = 1.6 to 2.8 and door-7 from 0.2 to 1.4, on x = 6; the closet's face is x = 6.12.
        let lines = try Self.outlineLines(Self.scene(), "closet-1").sorted { $0.count < $1.count }
        #expect(lines.count == 2)
        let between = try #require(lines.first).sorted { ($0.x, $0.z) < ($1.x, $1.z) }
        Self.expectLine(
            between, [Vec2(x: 6, z: 1.4), Vec2(x: 6, z: 1.6), Vec2(x: 6.12, z: 1.4), Vec2(x: 6.12, z: 1.6)])
        #expect(lines.last?.count == 8)
        for middle in [2.2, 0.8] { #expect(!Self.isDrawn(Vec2(x: 6.12, z: middle), on: lines)) }
        #expect(Self.isDrawn(Vec2(x: 6.12, z: 1.5), on: lines))
    }

    @Test func aDoorwayAtACornerDrawsNoEmptyStretch() throws {
        // The closet ends where door-6 does, at z = 2.8.
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].outline = [
            Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 2.8), Vec2(x: 6.12, z: 2.8),
        ]
        room = try room.validated()
        let lines = try Self.outlineLines(Self.scene(room), "closet-1")
        #expect(lines.count == 2)
        for line in lines {
            #expect(zip(line, line.dropFirst()).allSatisfy { $0.distance(to: $1) > 1e-6 }, "\(line)")
        }
        // The jamb at the corner carries the closet's side straight in to the wall line.
        #expect(Self.isDrawn(Vec2(x: 6.06, z: 2.8), on: lines))
        #expect(!Self.isDrawn(Vec2(x: 6.12, z: 2.2), on: lines))
    }

    @Test func doorwaysOnTwoFacesAreBothOpen() throws {
        // closetDoor-1 is from x = 5.5 to 4.7 on z = 2, passage-1 from z = 1.4 to 0.6 on x = 4.
        let lines = try Self.outlineLines(Self.scene(try Self.roomWithNotchCloset()), "closet-1")
        #expect(lines.count == 2)
        for middle in [Vec2(x: 5.1, z: 1.9), Vec2(x: 4.1, z: 1)] { #expect(!Self.isDrawn(middle, on: lines)) }
        for drawn in [
            Vec2(x: 4.1, z: 1.9), Vec2(x: 6, z: 0), Vec2(x: 5.5, z: 1.95), Vec2(x: 4.7, z: 1.95), Vec2(x: 4.05, z: 1.4),
            Vec2(x: 4.05, z: 0.6), Vec2(x: 4.1, z: 0.3), Vec2(x: 5.8, z: 1.9),
        ] {
            #expect(Self.isDrawn(drawn, on: lines), "\(drawn)")
        }
    }

    @Test func doorwaysThatMeetAtACornerLeaveItsTwoJambs() throws {
        // Both doorways end at the closet's corner (4.1, 1.9).
        let room = try Self.roomWithNotchCloset(doorOffset: 1.1, passageOffset: 0.1)
        let lines = try Self.outlineLines(Self.scene(room), "closet-1").sorted { $0.count < $1.count }
        #expect(lines.count == 2)
        let corner = try #require(lines.first).sorted { ($0.x, $0.z) < ($1.x, $1.z) }
        Self.expectLine(corner, [Vec2(x: 4, z: 1.9), Vec2(x: 4.1, z: 1.9), Vec2(x: 4.1, z: 2)])
    }

    @Test func aClosetWhoseDoorwaysCannotBeReadKeepsItsClosedOutline() throws {
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].openingIDs = ["door-1"]
        let scene = Self.scene(room)
        let frame = try #require(scene.frame)
        let corners = try #require(room.closets?.first).outline.map(frame.scenePoint)
        #expect(Self.polygons(scene, .closetWall) == [corners])
    }

    /// The closets' labels where they were while the outline was closed: no label may use a doorway's gap.
    @Test(arguments: [
        (
            "good",
            [
                #"data-id="closetDoor-1" x="547.4" y="635.07""#, #"data-id="closetDoor-2" x="208" y="133.68""#,
                #"data-id="closet-1" x="564" y="635.07""#, #"data-id="closet-2" x="262" y="243.68""#,
            ]
        ),
        (
            "dresser-in-walk-in",
            [
                #"data-id="closetDoor-1" x="547.4" y="635.07""#, #"data-id="closetDoor-2" x="208" y="133.68""#,
                #"data-id="dresser-2" x="261" y="210.08""#, #"data-id="closet-1" x="564" y="635.07""#,
                #"data-id="closet-2" x="166" y="243.68""#,
            ]
        ),
    ])
    func noLabelMovesWhenTheOutlineOpens(variant: String, places: [String]) throws {
        let room = try fixtureCatalog.room("bedroom-closets")
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: variant)
        let texts = SVGPlanWriter.svg(Self.scene(room, layout)).components(separatedBy: "\n")
            .filter { $0.hasPrefix("<text") }
        for place in places { #expect(texts.contains { $0.contains(place) }, "\(place)") }
    }

    // MARK: What is built into a closet (decision 1812)

    /// The subjects of the elements drawn in `style`.
    private static func subjects(_ scene: PlanScene, _ style: PlanScene.StyleClass) -> [String] {
        scene.elements.filter { $0.style == style }.compactMap(\.subject)
    }

    private static func texts(_ scene: PlanScene) -> [String] {
        scene.elements.flatMap { element -> [String] in
            switch element.shape {
            case .text(let lines, _, _, _, _), .verticalText(let lines, _, _, _, _): [lines.joined(separator: " ")]
            default: []
            }
        }
    }

    @Test func theBlueprintSceneDrawsAClosetsBuiltIns() throws {
        let room = try fixtureCatalog.room("bedroom-closet-shelves")
        let scene = Self.scene(room, try fixtureCatalog.layout(room: room.id, variant: "good"))
        #expect(Self.subjects(scene, .feature) == ["shelving-2", "shelving-3", "baseCabinet-1"])
        #expect(Self.subjects(scene, .featureOverhead).compactMap { $0 } == ["shelving-1", "wallCabinet-1"])
        // The two units along the back wall are one run, with one label; the legend names the dashes.
        let texts = Self.texts(scene)
        #expect(texts.filter { $0.contains("shelving · 7′ 2½″") }.count == 1, "\(texts)")
        #expect(texts.contains("overhead"))
        #expect(scene.unplacedLabels.isEmpty, "\(scene.unplacedLabels)")
        let walkIn = try #require(room.closet("closet-2"))
        let box = try Self.closetBox(scene, walkIn)
        for points in Self.polygons(scene, .feature) {
            let drawn = Self.box(points)
            #expect(drawn.minX >= box.minX - 0.5 && drawn.maxX <= box.maxX + 0.5)
            #expect(drawn.minY >= box.minY - 0.5 && drawn.maxY <= box.maxY + 0.5)
        }
    }

    /// No run goes through a wall: a cabinet in the room, back to back with a closet's, is a run of its own.
    @Test func aRunStaysInItsCloset() throws {
        var room = try fixtureCatalog.room("bedroom-closet-shelves")
        let closets = try #require(room.closets)
        var beside = try #require(closets[1].fixedFeature("shelving-2"))
        beside.id = "shelving-9"
        beside.footprint.center = Vec2(x: 0.55, z: -1.58)
        room.fixedFeatures = [beside]
        let labels = SceneBuilder.cabinetRunLabels(in: room, closets: closets)
        #expect(
            labels.map { Set($0.run.memberIDs) }
                == [["baseCabinet-1", "wallCabinet-1"], ["shelving-2", "shelving-3"]])
    }

    @Test func theClassicLookDrawsNoBuiltInOfACloset() throws {
        let room = try fixtureCatalog.room("bedroom-closet-shelves")
        var bare = room
        bare.closets = nil
        let layout = try fixtureCatalog.layout(room: room.id, variant: "good")
        let options = PlanOptions(showTitle: false)
        #expect(Self.scene(room, layout, options: options) == Self.scene(bare, layout, options: options))
    }

    @Test func theClassicLookStillDrawsNoCloset() throws {
        let room = try fixtureCatalog.room("bedroom-closets")
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let scene = Self.scene(room, layout, options: PlanOptions())
        #expect(!scene.elements.contains { $0.style == .closetWall || $0.style == .closetFloor })
    }

    // MARK: The fixture (decision 1319)

    @Test func theClassicPlanOfTheFixtureShowsNeitherClosetNorDresser() throws {
        let room = try fixtureCatalog.room("bedroom-closets")
        func svg(_ variant: String, _ look: PlanOptions.Look) throws -> String {
            let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: variant)
            return SVGPlanWriter.svg(Self.scene(room, layout, options: PlanOptions(look: look)))
        }
        // The title names the layout, and the line under it scores the whole of it (decision 1317).
        func drawing(_ svg: String) -> [String] {
            svg.components(separatedBy: "\n").filter {
                !$0.contains("bedroom-closets — ") && !$0.contains("soft score")
            }
        }
        let classic = try svg("dresser-in-walk-in", .classic)
        let good = try svg("good", .classic)
        #expect(drawing(classic) == drawing(good))
        #expect(drawing(good).count == good.components(separatedBy: "\n").count - 2)
        #expect(!classic.contains("dresser-2") && !classic.contains("Walk-in"))
        let blueprint = try svg("dresser-in-walk-in", .blueprint)
        for text in ["closet-1 ·", "Walk-in ·", "dresser-2"] {
            #expect(blueprint.contains(text), "\(text)")
        }
    }

    /// At Compare All's scale the walk-in is narrower than its door's label, which goes past the closet's far face; at
    /// full size the label is clear of the door's swing.
    @Test(arguments: [45.0, 100])
    func aWalkInsDoorLabelIsClearOfItsClosetsOutlineAndSwing(pixelsPerMeter: Double) throws {
        let room = try fixtureCatalog.room("bedroom-closets")
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        let small = pixelsPerMeter < 100
        let scene = Self.scene(
            room, layout,
            options: PlanOptions(
                showDimensions: !small, showWallIDs: !small, showCoordinateTicks: !small,
                pixelsPerMeter: pixelsPerMeter, margin: small ? 2.5 : PlanOptions().margin, look: .blueprint))
        #expect(scene.unplacedLabels.isEmpty)
        let frame = try #require(scene.frame)
        let door = try #require(scene.elements.first { $0.subject == "closetDoor-2" && $0.shape.textLines != nil })
        let box = ConvexShape(vertices: try #require(Self.textBox(door)).corners.map(frame.roomPoint))
        let closet = try #require(room.closets?.first { $0.id == "closet-2" })
        for edge in closet.polygon.edges {
            #expect(!box.contains(edge.midpoint) && !box.edges.contains { $0.intersects(edge) })
        }
        // The square the leaf turns in, on the closet's side of the wall.
        let opening = try #require(room.opening("closetDoor-2"))
        let span = try #require(opening.segment(in: room))
        let into = try #require(opening.inwardNormal(in: room)) * -opening.width
        #expect(!ConvexShape(vertices: [span.a, span.b, span.b + into, span.a + into]).overlaps(box))
        if small {
            let far = try #require(closet.polygon.vertices.map(\.z).min())
            #expect(box.vertices.allSatisfy { $0.z < far })
        }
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
