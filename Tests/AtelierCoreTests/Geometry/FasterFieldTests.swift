import Foundation
import Testing

@testable import AtelierCore

/// The clearance field `AtelierCore` builds against the field as it was before M3 Task 8 (`ReferenceClearanceField`),
/// bit for bit: every cell's clearance and refined width, every entry's widths in full and settled down to half a
/// walkway, a windowed search with cell limits, and the walkway route and widest path between every pair of entries.
struct FasterFieldTests {
    /// How many random single-item layouts each fixture room gets, besides its fixture layouts: 200, the brief's
    /// number, with `ATELIER_FIELD_REFERENCE_ALL=1` (which the release stage of `just solver-targets` sets), and 20 in
    /// `just check`, where the 200 cost about 9 CPU minutes of a debug build (as `ATELIER_PERTURB_ALL_FIXTURES` does
    /// for the perturbation test, entry 79).
    static let randomLayoutsPerRoom =
        ProcessInfo.processInfo.environment["ATELIER_FIELD_REFERENCE_ALL"] == "1" ? 200 : 20

    @Test(arguments: fixtureCatalog.rooms())
    func fieldIsUnchangedByTheFasterBuild(room name: String) throws {
        let room = try fixtureCatalog.room(name)
        let prepared = try PreparedRoom(room)
        let reference = ReferenceClearanceLayer(
            outline: prepared.outline, obstacles: prepared.blockingFeatures.map(\.footprint.shape),
            openings: prepared.entries.compactMap { $0.segment(in: prepared.room) }, cellSize: prepared.cellSize)
        var layouts = try fixtureCatalog.layouts(forRoom: name).map {
            (name: $0, items: try fixtureCatalog.layout(room: name, variant: $0).items)
        }
        var generator = ContactContinuityTests.SeededGenerator(state: 0xF1E1_D000 + UInt64(name.utf8.count))
        for index in 0..<Self.randomLayoutsPerRoom {
            let item = ContactContinuityTests.randomPose(in: prepared.room, using: &generator)
            layouts.append((name: "random-\(index)", items: [item]))
        }
        for layout in layouts {
            let shapes = layout.items.filter(\.occupiesFloor).map(\.footprint.shape)
            let field = ClearanceField(layer: prepared.clearanceLayer, adding: shapes)
            let old = ReferenceClearanceField(layer: reference, adding: shapes)
            try compare(field, old, prepared: prepared, label: "\(name)/\(layout.name)")
        }
    }

    private func compare(
        _ field: ClearanceField, _ old: ReferenceClearanceField, prepared: PreparedRoom, label: String
    ) throws {
        try #require(field.columns == old.columns && field.rows == old.rows, "\(label): grid")
        let count = field.columns * field.rows
        var mismatched = 0
        for index in 0..<count {
            let center = field.center(of: index)
            if field.clearance(at: center).bitPattern != old.clearance(at: center).bitPattern
                || field.width(ofCell: index).bitPattern != old.width(ofCell: index).bitPattern
            {
                mismatched += 1
            }
        }
        #expect(mismatched == 0, "\(label): \(mismatched) cells differ")
        let floor = prepared.constants.minimumPassageWidth / 2 - 1e-9
        var seeds: [(id: String, point: Vec2, cell: Int)] = []
        for entry in prepared.entries {
            guard let point = prepared.interiorPoints[entry.id], let cell = field.index(of: point) else { continue }
            seeds.append((entry.id, point, cell))
            let seed = [(index: cell, value: field.exactClearance(at: point))]
            #expect(seed[0].value.bitPattern == old.exactClearance(at: point).bitPattern, "\(label): seed \(entry.id)")
            #expect(
                field.bottleneck(from: seed).map(\.bitPattern) == old.bottleneck(from: seed).map(\.bitPattern),
                "\(label): widths from \(entry.id)")
            #expect(
                field.bottleneck(from: seed, settlingDownTo: floor).map(\.bitPattern)
                    == old.bottleneck(from: seed, settlingDownTo: floor).map(\.bitPattern),
                "\(label): settled widths from \(entry.id)")
        }
        let pairs = seeds.indices.flatMap { first in seeds.indices.filter { $0 > first }.map { (first, $0) } }
        for (first, second) in pairs.map({ (seeds[$0.0], seeds[$0.1]) }) {
            let width = prepared.constants.minimumPassageWidth
            let route = field.route(from: first.point, to: second.point, minimumWidth: width, snapRadius: 0.15)
            let oldRoute = old.route(from: first.point, to: second.point, minimumWidth: width, snapRadius: 0.15)
            let bits: ([Vec2]?) -> [[UInt64]]? = { $0?.map { [$0.x.bitPattern, $0.z.bitPattern] } }
            #expect(bits(route) == bits(oldRoute), "\(label): route \(first.id) to \(second.id)")
            #expect(
                field.widestPath(from: first.point, to: second.point, snapRadius: 0.15).bitPattern
                    == old.widestPath(from: first.point, to: second.point, snapRadius: 0.15).bitPattern,
                "\(label): widest path \(first.id) to \(second.id)")
        }
        // A windowed search, as a last step inside a grown use zone makes: the cells within 0.8 m of the first entry's
        // start, from that cell to the farthest one, every seventh cell charged at most a quarter of its width.
        if let start = seeds.first {
            let reach = BoundingBox(
                min: start.point - Vec2(x: 0.8, z: 0.8), max: start.point + Vec2(x: 0.8, z: 0.8))
            let cells = field.cells(in: reach) { $0.distance(to: start.point) <= 0.8 }
            if let target = cells.max(by: {
                field.center(of: $0).distance(to: start.point) < field.center(of: $1).distance(to: start.point)
            }) {
                let seed = [(index: start.cell, value: field.width(ofCell: start.cell) / 2)]
                let limit: (Int) -> Double = { $0 % 7 == 0 ? field.width(ofCell: $0) / 4 : .infinity }
                let oldLimit: (Int) -> Double = { $0 % 7 == 0 ? old.width(ofCell: $0) / 4 : .infinity }
                #expect(
                    field.bottleneck(from: seed, to: target, within: cells, cellLimit: limit).bitPattern
                        == old.bottleneck(from: seed, to: target, within: cells, cellLimit: oldLimit).bitPattern,
                    "\(label): windowed search")
            }
        }
    }
}
