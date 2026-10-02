import Foundation
import Testing

@testable import AtelierCore

/// Repair's snapping step: items turned a few degrees off the room's directions are turned onto them.
struct SnappingTests {
    static func turn(_ report: RuleReport, _ itemID: String) -> Double? {
        report.findings("alignment").first { $0.itemIDs == [itemID] }?.measurements.first?.value
    }

    @Test func aSofaAndTableTurnedAFewDegreesAreSnappedSquare() throws {
        let (prepared, layout) = try RepairFixtures.turnedSofaAndTable()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.isValid, "\(before.failingHardRules)")
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout)
        #expect(repaired.item("sofa-1")?.yawDegrees == 180)
        #expect(repaired.item("coffee-table-1")?.yawDegrees == 180)
        let sofa = try #require(result.log.first { $0.itemID == "sofa-1" })
        let table = try #require(result.log.first { $0.itemID == "coffee-table-1" })
        #expect(sofa.action == .snapped && sofa.ruleID == "alignment" && isClose(sofa.rotation, -3, within: 1e-9))
        #expect(table.action == .snapped && table.ruleID == "alignment" && isClose(table.rotation, -2, within: 1e-9))
        #expect(sofa.note.contains("3° clockwise"), "\(sofa.note)")
        // The pair turns as one body, by the sofa's 3°, about the sofa's center (Task 6, item 0): the sofa turns in
        // place, the table 1.2 m in front of it swings about 6 cm, and nothing else moves.
        #expect(result.log.first { $0.itemID == "sofa-1" }?.displacement == 0)
        #expect(result.log.allSatisfy { $0.displacement < 0.07 })
        #expect(result.itemsSnapped == 2 && result.itemsMoved == 0)
        for (before, after) in zip(layout.items, repaired.items)
        where !["sofa-1", "coffee-table-1"].contains(before.id) {
            #expect(before.position == after.position)
        }
        // Turned 3° and 2°, both are inside `alignment`'s ideal, so its score cannot rise; each turn it measures falls
        // to 0.
        #expect(Self.turn(result.report, "sofa-1") == 0)
        #expect(Self.turn(result.report, "coffee-table-1") == 0)
        #expect((result.report.score("alignment") ?? 0) >= (before.score("alignment") ?? 1))
        #expect(result.report.softScore >= before.softScore)

        // Turned 5° and 4°, beyond the ideal, `alignment`'s score rises.
        let (_, further) = try RepairFixtures.turnedSofaAndTable(sofaTurn: 5, tableTurn: 4)
        let furtherBefore = RuleCatalog.standard.evaluate(prepared: prepared, layout: further)
        let furtherResult = LayoutRepairer.repair(further, in: prepared, options: .standard)
        #expect(furtherResult.itemsSnapped == 2)
        #expect((furtherResult.report.score("alignment") ?? 0) > (furtherBefore.score("alignment") ?? 1))
    }

    /// `living-rect/good` with one item changed.
    static func good(_ change: (inout PlacedItem) -> Void, id: String) throws -> (PreparedRoom, Layout) {
        let prepared = try RepairFixtures.prepared("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in layout.items.indices where layout.items[index].id == id { change(&layout.items[index]) }
        return (prepared, layout)
    }

    @Test func aTurnBeyondTheToleranceIsLeft() throws {
        let (prepared, layout) = try Self.good({ $0.yawDegrees = 20 }, id: "reading-chair-1")
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout?.item("reading-chair-1")?.yawDegrees == 20)
        #expect(result.log.allSatisfy { $0.action == .kept })
    }

    @Test func plantsAndFloorLampsAreNotSnapped() throws {
        for id in ["plant-1", "floor-lamp-1"] {
            let (prepared, layout) = try Self.good({ $0.yawDegrees = Angle.normalized($0.yawDegrees + 5) }, id: id)
            let yaw = try #require(layout.item(id)?.yawDegrees)
            let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
            #expect(result.layout?.item(id)?.yawDegrees == yaw, "\(id)")
        }
    }

    @Test func lockedItemsAreNotSnapped() throws {
        let (prepared, layout) = try Self.good(
            {
                $0.yawDegrees = 94
                $0.locked = true
                $0.placedBy = .user
            }, id: "reading-chair-1")
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout?.item("reading-chair-1")?.yawDegrees == 94)
        #expect(result.itemsSnapped == 0)
    }

    @Test func aSnapThatWouldBreakAHardRuleIsNotMade() throws {
        // A 2.4 m sofa turned 4° clockwise (yaw 356), its right end just clear of door-1's approach (x 3.06 to 3.97,
        // z 0 to 0.76). Squared, its back edge would stand at z 0.74, 2 cm into the approach.
        let prepared = try RepairFixtures.prepared("living-rect")
        let sofa = RepairFixtures.item(
            "sofa-1", .sofa, width: 2.4, depth: 0.95, height: 0.85, x: 2.0, z: 1.215, yaw: 356)
        let layout = RepairFixtures.layout(prepared.room, [sofa])
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        var square = layout
        square.items[0].yawDegrees = 0
        #expect(
            RuleCatalog.standard.evaluate(prepared: prepared, layout: square).failingHardRules == ["doorApproachClear"])
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout?.item("sofa-1")?.yawDegrees == 356)
        #expect(result.log.allSatisfy { $0.action == .kept })
    }

    @Test func snappingInTheBayRoomUsesItsDiagonals() throws {
        let prepared = try RepairFixtures.prepared("bedroom-bay")
        // An armchair facing the bay's wall-5 window, turned 2° off the diagonal.
        let chair = RepairFixtures.item(
            "armchair-1", .armchair, width: 0.8, depth: 0.8, height: 0.85, x: 2.2, z: 3.8, yaw: 43)
        let layout = RepairFixtures.layout(prepared.room, [chair])
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        #expect(result.layout?.item("armchair-1")?.yawDegrees == 45, "\(result.log)")
        #expect(result.log.first?.action == .snapped)
    }

    @Test func noSnapOptionLeavesTurnsAlone() throws {
        let (prepared, layout) = try RepairFixtures.turnedSofaAndTable()
        let result = LayoutRepairer.repair(
            layout, in: prepared, options: RepairOptions(snap: false))
        let repaired = try #require(result.layout)
        #expect(try ContractCoding.encoder.encode(repaired) == (try ContractCoding.encoder.encode(layout)))
        #expect(result.log.allSatisfy { $0.action == .kept })
    }
}

