import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

/// The hand-written design intent for each eval case (`Fixtures/intents/`).
struct FixtureIntentTests {
    @Test func everyIntentLoadsValidatesAndMatchesItsCase() throws {
        let cases = try EvalSuite.load(from: repositoryRoot.appending(path: "Evals/cases"), fixtures: fixtures)
        #expect(cases.count == 16)
        #expect(fixtures.intents() == cases.map(\.id).sorted())
        let seatingZones: Set<ZonePurpose> = [.conversation, .media]
        for evalCase in cases {
            let id = evalCase.id
            let room = try fixtures.room(evalCase.room)
            let kept = evalCase.brief.keptItems
            let intent = try fixtures.intent(id).validated(in: room, keptItems: kept)

            // It covers the case's required zones and kinds, counting kept items.
            let purposes = Set(intent.zones.map(\.purpose))
            #expect(Set(evalCase.brief.requiredZones).isSubset(of: purposes), "\(id)")
            let kinds = Set(intent.items.map(\.kind) + kept.map(\.kind))
            #expect(
                Set(evalCase.brief.requiredKinds).isSubset(of: kinds),
                "\(id): lacks \(Set(evalCase.brief.requiredKinds).subtracting(kinds))")
            for required in evalCase.requiredFocalPoints {
                #expect(
                    intent.zones.contains { $0.purpose == required.purpose && $0.focalPoint == required.focalPoint },
                    "\(id): \(required)")
            }

            // Every dimension range lies inside the kind's typical range.
            for item in intent.items {
                let typical = item.kind.typicalSize
                for (range, bounds, name) in [
                    (item.widthRange, typical.width, "width"), (item.depthRange, typical.depth, "depth"),
                    (item.heightRange, typical.height, "height"),
                ] {
                    #expect(
                        bounds.contains(range.min) && bounds.contains(range.max), "\(id): \(item.id) \(name) \(range)")
                }
            }

            // Every desk chair is seated at its desk, and every seating and media zone (and a reading zone with a
            // focal point) has a seat facing its focal point.
            let seatedChairs = Set(
                intent.relationships.compactMap { relationship -> String? in
                    if case .seatedAt(let item, _) = relationship { return item }
                    return nil
                })
            for chair in intent.items where chair.kind == .deskChair {
                #expect(seatedChairs.contains(chair.id), "\(id): \(chair.id)")
            }
            // General light in every room, and task light at every desk chair: a table or floor lamp in its zone.
            #expect(
                intent.items.filter { $0.kind == .ceilingLight && $0.mount == .surface }.count == 1,
                "\(id): one ceiling light")
            let lampZones = Set(
                intent.items.filter { $0.kind == .tableLamp || $0.kind == .floorLamp }.map(\.zoneID))
            let chairZones =
                intent.items.filter { $0.kind == .deskChair }.map(\.zoneID)
                + kept.filter { $0.kind == .deskChair }.compactMap(\.zoneID)
            for zone in chairZones {
                #expect(lampZones.contains(zone), "\(id): no lamp in the desk chair's zone \(zone)")
            }

            let facing = Set(
                intent.relationships.compactMap { relationship -> String? in
                    if case .facesFocalPoint(let item, _) = relationship { return item }
                    return nil
                })
            let zoneOf = Dictionary(
                intent.items.map { ($0.id, $0.zoneID) } + kept.compactMap { item in item.zoneID.map { (item.id, $0) } },
                uniquingKeysWith: { first, _ in first })
            for zone in intent.zones
            where seatingZones.contains(zone.purpose) || (zone.purpose == .reading && zone.focalPoint != nil) {
                #expect(facing.contains { zoneOf[$0] == zone.id }, "\(id): zone \(zone.id) has no facesFocalPoint")
            }
        }
    }
}
