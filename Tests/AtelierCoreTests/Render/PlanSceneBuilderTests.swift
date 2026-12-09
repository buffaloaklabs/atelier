import Foundation
import Testing

@testable import AtelierCore

struct PlanSceneBuilderTests {
    private func fixtureScene(
        _ room: String,
        _ variant: String?,
        withReport: Bool = false,
        options: PlanOptions = PlanOptions()
    ) throws -> PlanScene {
        let validRoom = try fixtureCatalog.room(room)
        let layout = try variant.map { try fixtureCatalog.layout(room: room, variant: $0) }
        let report = try withReport ? variant.map { try fixtureReport(room, $0) } : nil
        return PlanSceneBuilder.build(room: validRoom, layout: layout, report: report, options: options)
    }

    @Test func sceneContainsOneLabelPerItemWallAndOpening() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        let subjects = room.walls.map(\.id) + room.openings.map(\.id) + layout.items.map(\.id)
        for subject in subjects {
            let labels = scene.labels(for: subject)
            #expect(labels.count == 1, "\(subject) has \(labels.count) labels")
            #expect(labels.first?.lines.joined().contains(subject) == true, "\(subject)'s label is \(labels)")
        }
    }

    @Test func doorIsLabeledWithKindAndID() throws {
        let scene = try fixtureScene("living-dining-open", nil)
        #expect(scene.labels(for: "door-1").first?.lines == ["DOOR door-1"])
        #expect(scene.labels(for: "window-2").first?.lines == ["WINDOW window-2"])
        #expect(scene.labels(for: "passage-1").first?.lines == ["PASSAGE passage-1"])
        let closet = try fixtureScene("bedroom-rect", nil)
        #expect(closet.labels(for: "closet-1").first?.lines == ["CLOSET DOOR closet-1"])
    }

    @Test func plusZPointsDownThePage() throws {
        let room = makeRoom(outline: rectangle(width: 4, depth: 5).vertices)
        let layout = makeLayout(items: [
            makeItem(id: "near", position: Vec2(x: 2, z: 1)),
            makeItem(id: "far", position: Vec2(x: 2, z: 4)),
        ])
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        let svg = SVGPlanWriter.svg(scene)
        let near = try #require(svgPolygonCenter(svg, subject: "near"))
        let far = try #require(svgPolygonCenter(svg, subject: "far"))
        #expect(far.y > near.y)
        #expect(isClose(far.x, near.x, within: 0.01))
        #expect(isClose(far.y - near.y, 300, within: 0.01))
    }

    @Test func yaw90ItemFrontMarkerIsOnItsRightSide() throws {
        let room = makeRoom(outline: rectangle(width: 4, depth: 5).vertices)
        for (yaw, expected) in [(0.0, "down"), (90.0, "right"), (180.0, "up"), (270.0, "left")] {
            let item = makeItem(id: "chair", width: 0.8, depth: 0.6, position: Vec2(x: 2, z: 2), yawDegrees: yaw)
            let scene = PlanSceneBuilder.build(
                room: room, layout: makeLayout(items: [item]), report: nil, options: PlanOptions())
            let center = try #require(scene.polygons(style: .item, subject: "chair").first.map(centroid))
            let marker = try #require(scene.polygons(style: .itemFront, subject: "chair").first.map(centroid))
            let offset = PlanScene.Point(x: marker.x - center.x, y: marker.y - center.y)
            let direction =
                abs(offset.x) > abs(offset.y) ? (offset.x > 0 ? "right" : "left") : (offset.y > 0 ? "down" : "up")
            #expect(direction == expected, "yaw \(yaw)")
        }
    }

    @Test func violationsAreDrawnOnlyWhenReportHasFailures() throws {
        let broken = try fixtureScene("living-rect", "chair-in-door-swing", withReport: true)
        #expect(!broken.elements(style: .violation).isEmpty)
        #expect(broken.polygons(style: .violation, subject: "armchair-1").count == 1)

        let good = try fixtureScene("living-rect", "good", withReport: true)
        #expect(good.elements(style: .violation).isEmpty)

        let unchecked = try fixtureScene("living-rect", "chair-in-door-swing")
        #expect(unchecked.elements(style: .violation).isEmpty)
        #expect(unchecked.elements(style: .clearance).isEmpty)
    }

    @Test func clearancesAndWalkwaysFollowTheOption() throws {
        // By default only findings that did not pass show their clearances and walkways.
        let good = try fixtureScene("living-rect", "good", withReport: true)
        #expect(good.elements(style: .clearance).isEmpty)
        #expect(good.elements(style: .walkway).isEmpty)
        let everything = try fixtureScene(
            "living-rect", "good", withReport: true, options: PlanOptions(showClearances: .all))
        #expect(!everything.elements(style: .clearance).isEmpty)
        #expect(!everything.elements(style: .walkway).isEmpty)
        let nothing = try fixtureScene(
            "living-rect", "chair-in-door-swing", withReport: true, options: PlanOptions(showClearances: .none))
        #expect(nothing.elements(style: .clearance).isEmpty)
        #expect(!nothing.elements(style: .violation).isEmpty)

        let narrow = try fixtureScene("living-rect", "walkway-20-inches", withReport: true)
        #expect(!narrow.elements(style: .walkway).isEmpty)
        let swing = try fixtureScene("living-rect", "chair-in-door-swing", withReport: true)
        #expect(!swing.elements(style: .clearance).isEmpty)
    }

    @Test func legendNamesEachOverlayKindDrawn() throws {
        let names = ["clearance zone", "walkway", "hard failure", "soft failure"]
        func legend(_ scene: PlanScene) -> [String] {
            scene.allText.filter { names.contains($0) }
        }
        #expect(try legend(fixtureScene("living-rect", "good", withReport: true)).isEmpty)
        #expect(try legend(fixtureScene("living-rect", "chair-in-door-swing")).isEmpty)
        #expect(
            try legend(fixtureScene("living-rect", "chair-in-door-swing", withReport: true))
                == ["clearance zone", "hard failure", "soft failure"])
        #expect(
            try legend(fixtureScene("living-rect", "walkway-20-inches", withReport: true))
                == ["clearance zone", "walkway", "hard failure", "soft failure"])
        #expect(try legend(fixtureScene("living-rect", "rug-too-small", withReport: true)) == ["soft failure"])
        #expect(
            try legend(
                fixtureScene("living-rect", "good", withReport: true, options: PlanOptions(showClearances: .all)))
                == ["clearance zone", "walkway"])
    }

    @Test(arguments: [Vec2(x: -103.5, z: -103.5), Vec2(x: 996, z: 996), Vec2(x: 996, z: -103.5)])
    func rulerLabelsFitOnTheCanvasFarFromTheOrigin(corner: Vec2) {
        let outline = rectangle(width: 4, depth: 4).vertices.map { $0 + corner }
        for pixelsPerMeter in [40.0, 100] {
            let scene = PlanSceneBuilder.build(
                room: makeRoom(outline: outline), layout: nil, report: nil,
                options: PlanOptions(pixelsPerMeter: pixelsPerMeter))
            let canvas = PlanScene.Rect(minX: 0, minY: 0, maxX: scene.bounds.width, maxY: scene.bounds.height)
            let labels = scene.texts(style: .ruler)
            #expect(labels.contains { $0.lines == ["-100"] || $0.lines == ["1000"] })
            for label in labels {
                #expect(canvas.contains(label.box), "\(label.lines) at \(pixelsPerMeter) per meter: \(label.box)")
            }
        }
    }

    // MARK: Content bounds (decision 298)

    @Test func theContentBoundsHoldEveryElementAndLeaveTheMargin() throws {
        let scene = try fixtureScene("living-rect", "good", withReport: true)
        let content = try #require(scene.contentBounds())
        let canvas = PlanScene.Rect(minX: 0, minY: 0, maxX: scene.bounds.width, maxY: scene.bounds.height)
        #expect(canvas.contains(content))
        for text in scene.texts(style: .label) { #expect(content.contains(text.box), "\(text.lines)") }
        // The room's walls are inside, and the empty margin beyond the rulers is not.
        let floor = try #require(scene.elements.first { $0.style == .floor })
        if case .polygon(let points) = floor.shape {
            for point in points {
                #expect(content.contains(PlanScene.Rect(minX: point.x, minY: point.y, maxX: point.x, maxY: point.y)))
            }
        }
        #expect(content.maxY - content.minY < scene.bounds.height)
        #expect(PlanScene(bounds: PlanScene.Size(width: 10, height: 10), elements: []).contentBounds() == nil)
        // Leaving out the scale bar and the axis marker, which sit in the canvas's corners, narrows it.
        let plan = try #require(scene.contentBounds(leavingOut: [.scaleBar, .axis, .ruler]))
        #expect(content.contains(plan))
        #expect(plan.maxX - plan.minX < content.maxX - content.minX)
    }

    @Test func aTextBlocksBoxCountsTowardTheContent() {
        let scene = PlanScene(
            bounds: PlanScene.Size(width: 500, height: 500),
            elements: [
                PlanScene.Element(.polyline([.init(x: 100, y: 100), .init(x: 200, y: 100)]), style: .wall),
                PlanScene.Element(
                    .text(
                        lines: ["DOOR door-1"], position: .init(x: 300, y: 100), anchor: .start, fontSize: 10,
                        bold: false),
                    style: .label),
            ])
        let text = PlanScene.textBox(lines: ["DOOR door-1"], at: .init(x: 300, y: 100), anchor: .start, fontSize: 10)
        #expect(scene.contentBounds() == PlanScene.Rect(minX: 97, minY: 94, maxX: text.maxX, maxY: 106))
        #expect(scene.contentBounds(leavingOut: [.label]) == PlanScene.Rect(minX: 97, minY: 97, maxX: 203, maxY: 103))
    }

    // MARK: Hard and soft failures (final review, finding 2)

    @Test func hardFailuresAreRedAndTaggedWithTheRuleAndTheMeasuredValue() throws {
        let scene = try fixtureScene("living-rect", "walkway-20-inches", withReport: true)
        #expect(scene.polygons(style: .violation, subject: "sofa-1").count == 1)
        let tags = scene.texts(style: .violation).map { $0.lines.joined(separator: " ") }
        #expect(tags.contains("Everything reachable: 1′ 8″"), "\(tags)")
        let notch = try fixtureScene("living-l-shaped", "armchair-in-notch", withReport: true)
        let notchTags = notch.texts(style: .violation).map { $0.lines.joined(separator: " ") }
        #expect(notchTags.contains { $0.hasPrefix("Inside the room: ") }, "\(notchTags)")
    }

    /// A rule failing the same way for several items is tagged once: an armchair across the door leaves five items
    /// unreachable through the same 0′ 2″, and the plan said "Everything reachable: 0′ 2″" five times (decision 331).
    /// Each item is still outlined in red.
    @Test func aRuleFailingTheSameWayForSeveralItemsIsTaggedOnce() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position = Vec2(x: 3.8, z: 0.75)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let unreachable = report.failures("passageConnectivity")
        #expect(unreachable.count > 1)
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        let tags = scene.texts(style: .violation).map { $0.lines.joined(separator: " ") }
        #expect(tags.filter { $0.hasPrefix("Everything reachable") }.count == 1, "\(tags)")
        for finding in unreachable {
            for id in finding.itemIDs {
                #expect(scene.polygons(style: .violation, subject: id).count == 1, "\(id)")
            }
        }
    }

    /// The review's M3: a tag left out because its rule already drew the same text does not use up its item, so a
    /// later finding of the rule on that item with another value is still tagged (decision 331).
    @Test func aTagLeftOutDoesNotUseUpItsItem() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        func overlap(_ items: [String], _ depth: Double) -> RuleFinding {
            RuleFinding(
                ruleID: "noOverlap", status: .fail, severity: .hard, itemIDs: items,
                measurements: [RuleMeasurement(key: "overlap", name: "overlap", value: depth, unit: .meters)],
                message: "")
        }
        let findings = [
            overlap(["armchair-1", "coffee-table-1"], 0.3048), overlap(["sofa-1", "coffee-table-1"], 0.3048),
            overlap(["sofa-1", "side-table-1"], 0.0762),
        ]
        let report = RuleReport(findings: findings, isValid: false, hardFailureCount: 3, softScore: 1, summaries: [])
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
        let tags = scene.texts(style: .violation).filter { $0.lines.joined().hasPrefix("No overlapping items") }
        #expect(tags.count == 2, "\(tags.map(\.lines))")
        #expect(tags.contains { $0.lines.joined().contains("0′ 3″") }, "\(tags.map(\.lines))")
    }

    /// The re-review's N3: a tag whose value is not a width says what it measures, after the value; a width's tag
    /// stays as it was.
    @Test(arguments: [
        ("living-rect", "table-overlaps-sofa", "No overlapping items: 1′ 4½″ overlap"),
        ("living-l-shaped", "armchair-in-notch", "Inside the room: 1′ 8½″ outside"),
        ("living-dining-open", "sideboard-on-column", "Fixed features clear: 1′ 3″ overlap"),
        ("living-rect", "walkway-20-inches", "Everything reachable: 1′ 8″"),
    ])
    func aTagNamesWhatItsValueMeasuresUnlessItIsAWidth(room: String, variant: String, tag: String) throws {
        let scene = try fixtureScene(room, variant, withReport: true)
        let tags = scene.texts(style: .violation).map { $0.lines.joined(separator: " ") }
        #expect(tags.contains(tag), "\(tags)")
    }

    @Test func aWallMountedItemsTagNamesItsGapOrTheOpeningItCovers() throws {
        let room = try fixtureCatalog.room("living-rect")
        let window = try #require(room.openings.first { $0.kind == .window })
        let wall = try #require(room.wall(window.wallID))
        let inward = wall.inwardNormal
        let middle = wall.segment.point(at: window.offset + window.width / 2)
        // A TV facing out of the window's wall, across the window, with its back on the wall or `gap` off it.
        func tags(offWall gap: Double) -> [String] {
            let tv = makeItem(
                id: "tv-1", kind: .tv, size: ItemSize(width: 1.2, depth: 0.06, height: 0.7),
                position: middle + inward * (0.03 + gap),
                yawDegrees: Angle.normalized(atan2(inward.x, inward.z) * 180 / .pi), elevation: window.sillHeight + 0.2,
                mount: .wall)
            let layout = makeLayout(items: [tv], roomID: room.id)
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let scene = PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions())
            return scene.texts(style: .violation).map { $0.lines.joined(separator: " ") }
        }
        #expect(tags(offWall: 0).contains { $0.hasPrefix("Inside the room: ") && $0.hasSuffix(" over \(window.id)") })
        #expect(tags(offWall: 0.3).contains { $0.hasPrefix("Inside the room: ") && $0.hasSuffix(" off the wall") })
    }

    @Test func softFailuresAreAmberAndUntagged() throws {
        let scene = try fixtureScene("living-rect", "rug-too-small", withReport: true)
        #expect(scene.elements(style: .violation).isEmpty)
        #expect(!scene.elements(style: .softViolation).isEmpty)
        #expect(scene.texts(style: .softViolation).isEmpty)
        let svg = SVGPlanWriter.svg(scene)
        // Both themes of an automatic SVG style soft failures.
        #expect(svg.components(separatedBy: ".atelier-plan .softViolation{").count == 3)
        let light = PlanTheme.light.style(.softViolation)
        #expect(!light.dash.isEmpty)
        #expect(PlanTheme.light.style(.violation).dash.isEmpty)
        #expect(PlanTheme.light.style(.violation).lineWidth > light.lineWidth)
        #expect(!PlanTheme.dark.style(.softViolation).dash.isEmpty)
    }

    @Test func aBlockedWalkwayIsDrawnWithItsWidthAtTheNarrowestPoint() throws {
        let report = try fixtureReport("living-rect", "walkway-20-inches")
        let sofa = try #require(report.failures("passageConnectivity").first { $0.itemIDs == ["sofa-1"] })
        #expect(sofa.overlays.contains { $0.kind == .walkway })
        let mark = try #require(sofa.overlays.first { $0.kind == .measurement })
        #expect(mark.label == "1′ 8″")
        guard case .segment(let across) = mark.geometry else {
            Issue.record("the narrowest point is marked by a segment across the route")
            return
        }
        // The gap is between the coffee table (x ≤ 1.8) and the armchair (x ≥ 2.31), at z 2.9 to 3.5.
        #expect(across.midpoint.x > 1.8 && across.midpoint.x < 2.31, "\(across)")
        #expect(across.midpoint.z > 2.85 && across.midpoint.z < 3.55, "\(across)")
        let walkway = try #require(report.failures("primaryWalkway").first { $0.itemIDs == ["sofa-1"] })
        #expect(walkway.overlays.contains { $0.kind == .measurement && $0.label == "1′ 8″" })
        let scene = try fixtureScene("living-rect", "walkway-20-inches", withReport: true)
        #expect(scene.texts(style: .violation).filter { $0.lines == ["1′ 8″"] }.count == 1)
    }

    @Test func anItemWithNoWayInIsMarkedAtItsAccessPoint() throws {
        // A 4 × 4 m room whose door is walled off by a row of sideboards just inside it.
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 1.55, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
        let items = [
            makeItem(
                id: "barrier", kind: .other, size: ItemSize(width: 4, depth: 0.4, height: 1), position: Vec2(x: 2, z: 1)
            ),
            makeItem(
                id: "sofa-1", kind: .sofa, size: ItemSize(width: 2, depth: 0.9, height: 0.85),
                position: Vec2(x: 2, z: 3.5), yawDegrees: 180),
        ]
        let findings = PassageConnectivityRule().evaluate(
            RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id)))
        let sofa = try #require(findings.first { $0.itemIDs == ["sofa-1"] })
        #expect(sofa.status == .fail)
        #expect(sofa.overlays.contains { $0.kind == .measurement && $0.label == "no way in" }, "\(sofa.overlays)")
        #expect(!sofa.overlays.contains { $0.kind == .walkway })
    }

    @Test func ceilingLightIsACircledCross() throws {
        let scene = try fixtureScene("living-rect", "good")
        let light = scene.elements.filter { $0.subject == "ceiling-light-1" }
        #expect(
            !light.contains { element in
                if case .polygon = element.shape { return true }
                return false
            })
        let circles = light.compactMap { element -> (PlanScene.Point, Double)? in
            guard case .circle(let center, let radius) = element.shape, element.style == .raisedItem else { return nil }
            return (center, radius)
        }
        #expect(circles.count == 1)
        if let (center, radius) = circles.first {
            // At (2.135, 2.44), 0.5 m across.
            #expect(isClose(center.x, 150 + 213.5, within: 0.01) && isClose(center.y, 150 + 244, within: 0.01))
            #expect(isClose(radius, 25, within: 0.01))
        }
        let cross = light.filter { element in
            guard element.style == .raisedItem, case .polyline(let points) = element.shape else { return false }
            return points.count == 2
        }
        #expect(cross.count == 2)
        #expect(scene.labels(for: "ceiling-light-1").count == 1)
        #expect(scene.leaders(for: "ceiling-light-1").count == 1)
    }

    @Test(arguments: [100.0, 30.0])
    func wallMountedItemIsABarOnTheRoomSideOfTheWall(_ pixelsPerMeter: Double) throws {
        let scene = try fixtureScene(
            "living-l-shaped", "tv-over-fireplace", options: PlanOptions(pixelsPerMeter: pixelsPerMeter))
        let lastWall = try #require(scene.elements.lastIndex { $0.style == .wall })
        let tvIndex = try #require(scene.elements.firstIndex { $0.style == .raisedItem && $0.subject == "tv-1" })
        #expect(tvIndex > lastWall, "drawn above the walls")
        guard case .polygon(let bar) = scene.elements[tvIndex].shape else {
            Issue.record("the TV is not a polygon")
            return
        }
        // wall-2 runs along z = 5, the floor's lowest edge on the page; the room is above it. (At small scales the
        // margin grows to fit the ruler's numbers, so the wall's position is read from the floor.)
        let floor = try #require(scene.elements.first { $0.style == .floor })
        guard case .polygon(let outline) = floor.shape else {
            Issue.record("the floor is not a polygon")
            return
        }
        let wallY = try #require(outline.map(\.y).max())
        let inner = wallY - PlanScene.wallThickness / 2
        #expect(bar.allSatisfy { $0.y <= inner + 0.01 }, "clear of the wall stroke")
        let thickness = (bar.map(\.y).max() ?? 0) - (bar.map(\.y).min() ?? 0)
        #expect(thickness >= 4 - 0.01, "\(thickness) px thick")
        #expect(isClose(inner - (bar.map(\.y).max() ?? 0), 0, within: 0.01), "against the wall's face")
        #expect(scene.labels(for: "tv-1").count == 1)
        #expect(scene.leaders(for: "tv-1").count == 1)
    }

    @Test func frontMarkersAreDrawnAboveCeilingLights() throws {
        let scene = try fixtureScene("living-dining-open", "good")
        let light = try #require(
            scene.elements.firstIndex { element in
                guard element.subject == "ceiling-light-1", case .circle = element.shape else { return false }
                return true
            })
        let marker = try #require(
            scene.elements.firstIndex { $0.style == .itemFront && $0.subject == "coffee-table-1" })
        #expect(marker > light)
    }

    @Test func twoItemsSharingACenterGetDistinctLeadersOnOppositeSides() throws {
        // The open plan with its ceiling light hung over the side table's center.
        let room = try fixtureCatalog.room("living-dining-open")
        var layout = try fixtureCatalog.layout(room: "living-dining-open", variant: "good")
        let sideTable = try #require(layout.items.first { $0.id == "side-table-1" })
        for index in layout.items.indices where layout.items[index].id == "ceiling-light-1" {
            layout.items[index].position = sideTable.position
        }
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        func leader(_ subject: String) throws -> (start: PlanScene.Point, end: PlanScene.Point) {
            let element = try #require(scene.leaders(for: subject).first)
            guard case .polyline(let points) = element.shape, let start = points.first, let end = points.last else {
                throw CancellationError()
            }
            return (start, end)
        }
        let table = try leader("side-table-1")
        let light = try leader("ceiling-light-1")
        let apart = hypot(table.start.x - light.start.x, table.start.y - light.start.y)
        #expect(apart > 5, "leaders start \(apart) px apart")
        let tableLabel = try #require(scene.labels(for: "side-table-1").first).box.center
        let lightLabel = try #require(scene.labels(for: "ceiling-light-1").first).box.center
        let tableDirection = Vec2(x: tableLabel.x - table.start.x, z: tableLabel.y - table.start.y).normalized
        let lightDirection = Vec2(x: lightLabel.x - light.start.x, z: lightLabel.y - light.start.y).normalized
        #expect(tableDirection.dot(lightDirection) < 0, "labels on opposite sides")
    }

    @Test func wallMountedTVIsDrawnAboveTheFireplace() throws {
        let scene = try fixtureScene("living-l-shaped", "tv-over-fireplace")
        let fireplace = try #require(
            scene.elements.firstIndex { $0.style == .feature && $0.subject == "fireplace-1" })
        let tv = try #require(scene.elements.firstIndex { $0.style == .raisedItem && $0.subject == "tv-1" })
        #expect(tv > fireplace)
        #expect(scene.labels(for: "tv-1").count == 1)
    }

    @Test(arguments: [
        ("living-rect", "sofa-through-wall", "sofa-1"), ("living-rect", "chair-in-door-swing", "armchair-1"),
        ("living-l-shaped", "armchair-in-notch", "armchair-2"),
        ("living-dining-open", "sideboard-on-column", "sideboard-1"),
        ("living-rect", "table-overlaps-sofa", "coffee-table-1"),
    ])
    func hardFailureFootprintIsDrawnOnce(_ room: String, _ variant: String, _ item: String) throws {
        let scene = try fixtureScene(room, variant, withReport: true)
        let footprint = try #require(scene.polygons(style: .item, subject: item).first)
        let key = Set(footprint.map { "\(Int(($0.x * 10).rounded())),\(Int(($0.y * 10).rounded()))" })
        let copies = scene.elements.filter { element in
            guard element.style == .violation, case .polygon(let points) = element.shape else { return false }
            return Set(points.map { "\(Int(($0.x * 10).rounded())),\(Int(($0.y * 10).rounded()))" }) == key
        }
        #expect(copies.count == 1)
    }

    @Test func dimensionsAreInFeetAndInches() throws {
        let scene = try fixtureScene("living-rect", nil)
        #expect(scene.labels(for: "wall-1").first?.lines == ["wall-1", "16′ 0″"])
        #expect(scene.labels(for: "wall-2").first?.lines == ["wall-2", "14′ 0″"])
        #expect(!scene.elements(style: .dimension).isEmpty)
        // Labels are in feet and inches; only the rulers and the scale bar speak meters.
        let labels = scene.texts(style: .label).flatMap(\.lines).joined(separator: "\n")
        #expect(!labels.contains(" m"))

        var options = PlanOptions()
        options.showDimensions = false
        let bare = try fixtureScene("living-rect", nil, options: options)
        #expect(bare.labels(for: "wall-1").first?.lines == ["wall-1"])
        #expect(bare.elements(style: .dimension).isEmpty)
    }

    /// The ruler numbers above the room (`top`) and left of it, each with its position, in drawing order.
    private func rulerNumbers(_ scene: PlanScene, roomOrigin: PlanScene.Point) -> (
        top: [(value: String, x: Double)], left: [(value: String, y: Double)]
    ) {
        var top: [(String, Double)] = []
        var left: [(String, Double)] = []
        for element in scene.elements where element.style == .ruler {
            guard case .text(let lines, let position, _, _, _) = element.shape, let value = lines.first,
                Int(value) != nil
            else { continue }
            if position.y < roomOrigin.y && position.x >= roomOrigin.x - 1 { top.append((value, position.x)) }
            if position.x < roomOrigin.x && position.y >= roomOrigin.y - 1 { left.append((value, position.y)) }
        }
        return (top, left)
    }

    @Test func coordinateTicksAreInMetersFromTheRoomOrigin() throws {
        let scene = try fixtureScene("living-rect", nil)
        let origin = PlanScene.Point(x: 150, y: 150)  // 1.5 m margin at 100 per meter
        let (top, left) = rulerNumbers(scene, roomOrigin: origin)
        #expect(top.map(\.value) == ["0", "1", "2", "3", "4"])
        #expect(left.map(\.value) == ["0", "1", "2", "3", "4"])
        for (index, number) in top.enumerated() {
            #expect(isClose(number.x, origin.x + Double(index) * 100, within: 0.01))
        }
        for (index, number) in left.enumerated() {
            #expect(isClose(number.y, origin.y + Double(index) * 100, within: 0.01))
        }
        // Each ruler is one line stepping out and back for a tick every half meter: 9 along 4.27 m, 10 along 4.88 m.
        let rulers = scene.elements.compactMap { element -> [PlanScene.Point]? in
            guard element.style == .ruler, case .polyline(let points) = element.shape, points.count > 2 else {
                return nil
            }
            return points
        }
        #expect(rulers.map(\.count) == [2 + 3 * 9, 2 + 3 * 10])
        if let top = rulers.first {
            let ticks = Set(top.map(\.x)).subtracting([top.last?.x ?? 0])
            #expect(ticks.sorted() == stride(from: 150.0, through: 550, by: 50).map { $0 })
        }
        let text = scene.allText
        #expect(text.contains("x (m)") && text.contains("z (m)"))
        let marker = scene.elements.contains { element in
            guard element.style == .ruler, case .circle(let center, _) = element.shape else { return false }
            return isClose(center.x, origin.x, within: 0.01) && isClose(center.y, origin.y, within: 0.01)
        }
        #expect(marker)
        #expect(text.contains("1 m"))
    }

    @Test(arguments: [0.4, 1.5, 2.2])
    func rulersKeepTheirPlaceOutsideTheRoomWhateverTheMargin(_ margin: Double) throws {
        let room = try fixtureCatalog.room("office-small")
        let scene = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: PlanOptions(margin: margin))
        let outline = try #require(scene.elements.first { $0.style == .floor })
        guard case .polygon(let points) = outline.shape else { return }
        let roomLeft = points.map(\.x).min() ?? 0
        let roomTop = points.map(\.y).min() ?? 0
        let rulers = scene.elements.filter { $0.style == .ruler }
        #expect(!rulers.isEmpty)
        for element in rulers {
            let xs: [Double]
            let ys: [Double]
            switch element.shape {
            case .polyline(let line): (xs, ys) = (line.map(\.x), line.map(\.y))
            case .circle(let center, _): continue  // the origin marker sits on the room's corner
            case .text(let lines, let position, let anchor, let size, _):
                let box = PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: size)
                (xs, ys) = ([box.minX, box.maxX], [box.minY, box.maxY])
            default: continue
            }
            // Every ruler mark lies above the room or left of it, and on the canvas.
            #expect(ys.allSatisfy { $0 <= roomTop + 0.01 } || xs.allSatisfy { $0 <= roomLeft + 0.01 })
            #expect(xs.allSatisfy { $0 >= 0 && $0 <= scene.bounds.width })
            #expect(ys.allSatisfy { $0 >= 0 && $0 <= scene.bounds.height })
        }
        // The top ruler sits the same distance above the room at any margin.
        let top = try #require(
            rulers.compactMap { element -> Double? in
                guard case .polyline(let line) = element.shape, line.count > 2 else { return nil }
                let xs = line.map(\.x)
                let ys = line.map(\.y)
                // The top ruler runs across the page; the left one down it.
                guard (xs.max()! - xs.min()!) > (ys.max()! - ys.min()!) else { return nil }
                return line.map(\.y).min()
            }.first)
        #expect(isClose(roomTop - top, 84, within: 0.01))
    }

    @Test func legendMovesBelowTheScaleBarWhenTheRowIsTooNarrow() throws {
        func layout(_ pixelsPerMeter: Double) throws -> (
            legend: [PlanScene.Rect], fixed: [PlanScene.Rect], height: Double
        ) {
            let room = try fixtureCatalog.room("living-rect")
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
            let scene = PlanSceneBuilder.build(
                room: room, layout: layout, report: try fixtureReport("living-rect", "walkway-20-inches"),
                options: PlanOptions(pixelsPerMeter: pixelsPerMeter))
            let legend = scene.texts(style: .label).filter {
                ["clearance zone", "walkway", "hard failure", "soft failure"].contains($0.lines[0])
            }
            .map(\.box)
            let fixed = scene.texts(style: .scaleBar).map(\.box) + scene.texts(style: .axis).map(\.box)
            return (legend, fixed, scene.bounds.height)
        }
        for pixelsPerMeter in [100.0, 40.0] {
            let (legend, fixed, height) = try layout(pixelsPerMeter)
            #expect(!legend.isEmpty)
            for entry in legend {
                #expect(!fixed.contains { $0.intersects(entry.expanded(by: 2)) }, "at \(pixelsPerMeter) per meter")
                #expect(entry.maxY <= height)
            }
        }
        // At 40 per meter the row is too narrow, so the legend sits below the scale bar and axis marker.
        let (legend, fixed, _) = try layout(40)
        let lowest = fixed.map(\.maxY).max() ?? 0
        #expect(legend.allSatisfy { $0.minY >= lowest })
    }

    @Test func ticksFollowARoomAwayFromTheOriginAndCanBeTurnedOff() throws {
        let shifted = makeRoom(outline: rectangle(width: 3, depth: 2).vertices.map { $0 + Vec2(x: 10, z: 20) })
        let scene = PlanSceneBuilder.build(room: shifted, layout: nil, report: nil, options: PlanOptions())
        let (top, left) = rulerNumbers(scene, roomOrigin: PlanScene.Point(x: 150, y: 150))
        #expect(top.map(\.value) == ["10", "11", "12", "13"])
        #expect(left.map(\.value) == ["20", "21", "22"])
        #expect(
            !scene.elements.contains { element in
                guard element.style == .ruler, case .circle = element.shape else { return false }
                return true
            })

        let off = PlanSceneBuilder.build(
            room: shifted, layout: nil, report: nil, options: PlanOptions(showCoordinateTicks: false))
        #expect(off.elements(style: .ruler).isEmpty)
    }

    @Test func scaleBarAndAxisMarkerAreDrawn() throws {
        let scene = try fixtureScene("office-small", nil)
        #expect(!scene.elements(style: .scaleBar).isEmpty)
        let axisText = scene.texts(style: .axis).flatMap(\.lines)
        #expect(axisText.contains("+x"))
        #expect(axisText.contains("+z"))
    }

    @Test(arguments: [
        ("living-rect", "good"), ("living-l-shaped", "armchair-in-notch"),
        ("living-dining-open", "sideboard-on-column"),
        ("bedroom-rect", "good"), ("office-small", "good"), ("dining-rect", "good"),
    ])
    func labelsDoNotOverlapEachOther(_ room: String, _ variant: String) throws {
        let scene = try fixtureScene(room, variant, withReport: true)
        let boxes = scene.texts(style: nil).map(\.box)
        for first in boxes.indices {
            for second in boxes.indices where second > first {
                #expect(!boxes[first].intersects(boxes[second]), "\(scene.texts(style: nil)[first].lines)")
            }
        }
    }

    @Test func largeItemLabelSitsInsideItsItemAndSmallOneGetsALeader() throws {
        let room = makeRoom(outline: rectangle(width: 5, depth: 5).vertices)
        let layout = makeLayout(items: [
            makeItem(id: "sofa-1", kind: .sofa, width: 2.2, depth: 0.95, position: Vec2(x: 2.5, z: 1)),
            makeItem(id: "plant-1", kind: .plant, width: 0.35, depth: 0.35, position: Vec2(x: 2.5, z: 3.5)),
        ])
        let scene = PlanSceneBuilder.build(room: room, layout: layout, report: nil, options: PlanOptions())
        let sofa = try #require(scene.polygons(style: .item, subject: "sofa-1").first)
        let sofaLabel = try #require(scene.labels(for: "sofa-1").first)
        let sofaShape = ConvexShape(vertices: sofa.map { Vec2(x: $0.x, z: $0.y) })
        for corner in sofaLabel.box.corners {
            #expect(sofaShape.contains(Vec2(x: corner.x, z: corner.y)))
        }
        #expect(scene.leaders(for: "sofa-1").isEmpty)

        let plant = try #require(scene.polygons(style: .item, subject: "plant-1").first)
        let plantLabel = try #require(scene.labels(for: "plant-1").first)
        let plantShape = ConvexShape(vertices: plant.map { Vec2(x: $0.x, z: $0.y) })
        #expect(!plantShape.overlaps(ConvexShape(vertices: plantLabel.box.corners.map { Vec2(x: $0.x, z: $0.y) })))
        #expect(scene.leaders(for: "plant-1").count == 1)
    }

    /// Every fixture room and layout, each layout drawn with its report. Built once and shared, since evaluating
    /// every layout is the slow part.
    static let everyFixtureScene: [(name: String, hasLayout: Bool, scene: PlanScene)] = {
        fixtureCatalog.rooms().flatMap { room -> [(String, Bool, PlanScene)] in
            guard let validRoom = try? fixtureCatalog.room(room) else { return [] }
            let bare = (
                room, false, PlanSceneBuilder.build(room: validRoom, layout: nil, report: nil, options: PlanOptions())
            )
            return [bare]
                + fixtureCatalog.layouts(forRoom: room).compactMap { variant -> (String, Bool, PlanScene)? in
                    guard let layout = try? fixtureCatalog.layout(room: room, variant: variant) else { return nil }
                    guard let report = try? fixtureReport(room, variant) else { return nil }
                    let scene = PlanSceneBuilder.build(
                        room: validRoom, layout: layout, report: report, options: PlanOptions())
                    return ("\(room)/\(variant)", true, scene)
                }
        }
    }()

    @Test func everyFixtureLabelIsPlacedCleanly() throws {
        #expect(
            Self.everyFixtureScene.count
                == fixtureCatalog.rooms().reduce(0) { $0 + 1 + fixtureCatalog.layouts(forRoom: $1).count })
        for (name, _, scene) in Self.everyFixtureScene {
            #expect(scene.unplacedLabels.isEmpty, "\(name): \(scene.unplacedLabels)")
        }
    }

    @Test func aCrowdedPlanReportsTheLabelsItCouldNotPlace() {
        let room = makeRoom(outline: rectangle(width: 1.2, depth: 1.2).vertices)
        let items = (0..<16).map { index in
            makeItem(
                id: "very-long-item-name-\(index)", kind: .plant, width: 0.25, depth: 0.25,
                position: Vec2(x: 0.15 + Double(index % 4) * 0.3, z: 0.15 + Double(index / 4) * 0.3))
        }
        let scene = PlanSceneBuilder.build(
            room: room, layout: makeLayout(items: items), report: nil, options: PlanOptions(margin: 0.6))
        #expect(!scene.unplacedLabels.isEmpty)
        for item in items {
            #expect(scene.labels(for: item.id).count == 1, "every item still gets a label")
        }
    }

    @Test func tvLeaderDoesNotCrossTheFireplaceLabel() throws {
        let scene = try fixtureScene("living-l-shaped", "tv-over-fireplace", withReport: true)
        let fireplace = try #require(scene.labels(for: "fireplace-1").first)
        for leader in scene.leaders(for: "tv-1") {
            guard case .polyline(let points) = leader.shape, let a = points.first, let b = points.last else { continue }
            let segment = Segment(a: Vec2(x: a.x, z: a.y), b: Vec2(x: b.x, z: b.y))
            let corners = fireplace.box.corners.map { Vec2(x: $0.x, z: $0.y) }
            let crosses = corners.indices.contains { index in
                segment.intersects(Segment(a: corners[index], b: corners[(index + 1) % corners.count]))
            }
            #expect(!crosses)
        }
    }

    @Test func leadersNeverRunAlongADimensionLine() throws {
        func segments(_ scene: PlanScene, _ style: PlanScene.StyleClass, minimumLength: Double) -> [Segment] {
            scene.elements.flatMap { element -> [Segment] in
                guard element.style == style, case .polyline(let points) = element.shape else { return [] }
                return zip(points, points.dropFirst()).map {
                    Segment(a: Vec2(x: $0.x, z: $0.y), b: Vec2(x: $1.x, z: $1.y))
                }.filter { $0.length >= minimumLength }
            }
        }
        // Both looks; in the blueprint look a tag's leader is drawn in its tag's style (decision 410).
        let blueprint = BlueprintLabelTests.everyBlueprintScene.map { ($0.name, true, $0.scene) }
        for (name, hasLayout, scene) in Self.everyFixtureScene + blueprint where hasLayout {
            let dimensions = segments(scene, .dimension, minimumLength: 20)
            let leaders = [PlanScene.StyleClass.label, .violationTag, .softViolationTag].flatMap {
                segments(scene, $0, minimumLength: 1)
            }
            for leader in leaders {
                for dimension in dimensions {
                    let parallel = abs(leader.direction.cross(dimension.direction)) < 0.35
                    #expect(
                        !(parallel && leader.distance(to: dimension) < 15),
                        "\(name): a leader runs along a dimension line")
                }
            }
        }
    }

    @Test func unannotatedDoorDrawsBothSwingsAndSlidingDoorNone() throws {
        let room = Samples.room
        let scene = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: PlanOptions())
        #expect(scene.arcs(subject: "door-1").count == 1)
        #expect(scene.arcs(subject: "closet-1").count == 2)
        let sliding = try fixtureScene("bedroom-rect", nil)
        #expect(sliding.arcs(subject: "closet-1").isEmpty)
        #expect(!sliding.elements(style: .opening).filter { $0.subject == "closet-1" }.isEmpty)
    }

    @Test func doorSwingsIntoTheRoom() throws {
        // `living-rect`'s door-1 is on wall-4 (z = 0), so its arc lies at z > 0: below the wall on the page.
        let room = try fixtureCatalog.room("living-rect")
        let scene = PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: PlanOptions())
        let wallY = PlanOptions().margin * PlanOptions().pixelsPerMeter
        let arc = try #require(scene.arcs(subject: "door-1").first)
        guard case .arc(let center, let radius, let start, let sweep) = arc.shape else { return }
        let middle = PlanScene.Point(
            x: center.x + sin((start + sweep / 2) * .pi / 180) * radius,
            y: center.y + cos((start + sweep / 2) * .pi / 180) * radius)
        #expect(isClose(center.y, wallY, within: 0.01))
        #expect(middle.y > wallY + radius * 0.5)
    }
}

