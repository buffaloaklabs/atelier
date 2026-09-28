import Foundation
import Testing

@testable import AtelierCore

/// An item that `containment` accepts because it pokes less than its 1 cm tolerance into a wall is judged as if it
/// stood flush against that wall.
struct WallContactTests {
    /// A 5 × 4 m room with a sliding door in its top wall (`wall-4`, z = 0) between x = 2.1 and 3.0.
    private func room() throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 2.0, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// Where an item stands and the wall it is pushed into.
    enum Wall: String, CaseIterable, Sendable {
        /// The bottom wall (z = 4), behind the item: it faces up the page.
        case behind
        /// The left wall (x = 0), beside the item, which stands in the bottom-left corner.
        case side
    }

    struct Piece: Sendable, CustomStringConvertible {
        var kind: FurnitureKind
        var size: ItemSize
        var description: String { kind.rawValue }
    }

    static let pieces = [
        Piece(kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6)),
        Piece(kind: .bookshelf, size: ItemSize(width: 0.9, depth: 0.35, height: 1.8)),
        Piece(kind: .sofa, size: ItemSize(width: 2.1, depth: 0.95, height: 0.85)),
        Piece(kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75)),
        Piece(kind: .diningTable, size: ItemSize(width: 1.8, depth: 0.9, height: 0.75)),
    ]

    /// The rules that measure from an item's edge to a wall. Others, such as `deadZone`, move smoothly with the item.
    static let wallRules: Set<RuleID> = [
        "passageConnectivity", "wallAnchoring", "bedSideAccess", "deskChairClearance", "diningClearance", "rugSizing",
        "furnitureScale",
    ]

    /// `piece` facing up the page (yaw 180) against `wall`, `depth` meters into it.
    private func layout(_ piece: Piece, against wall: Wall, depth: Double, in room: Room) -> Layout {
        let halfWidth = piece.size.width / 2
        let halfDepth = piece.size.depth / 2
        let position: Vec2
        switch wall {
        case .behind: position = Vec2(x: 2.5, z: 4 - halfDepth + depth)
        case .side: position = Vec2(x: halfWidth - depth, z: 4 - halfDepth)
        }
        let item = PlacedItem(
            id: "\(piece.kind.rawValue)-1", kind: piece.kind, name: piece.kind.rawValue, size: piece.size,
            position: position, yawDegrees: 180, elevation: 0, mount: .floor, locked: false, placedBy: .designer,
            zoneID: nil, rationale: nil)
        return makeLayout(items: [item], roomID: room.id)
    }

    @Test(arguments: pieces, Wall.allCases)
    func anItemWithinToleranceOfAWallIsJudgedAsFlush(piece: Piece, wall: Wall) throws {
        let room = try room()
        let flush = RuleCatalog.standard.evaluate(room: room, layout: layout(piece, against: wall, depth: 0, in: room))
        #expect(flush.isValid, "\(flush.findings.filter { $0.status == .fail }.map(\.message))")
        for depth in [0.005, 0.009] {
            let report = RuleCatalog.standard.evaluate(
                room: room, layout: layout(piece, against: wall, depth: depth, in: room))
            #expect(report.failures("containment").isEmpty, "\(depth) m into the wall")
            #expect(report.isValid == flush.isValid, "\(depth) m: \(report.failures("passageConnectivity"))")
            for summary in flush.summaries where Self.wallRules.contains(summary.ruleID) {
                let other = try #require(report.summary(summary.ruleID))
                switch (summary.score, other.score) {
                case (nil, nil):
                    break
                case (let a?, let b?):
                    #expect(abs(a - b) <= 0.01, "\(summary.ruleID) at \(depth) m: \(a) flush, \(b)")
                default:
                    Issue.record(
                        "\(summary.ruleID) at \(depth) m: \(String(describing: summary.score)) flush, \(String(describing: other.score))"
                    )
                }
            }
            let unmeasured = report.findings.filter { $0.message.contains("Could not measure") }
            #expect(unmeasured.isEmpty, "\(depth) m: \(unmeasured.map(\.message))")
        }
    }

    @Test func aNarrowBedIntoItsSideWallIsReachedFromTheOpenSide() throws {
        let room = try room()
        let bed = Piece(kind: .bed, size: ItemSize(width: 1.0, depth: 2.0, height: 0.6))
        let context = RuleContext(room: room, layout: layout(bed, against: .side, depth: 0.005, in: room))
        // Facing up the page, the bed's local +x (its `right`) points to −x, into the left wall.
        #expect(context.accessPoints.map(\.side) == [.left])
    }

    @Test func aSweepStopsAtAWallJustBehindTheMovingEdge() throws {
        let room = try room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        // An edge 5 mm beyond the bottom wall, moving further out: it is already against the wall.
        let edge = Segment(a: Vec2(x: 1, z: 4.005), b: Vec2(x: 2, z: 4.005))
        #expect(context.wallDistance(from: edge, direction: Vec2(x: 0, z: 1)) == 0)
        // 2 cm beyond it is past the tolerance, and nothing lies ahead.
        let far = Segment(a: Vec2(x: 1, z: 4.02), b: Vec2(x: 2, z: 4.02))
        #expect(context.wallDistance(from: far, direction: Vec2(x: 0, z: 1)) == .infinity)
    }

    @Test func itemsSideBySideDoNotHoldEachOthersEdges() throws {
        // Two pieces touching side by side, one 5 mm deeper: sweeping the shallower one's front edge forward is not
        // stopped by the other's corner behind it.
        let room = try room()
        let items = [
            makeItem(
                id: "a", kind: .sideboard, size: ItemSize(width: 1.0, depth: 0.45, height: 0.8),
                position: Vec2(x: 1.5, z: 2)),
            makeItem(
                id: "b", kind: .sideboard, size: ItemSize(width: 1.0, depth: 0.45, height: 0.8),
                position: Vec2(x: 2.5, z: 1.995)),
        ]
        let context = RuleContext(room: room, layout: makeLayout(items: items, roomID: room.id))
        let a = items[0].footprint
        #expect(isClose(context.clearDistance(from: a.frontEdge, direction: a.forward, ignoring: ["a"]), 1.775))
    }
}
