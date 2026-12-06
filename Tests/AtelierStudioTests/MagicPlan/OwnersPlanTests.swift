import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The importer against the owner's own MagicPlan plan (decision 359). Runs only when the owner names a plan:
/// `ATELIER_MAGICPLAN_ORACLE_PLAN` holds the path of a `plan.xml` or of the folder holding one. Every expected value is
/// read from that file at run time, through the reader alone, and compared with what the importer makes of it; nothing
/// of the owner's houses is written in this file, and the test prints no room's label, no project and no path, only
/// MagicPlan's room types, floor positions and differences. `ATELIER_MAGICPLAN_ORACLE_PROBLEMS`, when set, is the number
/// of rooms the owner expects to fail validation (an opening above the ceiling), checked exactly.
struct OwnersPlanTests {
    static var plan: URL? {
        ProcessInfo.processInfo.environment["ATELIER_MAGICPLAN_ORACLE_PLAN"].map { URL(fileURLWithPath: $0) }
    }

    static var expectedProblems: Int? {
        ProcessInfo.processInfo.environment["ATELIER_MAGICPLAN_ORACLE_PROBLEMS"].flatMap { Int($0) }
    }

    static var isAvailable: Bool { plan != nil }

    /// Width, sill and top: MagicPlan stores the typed value, so the importer must keep it (3 mm, the coordinator's
    /// ruling).
    static let sizeTolerance = 0.003
    /// An opening's center along its wall, in the floor's frame (15 mm, decision 359).
    static let offsetTolerance = 0.015

