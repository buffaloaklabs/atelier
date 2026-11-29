import Foundation
import Testing

@testable import AtelierCore

/// The preferences Task 10 of M3 gave `beside` and `flanking`, each measured just inside and 1 cm past its bound, as
/// `everyRelationsSenseIsMeasuredAsDefined` measures the senses, and the hand intent that now states a relation it
/// left out.
struct RelationPreferenceTests {
    private typealias F = RelationFixtures

    /// `beside` a seat prefers the item's center within the front `besideFrontShare` of the seat's side: an armchair
    /// 0.8 m deep facing +z from z = 2 has its side from z = 1.6 (back) to 2.4 (front). Beside a bed, the preference is
    /// not counted.
    @Test func besidePrefersTheFrontOfTheSide() throws {
        let room = try fixtureCatalog.room("living-rect")
        let c = RuleConstants.standard
        let chair = F.item("chair", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2)
        let beside = Relationship.beside(item: "lamp", target: .item(id: "chair"), side: .either, gapRange: nil)
        func lamp(z: Double) -> PlacedItem { F.item("lamp", .floorLamp, width: 0.3, depth: 0.3, x: 2.6, z: z) }
        let edge = 2.4 - c.besideFrontShare * 0.8

        let level = try F.check(beside, [chair, lamp(z: 2)], in: room)
        #expect(level.status == .holds && level.preferencesMet == 2 && level.preferencesTotal == 2)
        let atTheEdge = try F.check(beside, [chair, lamp(z: edge)], in: room)
        #expect(atTheEdge.status == .holds && atTheEdge.preferencesMet == 2)
        let pastIt = try F.check(beside, [chair, lamp(z: edge - 0.01)], in: room)
        #expect(pastIt.status == .holds && pastIt.preferencesMet == 1 && pastIt.preferencesTotal == 2)
        // At the very front of the side the preference holds; the sense still ends at the side's back.
        #expect(try F.check(beside, [chair, lamp(z: 2.4)], in: room).preferencesMet == 2)
        #expect(try F.check(beside, [chair, lamp(z: 1.59)], in: room).status == .broken)

        // Beside a bed (here a nightstand at its head), the preference is not counted.
        let bed = F.item("bed", .bed, width: 1.5, depth: 2, x: 2, z: 1)
        let byTheBed = Relationship.beside(item: "stand", target: .item(id: "bed"), side: .either, gapRange: nil)
        let stand = F.item("stand", .nightstand, width: 0.5, depth: 0.4, x: 3.02, z: 0.2)
        let atTheHead = try F.check(byTheBed, [bed, stand], in: room)
        #expect(atTheHead.status == .holds && atTheHead.preferencesMet == 1 && atTheHead.preferencesTotal == 1)

        // An opening or a wall point has no footprint, so neither.
        let door = Relationship.beside(item: "lamp", target: .opening(id: "door-1"), side: .either, gapRange: nil)
        let prepared = try PreparedRoom(room)
        let opening = try #require(prepared.room.opening("door-1"))
        let segment = try #require(opening.segment(in: prepared.room))
        let inward = try #require(opening.inwardNormal(in: prepared.room))
        let position = segment.b + segment.direction * 0.3 + inward * 0.2
        let byTheDoor = try F.check(
            door, [F.item("lamp", .floorLamp, width: 0.3, depth: 0.3, x: position.x, z: position.z)], in: room)
        #expect(byTheDoor.preferencesTotal == 1)
    }

    /// The poses in an order that does not depend on it, for comparing two lists as multisets.
    private static func sorted(_ poses: [Pose]) -> [Pose] {
        poses.sorted { a, b in
            (a.position.x, a.position.z, a.yawDegrees) < (b.position.x, b.position.z, b.yawDegrees)
        }
    }

    /// `poses` with those meeting `preferred` first, each group in its order.
    private static func partition(_ poses: [Pose], by preferred: (Pose) -> Bool) -> [Pose] {
        poses.filter(preferred) + poses.filter { !preferred($0) }
    }

    private static func proposer(for kind: FurnitureKind, size: ItemSize, room: PreparedRoom) -> Proposer {
        let item = IntentFixtures.intentItem("item", kind)
        return Proposer(
            item: item, size: size, relationships: [], zones: [], placed: [], room: room, directions: room.directions,
            constants: room.constants)
    }

    /// `beside`'s generator, called directly: beside a seat, the same poses as without the partition, as a multiset,
    /// with those level with the front `besideFrontShare` of its side first and each group in the old order; beside a
    /// bed, the old order unchanged.
    @Test func besidesGeneratorPartitionsOnlyBesideASeat() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let proposer = Self.proposer(for: .floorLamp, size: ItemSize(width: 0.3, depth: 0.3, height: 1.6), room: room)