extension SnappingTests {
    /// A bookshelf standing flush on `wall` of `room`, its back `turn` degrees off the wall's own direction.
    static func flushBookshelf(on wall: Wall, turn: Double = 0) -> PlacedItem {
        let yaw = Angle.normalized(RoomDirections.yaw(backTo: wall) + turn)
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: yaw)
        let back = wall.segment.point(at: wall.length / 2) + wall.inwardNormal * 0.02
        return RepairFixtures.item(
            "bookshelf-1", .bookshelf, width: 0.9, depth: 0.35, height: 1.8, x: (back + forward * 0.175).x,
            z: (back + forward * 0.175).z, yaw: yaw)
    }

    /// The chunk B review's finding 3, as the final review's M1 amends it (entry 185): in a room one of whose walls is
    /// 0.5° off, a bookshelf flush on any wall, square or turned, turns onto the room's allowed direction nearest the
    /// wall's normal, as the solver places it, and stays against the wall, its back within `mergeTolerance` of it;
    /// turned 0.6° off its wall, it turns onto that same direction. A second repair leaves it as it stands.
    @Test func aBookshelfFlushOnAWallStaysFlush() throws {
        let room = try RoomDirectionsTests.rectangle(turning: 1)
        let prepared = try PreparedRoom(room)
        let directions = RoomDirections(room)
        for wall in room.walls where wall.id != "wall-2" {
            let target = directions.nearest(to: RoomDirections.yaw(backTo: wall)).yaw
            #expect(
                RoomDirections.difference(target, RoomDirections.yaw(backTo: wall), period: 360)
                    <= RoomDirections.mergeTolerance)
            for turn in [0, 0.6] {
                let shelf = Self.flushBookshelf(on: wall, turn: turn)
                #expect(RoomDirections.isAgainst(shelf, wall, constants: .standard))
                let layout = RepairFixtures.layout(room, [shelf])
                #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid, "\(wall.id)")
                let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
                let repaired = try #require(result.layout?.items.first, "\(wall.id): \(result.log)")
                #expect(isClose(repaired.yawDegrees, target, within: 1e-9), "\(wall.id): \(repaired.yawDegrees)")
                #expect(repaired.position == shelf.position)
                #expect(RoomDirections.isAgainst(repaired, wall, constants: .standard), "\(wall.id)")
                #expect(result.report.isValid, "\(wall.id): \(result.report.failingHardRules)")
                let again = LayoutRepairer.repair(
                    RepairFixtures.layout(room, [repaired]), in: prepared, options: .standard)
                #expect(again.log.allSatisfy { $0.action == .kept }, "\(wall.id): \(again.log)")
            }
        }
    }
}