    @Test(.enabled(if: isAvailable)) func theNamedPlanRoundTrips() throws {
        let url = try #require(Self.plan)
        let data = try MagicPlanImporter.planData(at: url)
        let file = try MagicPlanPlanFile(data: data)
        let result = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data)
        var foundIndex = 0
        var compared = 0
        var failures: [String] = []
        var worst: [String: (offset: Double, width: Double, sill: Double, top: Double, vertex: Double)] = [:]
        var problems = 0
        var needsPeak = 0
        var otherProblems = 0
        var doorProblems = 0
        var ceilingMismatches = 0
        for floor in file.floors {
            for (roomIndex, raw) in floor.rooms.enumerated() {
                let found = result.rooms[foundIndex]
                foundIndex += 1
                let place = "floor \(floor.position) room \(roomIndex + 1) (\(raw.type))"
                let key = "floor \(floor.position), \(raw.type)"
                if !found.issues.isEmpty {
                    problems += 1
                    // Openings above the ceiling ask for the room's highest point (decision 364); anything else is
                    // listed as it is.
                    let room = found.extracted.room
                    // A window may rise into a vault; a door or passage above the ceiling is a door to correct.
                    let tall = room.openings.filter { $0.sillHeight + $0.height > room.ceilingHeight + 1e-6 }
                    let above = tall.filter { $0.kind == .window }
                    let doors = tall.filter { $0.kind != .window }
                    let others = found.issues.filter { !$0.path.hasSuffix("/height") }
                    if !doors.isEmpty {
                        doorProblems += 1
                        let top = doors.map { $0.sillHeight + $0.height }.max()!
                        print(
                            String(
                                format: "  door above the ceiling: %@: %d door(s) or passage(s), the highest top %.2f "
                                    + "m against a %.2f m ceiling", place, doors.count, top, room.ceilingHeight))
                    }
                    if !above.isEmpty {
                        needsPeak += 1
                        let top = above.map { $0.sillHeight + $0.height }.max()!
                        print(
                            String(
                                format: "  needs a highest point: %@: %d opening(s) above the %.2f m ceiling, the "
                                    + "highest top %.2f m", place, above.count, room.ceilingHeight, top))
                    }
                    for issue in others { print("  other problem: \(place): \(issue.problem)") }
                    if !others.isEmpty { otherProblems += 1 }
                }
                let room = found.extracted.room
                let world = Vec2(x: room.provenance.worldFromRoom?[12] ?? 0, z: room.provenance.worldFromRoom?[14] ?? 0)
                // Ceiling chain.
                let expectedCeiling = raw.ceilingHeight ?? floor.ceilingHeight ?? MagicPlanDefaults.ceilingHeight
                if abs(room.ceilingHeight - expectedCeiling) > 1e-9 { ceilingMismatches += 1 }
                // Every imported vertex is one of the file's, to 0.1 mm.
                let rawVertices = raw.points.map { raw.origin + $0 }
                var vertexError = 0.0
                for vertex in room.outline {
                    let nearest = rawVertices.map { $0.distance(to: vertex + world) }.min() ?? .infinity
                    vertexError = max(vertexError, nearest)
                }
                var entry = worst[key] ?? (0, 0, 0, 0, 0)
                entry.vertex = max(entry.vertex, vertexError)
                if vertexError > 1e-4 { failures.append("\(place): a vertex \(vertexError) m off the file's") }
                // Every listed opening, at its center, with its width, sill and top.
                for item in raw.items {
                    guard let kind = Self.kind(item) else { continue }
                    let count = raw.points.count
                    guard item.wallIndex < count else { continue }
                    let a = raw.origin + raw.points[item.wallIndex]
                    let b = raw.origin + raw.points[(item.wallIndex + 1) % count]
                    let wall = Segment(a: a, b: b)
                    let center = wall.point(at: item.u * wall.length)
                    let match = room.openings.filter { Self.sameKind($0.kind, kind) }.compactMap {
                        opening -> (Opening, Double)? in
                        guard let span = opening.segment(in: room) else { return nil }
                        return (opening, (span.midpoint + world).distance(to: center))
                    }.min { $0.1 < $1.1 }
                    let overhang = max(
                        item.width / 2 - item.u * wall.length, item.u * wall.length + item.width / 2 - wall.length, 0)
                    guard let (opening, distance) = match else {
                        if overhang <= MagicPlanImporter.overhangTolerance {
                            failures.append("\(place): a \(item.symbolID) is missing")
                        }
                        continue
                    }
                    compared += 1
                    let clamped = overhang > 0
                    let values = item.symbolInstanceID.flatMap { floor.symbolValues[$0] } ?? [:]
                    let editedHeight = values["wallItemHeight"].flatMap { Double($0) }
                    let editedSill = values["wallItemDistanceToFloor"].flatMap { Double($0) }
                    let isWindow = kind == .window
                    let sill =
                        editedSill ?? (isWindow && item.element != .wideOpening ? MagicPlanDefaults.windowSill : 0)
                    let toCeiling = item.element == .wideOpening || (editedHeight.map { $0 <= 0 } ?? false)
                    let top =
                        toCeiling
                        ? room.ceilingHeight
                        : sill
                            + (editedHeight
                                ?? (isWindow ? MagicPlanDefaults.windowHeight : MagicPlanDefaults.doorHeight))
                    let errors = (
                        offset: clamped ? 0 : distance, width: clamped ? 0 : abs(opening.width - item.width),
                        sill: abs(opening.sillHeight - sill), top: abs(opening.sillHeight + opening.height - top)
                    )
                    entry.offset = max(entry.offset, errors.offset)
                    entry.width = max(entry.width, errors.width)
                    entry.sill = max(entry.sill, errors.sill)
                    entry.top = max(entry.top, errors.top)
                    if errors.offset > Self.offsetTolerance || errors.width > Self.sizeTolerance
                        || errors.sill > Self.sizeTolerance || errors.top > Self.sizeTolerance
                    {
                        failures.append("\(place): a \(item.symbolID) off by \(errors)")
                    }
                }
                worst[key] = entry
            }
        }
        print(
            "Owner's plan: \(compared) openings compared in \(foundIndex) rooms; \(failures.count) outside tolerance.")
        print(
            "Rooms that do not validate yet: \(problems), of which \(needsPeak) need a highest point, \(doorProblems) "
                + "have a door above the ceiling and \(otherProblems) have another problem. Ceiling heights off the chain: \(ceilingMismatches)."
        )
        for (key, entry) in worst.sorted(by: { $0.key < $1.key }) {
            print(
                String(
                    format: "  %@: worst offset %.1f mm, width %.2f mm, sill %.2f mm, top %.2f mm, vertex %.2f mm",
                    key, entry.offset * 1000, entry.width * 1000, entry.sill * 1000, entry.top * 1000,
                    entry.vertex * 1000))
        }
        for failure in failures { print("  outside tolerance: \(failure)") }
        #expect(compared > 0)
        #expect(failures.isEmpty)
        #expect(ceilingMismatches == 0)
        if let expected = Self.expectedProblems { #expect(problems == expected) }
    }