// MARK: - Scene queries

extension PlanScene {
    struct Label {
        var lines: [String]
        var box: PlanScene.Rect
    }

    func elements(style: StyleClass) -> [Element] {
        elements.filter { $0.style == style }
    }

    func texts(style: StyleClass?) -> [Label] {
        elements.compactMap { element in
            guard style == nil || element.style == style else { return nil }
            guard case .text(let lines, let position, let anchor, let fontSize, _) = element.shape else { return nil }
            return Label(
                lines: lines, box: PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: fontSize))
        }
    }

    func labels(for subject: String) -> [Label] {
        elements.compactMap { element in
            // A blueprint wall's ID is drawn in the dimension style, and may be turned (decision 408).
            guard element.style == .label || element.style == .dimension, element.subject == subject else { return nil }
            let monospaced = look == .blueprint
            switch element.shape {
            case .text(let lines, let position, let anchor, let fontSize, _):
                return Label(
                    lines: lines,
                    box: PlanScene.textBox(
                        lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: monospaced))
            case .verticalText(let lines, let position, let anchor, let fontSize, _):
                return Label(
                    lines: lines,
                    box: PlanScene.verticalTextBox(
                        lines: lines, at: position, anchor: anchor, fontSize: fontSize, monospaced: monospaced))
            default: return nil
            }
        }
    }

    var allText: [String] {
        elements.compactMap { element in
            element.shape.textLines?.joined(separator: " ")
        }
    }

    func polygons(style: StyleClass, subject: String) -> [[Point]] {
        elements.compactMap { element in
            guard element.style == style, element.subject == subject, case .polygon(let points) = element.shape else {
                return nil
            }
            return points
        }
    }

    func arcs(subject: String) -> [Element] {
        elements.filter { element in
            guard element.subject == subject, case .arc = element.shape else { return false }
            return true
        }
    }

    func leaders(for subject: String) -> [Element] {
        elements.filter { element in
            guard element.style == .label, element.subject == subject, case .polyline = element.shape else {
                return false
            }
            return true
        }
    }
}

func centroid(_ points: [PlanScene.Point]) -> PlanScene.Point {
    let x = points.map(\.x).reduce(0, +) / Double(points.count)
    let y = points.map(\.y).reduce(0, +) / Double(points.count)
    return PlanScene.Point(x: x, y: y)
}

/// The mean of the points of the SVG `<polygon>` of class `item` whose `data-id` is `subject`.
func svgPolygonCenter(_ svg: String, subject: String) -> PlanScene.Point? {
    for line in svg.split(separator: "\n") where line.contains("<polygon class=\"item\"") {
        guard line.contains("data-id=\"\(subject)\""), let start = line.range(of: "points=\"") else { continue }
        let rest = line[start.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        let points = rest[..<end].split(separator: " ").compactMap { pair -> PlanScene.Point? in
            let parts = pair.split(separator: ",").compactMap { Double($0) }
            return parts.count == 2 ? PlanScene.Point(x: parts[0], y: parts[1]) : nil
        }
        return points.isEmpty ? nil : centroid(points)
    }
    return nil
}