extension SnappingTests {
    /// `living-rect/good` with the sofa and its coffee table moved 0.4 m right and both turned 5° toward the TV, as the
    /// recorded layouts turned a sofa and table a few degrees toward a hearth (the chunk B review's finding 5). The side
    /// table and its lamp, which the sofa's new place would overlap, are left out.
    static func seatingTurnedTowardItsFocus(sofaX: Double = 2.2) throws -> (PreparedRoom, Layout) {
        let prepared = try RepairFixtures.prepared("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.removeAll { $0.id == "side-table-1" || $0.id == "table-lamp-1" }
        // The lounge chair back against wall-3, clear of the moved sofa.
        for index in layout.items.indices where layout.items[index].id == "armchair-1" {
            layout.items[index].position = Vec2(x: 3.825, z: 2.5)
        }
        let sofaCenter = Vec2(x: sofaX, z: 4.3)
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: 185)
        for index in layout.items.indices {
            switch layout.items[index].id {
            case "sofa-1":
                layout.items[index].position = sofaCenter
                layout.items[index].yawDegrees = 185
            case "coffee-table-1":
                layout.items[index].position = sofaCenter + forward * (0.475 + 0.43 + 0.3)
                layout.items[index].yawDegrees = 185
            default:
                break
            }
        }
        return (prepared, layout)
    }

    /// Ruling of 2026-09-29 on finding 5: the sofa and the table it serves snap together, and the pair is kept because
    /// every hard rule still passes and the soft score stays at or above the repair floor, 0.95 of the input's, although
    /// `seatingFacesFocal` rewarded the turn.
    @Test func aSofaAndItsTableTurnedTowardTheirFocusSnapTogether() throws {
        let (prepared, layout) = try Self.seatingTurnedTowardItsFocus()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.isValid, "\(before.failingHardRules)")
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        #expect(repaired.item("sofa-1")?.yawDegrees == 180)
        #expect(repaired.item("coffee-table-1")?.yawDegrees == 180)
        #expect(result.snapsRefusedForScore == 0)
        let after = try #require(result.softScoreAfter)
        #expect(after >= 0.95 * before.softScore - 1e-9, "\(before.softScore) → \(after)")
        // Squared together, the table is still parallel to the sofa: its gap is judged along a square front.
        #expect(result.report.failures("coffeeTableGap").isEmpty)
    }

    /// With a floor of the whole input score, squaring them, which costs `seatingFacesFocal` something, is not made.
    /// The sofa stands 0.8 m off the TV's line, so squared it faces past the quarter of its width the rule allows in
    /// full (Task 6); 0.4 m off, as in the test above, squaring costs nothing.
    @Test func aSnapBelowTheFloorIsNotMade() throws {
        let (prepared, layout) = try Self.seatingTurnedTowardItsFocus(sofaX: 2.6)
        let result = LayoutRepairer.repair(
            layout, in: prepared,
            options: RepairOptions(softScoreFloor: 1.0))
        #expect(result.layout?.item("sofa-1")?.yawDegrees == 185)
        #expect(result.snapsRefusedForScore == 1)
    }
}