    /// Every automatic twin, as the importer places it, stands within a wall's width of the opening another room lists
    /// as its own, as the file places that one: the frame and the rule that ignores `rotation` agree across rooms.
    @Test(.enabled(if: isAvailable)) func theNamedPlansTwinsLineUp() throws {
        let url = try #require(Self.plan)
        let data = try MagicPlanImporter.planData(at: url)
        let file = try MagicPlanPlanFile(data: data)
        let result = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data)
        var failures = 0
        var twins = 0
        var index = 0
        for floor in file.floors {
            let rooms = result.rooms[index..<(index + floor.rooms.count)].map(\.extracted.room)
            index += floor.rooms.count
            let reach = MagicPlanImporter.wallReach(file: file, floor: floor)
            // The openings each room lists as its own, where the file puts them.
            let originals: [[(Opening.Kind, Vec2)]] = floor.rooms.map { raw in
                raw.items.compactMap { item in
                    guard !item.autoCreated, let kind = Self.kind(item) else { return nil }
                    return Self.center(of: item, in: raw).map { (kind, $0) }
                }
            }
            for (roomIndex, raw) in floor.rooms.enumerated() {
                let room = rooms[roomIndex]
                let world = Vec2(x: room.provenance.worldFromRoom?[12] ?? 0, z: room.provenance.worldFromRoom?[14] ?? 0)
                for item in raw.items where item.autoCreated {
                    guard let kind = Self.kind(item), let center = Self.center(of: item, in: raw) else { continue }
                    twins += 1
                    // The twin as imported: the opening of its kind nearest the file's center.
                    let imported = room.openings.filter { Self.sameKind($0.kind, kind) }.compactMap {
                        $0.segment(in: room).map { $0.midpoint + world }
                    }.min { $0.distance(to: center) < $1.distance(to: center) }
                    guard let imported else {
                        failures += 1
                        continue
                    }
                    let lined = originals.enumerated().contains { other, list in
                        other != roomIndex
                            && list.contains { Self.sameKind($0.0, kind) && $0.1.distance(to: imported) <= reach }
                    }
                    if !lined { failures += 1 }
                }
            }
        }
        print("Owner's plan: \(twins) automatic twins; \(failures) without their original in a neighbor.")
        #expect(failures == 0)
    }

    /// An item's center in its floor's frame, read from the file alone.
    private static func center(of item: MagicPlanPlanFile.WallItem, in raw: MagicPlanPlanFile.Room) -> Vec2? {
        let count = raw.points.count
        guard item.wallIndex >= 0, item.wallIndex < count else { return nil }
        let wall = Segment(
            a: raw.origin + raw.points[item.wallIndex], b: raw.origin + raw.points[(item.wallIndex + 1) % count])
        return wall.point(at: item.u * wall.length)
    }

    private static func kind(_ item: MagicPlanPlanFile.WallItem) -> Opening.Kind? {
        if item.element == .wideOpening || item.symbolID == "dooropening" { return .passage }
        if item.symbolID.hasPrefix("window") { return .window }
        if item.symbolID.hasPrefix("door") { return .door }
        return nil
    }

    private static func sameKind(_ a: Opening.Kind, _ b: Opening.Kind) -> Bool {
        (a == .window) == (b == .window) && (a == .passage) == (b == .passage)
    }
}