        var chair = RelationTarget(box: F.item("chair", .armchair, width: 0.8, depth: 1.4, x: 2, z: 2.5).footprint)
        chair.kind = .armchair
        let old = proposer.beside(chair, side: .either, range: nil, partitioned: false)
        let new = proposer.beside(chair, side: .either, range: nil)
        let box = try #require(chair.box)
        let preferred = { (pose: Pose) in
            RelationGeometry.Context.isBesideFront(pose.position, of: box, constants: room.constants)
        }
        #expect(old.contains { !preferred($0) }, "the slides reach the back of a 1.4 m side")
        #expect(old != new, "the partition moves a pose")
        #expect(Self.sorted(new) == Self.sorted(old))
        #expect(new == Self.partition(old, by: preferred))

        var bed = RelationTarget(box: F.item("bed", .bed, width: 1.5, depth: 2, x: 2, z: 1.5).footprint)
        bed.kind = .bed
        let besideTheBed = proposer.beside(bed, side: .either, range: nil)
        #expect(besideTheBed == proposer.beside(bed, side: .either, range: nil, partitioned: false))
    }

    /// `flanking`'s generator, called directly: the same poses as without the partition, as a multiset, with those
    /// whose back lies within `nightstandGapIdeal`'s upper bound of the bed's head line first, each group in the old
    /// order.
    @Test func flankingsGeneratorPutsTheHeadLineFirst() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let size = ItemSize(width: 0.45, depth: 0.4, height: 0.6)
        let proposer = Self.proposer(for: .nightstand, size: size, room: room)
        var bed = RelationTarget(box: F.item("bed", .bed, width: 1.5, depth: 2.1, x: 2, z: 1.05).footprint)
        bed.kind = .bed
        let old = proposer.flanking(bed, members: ["item"], partitioned: false)
        let new = proposer.flanking(bed, members: ["item"])
        let box = try #require(bed.box)
        let preferred = { (pose: Pose) in
            let back = (pose.position - box.backEdge.midpoint).dot(box.forward) - size.depth / 2
            return abs(back) <= room.constants.nightstandGapIdeal.upperBound + 1e-9
        }
        #expect(old.contains { !preferred($0) }, "the steps reach past the head line")
        #expect(old != new, "the partition moves a pose")
        #expect(Self.sorted(new) == Self.sorted(old))
        #expect(new == Self.partition(old, by: preferred))
    }

    /// `flanking` prefers each item's back within `nightstandGapIdeal`'s upper bound of the target's back line: a bed
    /// facing +z from z = 1, 2 m long, has its head on z = 0, and a nightstand 0.4 m deep has its back 0.2 m behind
    /// its center.
    @Test func flankingPrefersTheHeadLine() throws {
        let room = try fixtureCatalog.room("living-rect")
        let c = RuleConstants.standard
        let bed = F.item("bed", .bed, width: 1.5, depth: 2, x: 2, z: 1)
        func nightstand(back: Double) -> PlacedItem {
            F.item("left", .nightstand, width: 0.5, depth: 0.4, x: 0.98, z: back + 0.2)
        }
        let flanking = Relationship.flanking(items: ["left"], target: .item(id: "bed"))
        let reach = c.nightstandGapIdeal.upperBound

        let level = try F.check(flanking, [bed, nightstand(back: 0)], in: room)
        #expect(level.status == .holds && level.preferencesMet == 2 && level.preferencesTotal == 2)
        #expect(try F.check(flanking, [bed, nightstand(back: reach)], in: room).preferencesMet == 2)
        let pastIt = try F.check(flanking, [bed, nightstand(back: reach + 0.01)], in: room)
        #expect(pastIt.status == .holds && pastIt.preferencesMet == 1 && pastIt.preferencesTotal == 2)
        // Behind the head line counts the same as ahead of it.
        #expect(try F.check(flanking, [bed, nightstand(back: -reach)], in: room).preferencesMet == 2)
        #expect(try F.check(flanking, [bed, nightstand(back: -reach - 0.01)], in: room).preferencesMet == 1)
    }

    /// `fireplace-gathering` validates in its room with its kept items, and centers its sofa on the fireplace. (The
    /// bench at the bed's foot went to the owner as a rule proposal instead of a `calm-guest-room` edit.)
    @Test func theEditedIntentValidates() throws {
        let (room, _, kept) = try IntentFixtures.load("living-l-shaped--fireplace-gathering")
        let raw = try fixtureCatalog.intent("living-l-shaped--fireplace-gathering")
        let hearth = try raw.validated(in: room.room, keptItems: kept)
        #expect(hearth.relationships.contains(.centeredOn(item: "sofa-1", target: .feature(id: "fireplace-1"))))
    }
}