extension SnappingTests {
    /// Re-review N2 and ruling 4: the table stood centered on the turned sofa's axis, and after the pair is squared it
    /// still does, since the two turn as one body about the sofa's center (Task 6, item 0).
    @Test func aTableCenteredOnItsSofaStaysCenteredWhenThePairSnaps() throws {
        let (prepared, layout) = try Self.seatingTurnedTowardItsFocus()
        let sofaBefore = try #require(layout.item("sofa-1"))
        let tableBefore = try #require(layout.item("coffee-table-1"))
        #expect(abs((tableBefore.position - sofaBefore.position).dot(sofaBefore.footprint.right)) < 1e-6)
        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout)
        let sofa = try #require(repaired.item("sofa-1"))
        let table = try #require(repaired.item("coffee-table-1"))
        #expect(sofa.yawDegrees == 180 && table.yawDegrees == 180)
        #expect(
            abs((table.position - sofa.position).dot(sofa.footprint.right)) < 1e-5, "\(sofa.position) \(table.position)"
        )
        // Turned about the sofa's center, the sofa stays where it was.
        #expect(isClose(sofa.position, sofaBefore.position, within: 1e-9))
        for id in ["sofa-1", "coffee-table-1"] {
            let entry = try #require(result.log.first { $0.itemID == id })
            #expect(entry.action == .snapped && entry.ruleID == "alignment", "\(entry)")
        }
        #expect(result.itemsMoved == 0 && result.itemsSnapped == 2)
    }

    /// `living-rect`: a sofa backed against `wall-2` in the corner with `wall-1`, turned 7° (yaw 187) with its back
    /// corner 5 mm off `wall-2` and its end corner 5 mm off `wall-1`, and its coffee table 0.43 m in front of it, turned
    /// with it. Valid.
    static func sofaInACornerTurnedWithItsTable() throws -> (PreparedRoom, Layout) {
        let prepared = try RepairFixtures.prepared("living-rect")
        let items = [
            RepairFixtures.item(
                "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 1.1547, z: 4.2695, yaw: 187),
            RepairFixtures.item(
                "coffee-table-1", .coffeeTable, width: 1.2, depth: 0.6, height: 0.43, x: 1.0078, z: 3.0735, yaw: 187),
        ]
        return (prepared, RepairFixtures.layout(prepared.room, items))
    }

    /// Task 6, item 0: a group turns about the center of its anchor, the piece the others serve. Turned about the pair's
    /// common center, the sofa swings sideways about 3 cm and its end goes through `wall-1`, so the snap was refused;
    /// turned about its own center, the sofa stays inside its turned footprint and the table follows it as a rigid body.
    @Test func aSofaAndItsTableTurnAboutTheSofasCenter() throws {
        let (prepared, layout) = try Self.sofaInACornerTurnedWithItsTable()
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        #expect(before.isValid, "\(before.failingHardRules)")
        let sofaBefore = try #require(layout.item("sofa-1"))
        let tableBefore = try #require(layout.item("coffee-table-1"))

        // The old pivot, the pair's common center, breaks containment.
        var aboutCommonCenter = layout
        let common = (sofaBefore.position + tableBefore.position) * 0.5
        for index in aboutCommonCenter.items.indices {
            let item = aboutCommonCenter.items[index]
            aboutCommonCenter.items[index].position = common + (item.position - common).rotated(byDegrees: -7)
            aboutCommonCenter.items[index].yawDegrees = 180
        }
        #expect(
            RuleCatalog.standard.evaluate(prepared: prepared, layout: aboutCommonCenter).failingHardRules
                == ["containment"])

        let result = LayoutRepairer.repair(layout, in: prepared, options: .standard)
        let repaired = try #require(result.layout, "\(result.rejection?.message ?? "")")
        let sofa = try #require(repaired.item("sofa-1"))
        let table = try #require(repaired.item("coffee-table-1"))
        #expect(sofa.yawDegrees == 180 && table.yawDegrees == 180)
        // The sofa turns in place; the table keeps its place across the sofa's front.
        #expect(sofa.position == sofaBefore.position, "\(sofa.position)")
        let expected = sofaBefore.position + (tableBefore.position - sofaBefore.position).rotated(byDegrees: -7)
        #expect(isClose(table.position, expected, within: 1e-5), "\(table.position) \(expected)")
        // The fixture's coordinates are rounded to 0.1 mm, so the table was centered on the sofa to that.
        #expect(abs((table.position - sofa.position).dot(sofa.footprint.right)) < 1e-3)
        let sofaEntry = try #require(result.log.first { $0.itemID == "sofa-1" })
        let tableEntry = try #require(result.log.first { $0.itemID == "coffee-table-1" })
        #expect(sofaEntry.action == .snapped && sofaEntry.displacement == 0, "\(sofaEntry)")
        #expect(tableEntry.action == .snapped && tableEntry.displacement > 0.1, "\(tableEntry)")
        #expect(tableEntry.note.contains("about the center of sofa-1"), "\(tableEntry.note)")
        #expect(result.itemsMoved == 0 && result.itemsSnapped == 2)
    }

    /// The final review's M1: in a room whose walls are a fraction of a degree off square, repair turns an item against
    /// a wall onto the room's allowed direction nearest the wall's normal, as the solver places it, not onto the wall's
    /// own normal. A layout the solver returned there comes back untouched, and every yaw a repair sets is allowed.
    @Test func repairTurnsItemsOntoTheRoomsDirectionsInAnOffSquareRoom() async throws {
        let room = try RoomDirectionsTests.offSquareLivingRect()
        let prepared = try PreparedRoom(room)
        let yaws = RoomDirections(room).yaws
        func allowed(_ yaw: Double) -> Bool {
            yaws.contains { RoomDirections.difference($0, yaw, period: 360) < 1e-9 }
        }
        #expect(!allowed(RoomDirections.yaw(backTo: try #require(room.wall("wall-2")))))

        // The fixture's good layout, square to the room before its corner moved: every turn lands on an allowed yaw,
        // and the log names it.
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good").validated(in: room)
        let squared = LayoutRepairer.repair(good, in: prepared, options: .standard)
        let repaired = try #require(squared.layout, "\(squared.rejection?.message ?? "")")
        let turned = squared.log.filter { abs($0.rotation) > 1e-9 }
        #expect(!turned.isEmpty)
        for entry in turned {
            let item = try #require(repaired.item(entry.itemID))
            #expect(allowed(item.yawDegrees), "\(entry.itemID) at \(item.yawDegrees)")
        }
        for entry in turned where entry.action == .snapped && entry.note.contains("onto the room's direction at") {
            let item = try #require(repaired.item(entry.itemID))
            let text = String(format: "%.1f", item.yawDegrees)
            let shown = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
            #expect(entry.note.contains("onto the room's direction at \(shown)°"), "\(entry.note)")
        }

        // A layout the solver returned in that room needs nothing.
        let (_, intent, kept) = try IntentFixtures.load("living-rect--family-movie-nights")
        let output = await LayoutSolver.solve(
            SolverInput(
                room: prepared, intent: intent, keptItems: kept, seed: 1, createdAt: SolverFixtures.date,
                options: SolverFixtures.options))
        let solved = try #require(output.layouts.first?.layout, "\(output.notes)")
        #expect(solved.items.allSatisfy { allowed($0.yawDegrees) })
        let again = LayoutRepairer.repair(solved, in: prepared, options: .standard)
        #expect(again.log.allSatisfy { $0.action == .kept }, "\(again.log.filter { $0.action != .kept })")
        #expect(try ContractCoding.encoder.encode(try #require(again.layout)) == ContractCoding.encoder.encode(solved))
    }
}
