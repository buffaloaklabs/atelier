import Foundation
import Testing

@testable import AtelierCore

/// The sixteen fixture intents with their rooms and kept items, read from the eval cases.
enum IntentFixtures {
    struct CaseFile: Decodable {
        var room: String
        var brief: DesignBrief
    }

    static let names: [String] = FixtureCatalog(root: fixturesRoot).intents()

    static func load(_ name: String) throws -> (room: PreparedRoom, intent: DesignIntent, kept: [PlacedItem]) {
        let url = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals/cases/\(name).case.json")
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: url))
        let room = try PreparedRoom(try fixtureCatalog.room(file.room))
        let intent = try fixtureCatalog.intent(name).validated(in: room.room, keptItems: file.brief.keptItems)
        return (room, intent, file.brief.keptItems)
    }

    /// One proposal made while placing an intent greedily.
    struct Step {
        var item: ItemIntent
        var size: ItemSize
        var placed: [PlacedItem]
        var proposal: PoseProposal
        var seconds: Double
        /// The item as placed, when it was.
        var chosen: PlacedItem?
    }

    /// Places the intent's items one by one, anchors first and each after the intent items its own relations need,
    /// and records every proposal. Each item takes the first of its first ten poses after which the unplaced items that
    /// need it, placed in turn at their first poses, all find one, else its first pose: one step of lookahead, not the
    /// solver's search.
    static func placeGreedily(
        _ intent: DesignIntent, kept: [PlacedItem], in room: PreparedRoom, seed: UInt64 = 1, limit: Int = 40
    ) -> [Step] {
        let ids = Set(intent.items.map(\.id))
        func needs(_ item: ItemIntent) -> Set<String> {
            Set(
                intent.relationships.filter { $0.subjects.contains(item.id) }
                    .flatMap { relationship -> [String] in
                        var names = relationship.itemIDs.filter { $0 != item.id && ids.contains($0) }
                        switch relationship {
                        // A rug waits for what stands on it; a seat does not wait for its rug.
                        case .onRug(_, let rug, _) where rug != item.id: names.removeAll()
                        // Nightstands and chairs wait for what they flank or surround, not for each other.
                        case .flanking(_, .item(let target)), .around(_, .item(let target)):
                            names = ids.contains(target) ? [target] : []
                        // A seat waits for the item its zone faces.
                        case .facesFocalPoint:
                            if case .item(let focal) = intent.zones.first(where: { $0.id == item.zoneID })?.focalPoint,
                                ids.contains(focal)
                            {
                                names = [focal]
                            }
                        default: break
                        }
                        return names
                    })
        }
        func size(of item: ItemIntent, placed: [PlacedItem]) -> ItemSize {
            if item.kind == .rug,
                let first = SizeChooser.rugSizes(
                    for: item, serving: SizeChooser.rugMembers(of: item.id, in: intent.relationships, placed: placed)
                ).first
            {
                return first
            }
            let slots = WallSlots.find(
                in: room, occupied: placed.filter(\.occupiesFloor).map(\.footprint), depth: item.depthRange.max,
                height: item.heightRange.max)
            return SizeChooser.sizes(for: item, slots: slots)[0]
        }
        func propose(_ item: ItemIntent, placed: [PlacedItem], index: Int) -> (ItemSize, PoseProposal) {
            let size = size(of: item, placed: placed)
            var generator = SeededGenerator(seed: seed).split(index)
            return (
                size,
                PoseProposer.propose(
                    for: item, size: size, relationships: intent.relationships, zones: intent.zones, placed: placed,
                    in: room, directions: room.directions, generator: &generator, limit: limit)
            )
        }
        var pending = intent.items.filter(\.isAnchor) + intent.items.filter { !$0.isAnchor }
        var placed = kept
        var done = Set(kept.map(\.id))
        var steps: [Step] = []
        while !pending.isEmpty {
            let index = pending.firstIndex { needs($0).isSubset(of: done) } ?? 0
            let item = pending.remove(at: index)
            let clock = ContinuousClock()
            var result: (ItemSize, PoseProposal)!
            let elapsed = clock.measure { result = propose(item, placed: placed, index: steps.count) }
            let (size, proposal) = result!
            let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
            done.insert(item.id)
            let dependents = pending.filter { needs($0).contains(item.id) }
            let standing = proposal.poses.compactMap {
                PoseProposer.placedItem(item, size: size, at: $0, placed: placed, in: room)
            }
            let chosen =
                standing.prefix(10).first { candidate in
                    var trial = placed + [candidate]
                    for dependent in dependents {
                        let (size, proposal) = propose(dependent, placed: trial, index: steps.count)
                        guard let pose = proposal.poses.first,
                            let next = PoseProposer.placedItem(dependent, size: size, at: pose, placed: trial, in: room)
                        else { return false }
                        trial.append(next)
                    }
                    return true
                } ?? standing.first
            steps.append(
                Step(item: item, size: size, placed: placed, proposal: proposal, seconds: seconds, chosen: chosen))
            if let chosen { placed.append(chosen) }
        }
        return steps
    }

    static func layout(_ room: PreparedRoom, _ items: [PlacedItem], zones: [ZoneIntent] = []) -> Layout {
        Layout(
            id: "proposal", roomID: room.room.id, name: "Proposal", items: items,
            zones: zones.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) },
            provenance: LayoutProvenance(path: .intent, createdAt: RelationFixtures.date))
    }

    static func intentItem(
        _ id: String, _ kind: FurnitureKind, zone: String = "zone", width: ClosedRange<Double>? = nil,
        depth: ClosedRange<Double>? = nil, height: ClosedRange<Double>? = nil, mount: Mount = .floor
    ) -> ItemIntent {
        let typical = kind.typicalSize
        func range(_ value: ClosedRange<Double>?, _ fallback: ClosedRange<Double>) -> LengthRange {
            let chosen = value ?? fallback
            return LengthRange(min: chosen.lowerBound, max: chosen.upperBound)
        }
        return ItemIntent(
            id: id, kind: kind, zoneID: zone, widthRange: range(width, typical.width),
            depthRange: range(depth, typical.depth), heightRange: range(height, typical.height), required: true,
            isAnchor: false, mount: mount)
    }
}

/// `PoseProposer` and `SizeChooser`: poses from an intent's relations.
struct PoseProposerTests {
    private typealias F = RelationFixtures
    private typealias I = IntentFixtures

    private func poses(
        _ item: ItemIntent, size: ItemSize, _ relationships: [Relationship], zones: [ZoneIntent] = [],
        placed: [PlacedItem], in room: PreparedRoom, limit: Int = 40
    ) -> PoseProposal {
        var generator = SeededGenerator(seed: 11)
        return PoseProposer.propose(
            for: item, size: size, relationships: relationships, zones: zones, placed: placed, in: room,
            directions: room.directions, generator: &generator, limit: limit)
    }

    private func standing(
        _ item: ItemIntent, _ size: ItemSize, _ pose: Pose, _ placed: [PlacedItem], _ room: PreparedRoom
    )
        throws -> PlacedItem
    {
        try #require(PoseProposer.placedItem(item, size: size, at: pose, placed: placed, in: room))
    }

    @Test(arguments: IntentFixtures.names)
    func everyProposedYawIsAnAllowedDirection(intent name: String) throws {
        let (room, intent, kept) = try I.load(name)
        let yaws = room.directions.yaws
        for step in I.placeGreedily(intent, kept: kept, in: room) {
            for pose in step.proposal.poses {
                #expect(yaws.contains { abs($0 - pose.yawDegrees) <= 1e-9 }, "\(name): \(step.item.id) at \(pose)")
            }
        }
    }

    @Test func aChairInTheThirtyDegreeRoomFacesAnAllowedDirection() throws {
        let room = try PreparedRoom(try RoomDirectionsTests.thirtyDegreeRoom())
        let yaws = room.directions.yaws
        #expect(yaws.count == 12)
        let plant = F.item("plant-1", .plant, width: 0.4, depth: 0.4, x: 3.2, z: 2.4, zone: "zone")
        let chair = I.intentItem("chair-1", .armchair)
        let size = ItemSize(width: 0.8, depth: 0.8, height: 0.9)
        for relationships in [
            [Relationship](), [.faces(item: "chair-1", target: .item(id: "plant-1"), distanceRange: nil)],
            [.againstWall(item: "chair-1", wallID: "wall-4")], [.inCorner(item: "chair-1", wallIDs: nil)],
        ] {
            let proposal = poses(chair, size: size, relationships, placed: [plant], in: room)
            #expect(!proposal.poses.isEmpty, "\(relationships)")
            for pose in proposal.poses {
                #expect(yaws.contains { abs($0 - pose.yawDegrees) <= 1e-9 }, "\(relationships): \(pose)")
            }
        }
    }

    /// Every pose of a greedy walk through each intent is one the item can stand in: `QuickChecks` accepts it among the
    /// items placed before it, and no relation naming the item is broken; the walk places every anchor and all but at
    /// most one item. The proposer keeps a pose only on those same two readings, so this guards `accept` and the walk,
    /// not the readings themselves: each relation's sense is checked against its rule by the specific tests
    /// (`nightstandsFlankTheBedAtItsHead` by `nightstandPairing`, `deskChairIsProposedOnItsDesksSeatLine` by
    /// `deskChairAtDesk`, `rugIsSizedForItsGroup` by `rugSizing`, and `RelationGeometryTests` at every bound), and the
    /// yaws by `everyProposedYawIsAnAllowedDirection`.
    @Test(arguments: IntentFixtures.names)
    func everyPoseMeetsItsRelationsSense(intent name: String) throws {
        let (room, intent, kept) = try I.load(name)
        let steps = I.placeGreedily(intent, kept: kept, in: room)
        for step in steps {
            let naming = intent.relationships.filter { $0.itemIDs.contains(step.item.id) }
            for pose in step.proposal.poses {
                let candidate = try standing(step.item, step.size, pose, step.placed, room)
                #expect(QuickChecks.rejects(candidate, among: step.placed, in: room) == nil)
                let layout = I.layout(room, step.placed + [candidate], zones: intent.zones)
                for relationship in naming {
                    let check = RelationGeometry.check(
                        relationship, in: layout, room: room, directions: room.directions, constants: .standard)
                    #expect(check.status != .broken, "\(name): \(step.item.id) at \(pose): \(check.reason ?? "")")
                }
            }
        }
        // A greedy walk is not the search: an early choice can strand a later item (in an open plan, a dining table
        // taking the middle of the room before the seats that face the TV). It places every anchor, and all but at
        // most one item of each intent.
        let unplaced = steps.filter { $0.chosen == nil }
        print(
            "greedyWalk: \(name): placed \(steps.count - unplaced.count) of \(steps.count)"
                + unplaced.map { "; left \($0.item.id): \($0.proposal.reason ?? "")" }.joined())
        #expect(unplaced.allSatisfy { !$0.item.isAnchor }, "\(name)")
        #expect(
            unplaced.count <= 1, "\(name): \(unplaced.map { "\($0.item.id): \($0.proposal.reason ?? "")" })")
    }

    @Test func sofaFacingTheTVIsProposedAtTheIdealDistance() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let c = RuleConstants.standard
        let stand = F.item(
            "tv-stand-1", .tvStand, width: 1.6, depth: 0.45, height: 0.55, x: 2.135, z: 0.245, zone: "media")
        let tv = F.item(
            "tv-1", .tv, width: 1.2, depth: 0.08, height: 0.7, x: 2.135, z: 0.245, zone: "media", mount: .surface,
            elevation: 0.55)
        let zones = [ZoneIntent(id: "media", purpose: .media, focalPoint: .item(id: "tv-1"))]
        let sofa = I.intentItem("sofa-1", .sofa, zone: "media")
        let size = ItemSize(width: 2.2, depth: 0.95, height: 0.85)
        let proposal = poses(
            sofa, size: size, [.facesFocalPoint(item: "sofa-1", distanceRange: nil)], zones: zones,
            placed: [stand, tv], in: room)
        let diagonal = tv.size.width / c.tvWidthPerDiagonal
        let screen = tv.footprint.frontEdge.midpoint
        let good = try proposal.poses.filter { pose in
            let box = try standing(sofa, size, pose, [stand, tv], room).footprint
            let front = box.frontEdge.midpoint
            let lateral = abs((screen - front).dot(box.right))
            return c.tvViewingIdeal.contains(front.distance(to: screen) / diagonal) && lateral < 0.05
        }
        #expect(!good.isEmpty)
        #expect(try good.first == proposal.poses.first, "\(proposal.poses.prefix(3))")
    }

    @Test func coffeeTableInFrontOfTheSofaHasTheIdealGap() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let sofa = F.item("sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 2.135, z: 4.4, yaw: 180)
        let table = I.intentItem("coffee-table-1", .coffeeTable)
        let size = ItemSize(width: 1.2, depth: 0.6, height: 0.43)
        let proposal = poses(
            table, size: size, [.inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil)],
            placed: [sofa], in: room)
        let first = try #require(proposal.poses.first)
        let placed = try standing(table, size, first, [sofa], room)
        let box = sofa.footprint
        let gap = placed.footprint.corners.map { ($0 - box.frontEdge.midpoint).dot(box.forward) }.min() ?? 0
        #expect(RuleConstants.standard.coffeeTableGapIdeal.contains(gap), "\(gap)")
        #expect(abs((placed.position - sofa.position).dot(box.right)) < 1e-9)
    }

    /// With no preference to rank by, the second armchair facing a coffee table is not first offered straight behind
    /// the first, facing the table through it.
    @Test func aSecondSeatIsNotFirstProposedBehindTheFirst() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let table = F.item("coffee-table-1", .coffeeTable, width: 1.2, depth: 0.6, height: 0.43, x: 2.135, z: 2.2)
        // The first armchair on the table's forward ray, facing it.
        let first = F.item("armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85, x: 2.135, z: 3.4, yaw: 180)
        let chair = I.intentItem("armchair-2", .armchair)
        let size = ItemSize(width: 0.85, depth: 0.85, height: 0.85)
        let faces = Relationship.faces(item: "armchair-2", target: .item(id: "coffee-table-1"), distanceRange: nil)
        let proposal = poses(chair, size: size, [faces], placed: [table, first], in: room)
        let pose = try #require(proposal.poses.first)
        let line = Segment(a: pose.position, b: table.position)
        #expect(distance(from: first.footprint.shape, to: line) > 0, "\(pose)")
        // Poses behind the first chair are still offered, last.
        let behind = proposal.poses.firstIndex {
            distance(from: first.footprint.shape, to: Segment(a: $0.position, b: table.position)) <= 1e-9
        }
        if let behind {
            #expect(
                proposal.poses[behind...].allSatisfy {
                    distance(from: first.footprint.shape, to: Segment(a: $0.position, b: table.position)) <= 1e-9
                })
        }
    }

    /// A lamp set on the corner of a nightstand where its footprint overlaps the bed's more is read by the rules as
    /// resting on the bed, so it is not offered there.
    @Test func aSurfaceItemIsOfferedOnlyWhereTheRulesReadItsSupport() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("bedroom-rect"))
        let bed = F.item("bed-1", .bed, width: 1.5, depth: 2.0, height: 0.6, x: 1.5, z: 2.0)
        let nightstand = F.item("nightstand-1", .nightstand, width: 0.5, depth: 0.4, height: 0.6, x: 0.5, z: 1.2)
        let lamp = I.intentItem("table-lamp-1", .tableLamp, mount: .surface)
        let size = ItemSize(width: 0.4, depth: 0.4, height: 0.5)
        let proposer = Proposer(
            item: lamp, size: size, relationships: [], zones: [], placed: [bed, nightstand], room: room,
            directions: room.directions, constants: .standard)
        // Its center on the nightstand's corner by the bed: more of its footprint is over the bed.
        #expect(proposer.placedItem(at: Pose(position: Vec2(x: 0.74, z: 1.39), yawDegrees: 0)) == nil)
        let centered = try #require(proposer.placedItem(at: Pose(position: nightstand.position, yawDegrees: 0)))
        #expect(Resting.supports(of: [bed, nightstand, centered], tolerance: 0.05)["table-lamp-1"] == "nightstand-1")
    }

    @Test func nightstandsFlankTheBedAtItsHead() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("bedroom-rect"))
        let bed = F.item("bed-1", .bed, width: 1.52, depth: 2.03, height: 1, x: 1.035, z: 1.98, yaw: 90)
        let flanking = Relationship.flanking(items: ["nightstand-1", "nightstand-2"], target: .item(id: "bed-1"))
        let size = ItemSize(width: 0.5, depth: 0.4, height: 0.6)
        var placed = [bed]
        for id in ["nightstand-1", "nightstand-2"] {
            let item = I.intentItem(id, .nightstand)
            let pose = try #require(poses(item, size: size, [flanking], placed: placed, in: room).poses.first)
            placed.append(try standing(item, size, pose, placed, room))
        }
        let context = RuleContext(prepared: room, layout: I.layout(room, placed))
        let findings = NightstandPairingRule().evaluate(context)
        #expect(findings.count == 1)
        #expect(findings.first?.score == 1, "\(findings)")
        let sides = placed.dropFirst().map { ($0.position - bed.position).dot(bed.footprint.right) }
        #expect(sides.contains { $0 > 0 } && sides.contains { $0 < 0 })
    }

    @Test func chairsGoAroundTheTable() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        // A 1.8 m table turned so its long sides face ±x.
        let table = F.item(
            "dining-table-1", .diningTable, width: 1.8, depth: 0.9, height: 0.75, x: 5.75, z: 2.4, yaw: 90)
        let ids = (1...6).map { "dining-chair-\($0)" }
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.45, depth: 0.52, height: 0.9)
        var placed = [table]
        for id in ids {
            let item = I.intentItem(id, .diningChair)
            let pose = try #require(poses(item, size: size, [around], placed: placed, in: room).poses.first, "\(id)")
            placed.append(try standing(item, size, pose, placed, room))
        }
        let chairs = Array(placed.dropFirst())
        let west = chairs.filter { $0.position.x < 5.75 - 0.45 }.map(\.position.z).sorted()
        let east = chairs.filter { $0.position.x > 5.75 + 0.45 }.map(\.position.z).sorted()
        #expect(west.count == 3 && east.count == 3, "\(chairs.map(\.position))")
        for side in [west, east] where side.count == 3 {
            #expect(abs((side[1] - side[0]) - (side[2] - side[1])) < 1e-6)
            #expect(abs(side[1] - 2.4) < 1e-6)
        }
        for chair in chairs {
            // Facing straight into the table.
            let toward = Vec2(x: 5.75 - chair.position.x, z: 0).normalized
            #expect(chair.footprint.forward.dot(toward) > 1 - 1e-9, "\(chair.id)")
        }
        let check = RelationGeometry.check(
            around, in: I.layout(room, placed), room: room, directions: room.directions, constants: .standard)
        #expect(check.status == .holds && check.preferencesMet == check.preferencesTotal)
    }

    /// The review's `everyday-open-plan` case: a column under the table's −z edge blocks both even seats on that side;
    /// the third chair slides along the side to a seat clear of it.
    @Test func aChairAroundATableSlidesPastAColumn() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        let table = F.item(
            "dining-table-1", .diningTable, width: 1.6, depth: 0.95, height: 0.75, x: 4.154, z: 2.59, yaw: 180)
        let ids = (1...4).map { "dining-chair-\($0)" }
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.5, depth: 0.55, height: 0.9)
        let chairs = [
            F.item("dining-chair-1", .diningChair, width: 0.5, depth: 0.55, x: 3.754, z: 3.34, yaw: 180),
            F.item("dining-chair-2", .diningChair, width: 0.5, depth: 0.55, x: 4.554, z: 3.34, yaw: 180),
        ]
        let placed = [table] + chairs
        let item = I.intentItem("dining-chair-3", .diningChair)
        let proposal = poses(item, size: size, [around], placed: placed, in: room)
        let first = try #require(proposal.poses.first, "\(proposal.reason ?? "")")
        let chair = try standing(item, size, first, placed, room)
        #expect(chair.position.z < 2.59, "on the column's side: \(first)")
        #expect(QuickChecks.rejects(chair, among: placed, in: room) == nil)
        let column = try #require(room.room.fixedFeature("column-1"))
        #expect(!chair.footprint.shape.overlaps(column.footprint.shape))
        let check = RelationGeometry.check(
            around, in: I.layout(room, placed + [chair]), room: room, directions: room.directions, constants: .standard)
        #expect(check.status == .holds)
    }

    /// Six chairs 0.45 m wide at a 1.8 m table fill its long sides, three a side at `diningChairGap`, and the plan gives
    /// its ends none. With one
    /// long-side seat over `column-1` and another taken by a plant, the fifth and sixth chairs sit at the free ends.
    @Test func chairsAroundATableWithTwoBlockedSeatsUseItsEnds() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        let table = F.item("dining-table-1", .diningTable, width: 1.8, depth: 1.0, height: 0.75, x: 4.2, z: 2.6)
        // On the +z side's first even seat.
        let plant = F.item("plant-1", .plant, width: 0.4, depth: 0.4, height: 1.2, x: 3.6, z: 3.375)
        let ids = (1...6).map { "dining-chair-\($0)" }
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.45, depth: 0.55, height: 0.9)
        var placed = [table, plant]
        for id in ids {
            let item = I.intentItem(id, .diningChair)
            let proposal = poses(item, size: size, [around], placed: placed, in: room)
            let pose = try #require(proposal.poses.first, "\(id): \(proposal.reason ?? "")")
            placed.append(try standing(item, size, pose, placed, room))
        }
        let chairs = placed.suffix(6)
        let atEnds = chairs.filter { abs($0.position.x - 4.2) > 0.9 }
        #expect(atEnds.count == 2, "\(chairs.map { ($0.id, $0.position) })")
        #expect(Set(atEnds.map(\.id)) == ["dining-chair-5", "dining-chair-6"])
        let check = RelationGeometry.check(
            around, in: I.layout(room, Array(placed)), room: room, directions: room.directions, constants: .standard)
        #expect(check.status == .holds)
        for chair in chairs {
            #expect(QuickChecks.rejects(chair, among: placed.filter { $0.id != chair.id }, in: room) == nil)
        }
    }

    /// Six chairs 0.45 m wide at a 2.3 × 0.9 m table, the size `SizeChooser.tableSizes` gives them at
    /// `diningChairPitch` (2.28 m, rounded up): each long side seats three at the book's 0.76 m place setting, center to
    /// center, and the ends none (decision 274). At a 1.8 m table the long sides hold two each at that pitch, so
    /// `chairsGoAroundTheTable` seats three a side at the chair's width plus the gap, as before.
    @Test func chairsAroundATableTakeTheOptimalPlaceSettingFirst() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("dining-rect"))
        let chairs = (1...6).map { SolverFixtures.item("dining-chair-\($0)", .diningChair, width: 0.45...0.45) }
        let intent = SolverFixtures.item("dining-table-1", .diningTable, width: 1.2...2.4, depth: 0.9...0.9)
        let sized = SizeChooser.tableSizes(
            for: intent, chairs: chairs, slots: [], gap: RuleConstants.standard.diningChairGap,
            pitch: RuleConstants.standard.diningChairPitch)
        #expect(sized.map(\.width) == [1.2, 2.3])
        let table = F.item(
            "dining-table-1", .diningTable, width: 2.3, depth: 0.9, height: 0.75, x: 1.8, z: 2.135, yaw: 90)
        let ids = chairs.map(\.id)
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.45, depth: 0.52, height: 0.9)
        var placed = [table]
        for id in ids {
            let item = I.intentItem(id, .diningChair)
            let proposal = poses(item, size: size, [around], placed: placed, in: room)
            let pose = try #require(proposal.poses.first, "\(id): \(proposal.reason ?? "")")
            placed.append(try standing(item, size, pose, placed, room))
        }
        let sides = RelationGeometry.Context.sides(of: table.footprint)
        var bySide: [Int: [PlacedItem]] = [:]
        for chair in placed.dropFirst() {
            let side = try #require(RelationGeometry.Context.aroundSide(of: chair.position, table.footprint))
            bySide[side.index, default: []].append(chair)
        }
        #expect(bySide.values.map(\.count).sorted() == [3, 3], "\(placed.map { ($0.id, $0.position) })")
        for (index, members) in bySide {
            let direction = sides[index].edge.direction
            let alongs = members.map { $0.position.dot(direction) }.sorted()
            for (a, b) in zip(alongs, alongs.dropFirst()) {
                #expect(b - a >= RuleConstants.standard.diningChairPitch - 1e-6, "side \(index): \(alongs)")
            }
        }
    }

    /// Six chairs at a 1.4 × 0.5 m table whose long sides hold only two each at `diningChairGap` and whose ends hold
    /// none clear of the corner chairs: exactly four are seated, neighbors keep the gap, and the fifth and sixth get no
    /// pose (the re-review's N5).
    @Test func chairsAroundATableKeepTheGapBetweenNeighbors() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        let table = F.item(
            "dining-table-1", .diningTable, width: 1.4, depth: 0.5, height: 0.75, x: 5.75, z: 2.4, yaw: 90)
        let ids = (1...6).map { "dining-chair-\($0)" }
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.5, depth: 0.52, height: 0.9)
        var placed = [table]
        for id in ids {
            let item = I.intentItem(id, .diningChair)
            guard let pose = poses(item, size: size, [around], placed: placed, in: room).poses.first else { continue }
            placed.append(try standing(item, size, pose, placed, room))
        }
        let chairs = Array(placed.dropFirst())
        let gap = RuleConstants.standard.diningChairGap
        var bySide: [Int: [PlacedItem]] = [:]
        for chair in chairs {
            let side = try #require(RelationGeometry.Context.aroundSide(of: chair.position, table.footprint))
            bySide[side.index, default: []].append(chair)
        }
        let sides = RelationGeometry.Context.sides(of: table.footprint)
        for (index, members) in bySide {
            #expect(members.count <= 2, "side \(index): \(members.map(\.position))")
            let direction = sides[index].edge.direction
            let alongs = members.map { $0.position.dot(direction) }.sorted()
            for (a, b) in zip(alongs, alongs.dropFirst()) {
                #expect(b - a >= size.width + gap - 1e-6, "side \(index): \(alongs)")
            }
        }
        #expect(chairs.count == 4, "\(chairs.map { ($0.id, $0.position) })")
    }

    /// Eight chairs of one width around a table `SizeChooser.tableSizes` sized for them are all seated: the long side
    /// is sized at the pitch `around` seats at (decisions-log entry 178). At the first formula's 1.8 m, one gap
    /// shorter, `around` plans two a side and seats fewer.
    @Test func eightChairsAreAllSeatedAtTheTableSizeChosen() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        let gap = RuleConstants.standard.diningChairGap
        let ids = (1...8).map { "dining-chair-\($0)" }
        let chairs = ids.map { I.intentItem($0, .diningChair, width: 0.5...0.5) }
        let tableIntent = I.intentItem("dining-table-1", .diningTable, width: 1.4...2.2, depth: 0.9...0.9)
        let chosen = try #require(
            SizeChooser.tableSizes(for: tableIntent, chairs: chairs, slots: [], gap: gap).first)
        #expect(abs(chosen.width - 1.95) < 1e-9, "\(chosen)")
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.5, depth: 0.52, height: 0.9)
        func seated(atWidth width: Double) throws -> Int {
            let table = F.item(
                "dining-table-1", .diningTable, width: width, depth: chosen.depth, height: 0.75, x: 5.75, z: 2.25,
                yaw: 90)
            var placed = [table]
            for chair in chairs {
                guard let pose = poses(chair, size: size, [around], placed: placed, in: room).poses.first else {
                    continue
                }
                placed.append(try standing(chair, size, pose, placed, room))
            }
            return placed.count - 1
        }
        #expect(try seated(atWidth: chosen.width) == 8)
        #expect(try seated(atWidth: 1.8) < 8)
    }

    /// The Task 12 fix round 3 re-review's M2: `around` plans as many chairs to a side as `SizeChooser.seatingLength`
    /// sized the side for, with the same rounding tolerance, for every chair width and count the sizer can give; six
    /// 0.55 m chairs at the 1.4 m table chosen for them plan two to a long side, where the plan without the tolerance
    /// read 1.9999999999999998 and planned one.
    @Test func aroundPlansTheChairsTheTableWasSizedFor() throws {
        let gap = RuleConstants.standard.diningChairGap
        for widthSteps in 7...13 {
            let width = Double(widthSteps) * 0.05
            for k in 1...5 {
                let chairs = (1...(2 * k + 2)).map {
                    I.intentItem("dining-chair-\($0)", .diningChair, width: width...width)
                }
                let length = SizeChooser.seatingLength(chairs: chairs, tableDepth: 0.9, gap: gap)
                // The sizer's length is a whole number of pitches: the chairs it planned for each long side.
                let planned = Int((length / (width + gap)).rounded())
                #expect(planned >= k)
                #expect(Proposer.seats(along: length, pitch: width + gap) == planned, "\(width) m, \(planned) a side")
            }
        }
        let room = try PreparedRoom(try fixtureCatalog.room("living-dining-open"))
        let ids = (1...6).map { "dining-chair-\($0)" }
        let chairs = ids.map { I.intentItem($0, .diningChair, width: 0.55...0.55) }
        let tableIntent = I.intentItem("dining-table-1", .diningTable, width: 1.4...2.2, depth: 0.9...0.9)
        let chosen = try #require(SizeChooser.tableSizes(for: tableIntent, chairs: chairs, slots: [], gap: gap).first)
        #expect(abs(chosen.width - 1.4) < 1e-9, "\(chosen)")
        #expect(Proposer.seats(along: chosen.width, pitch: 0.55 + gap) == 2)
        let around = Relationship.around(items: ids, target: .item(id: "dining-table-1"))
        let size = ItemSize(width: 0.55, depth: 0.52, height: 0.9)
        let table = F.item(
            "dining-table-1", .diningTable, width: chosen.width, depth: chosen.depth, height: 0.75, x: 5.75, z: 2.25,
            yaw: 90)
        var placed = [table]
        for chair in chairs {
            guard let pose = poses(chair, size: size, [around], placed: placed, in: room).poses.first else { continue }
            placed.append(try standing(chair, size, pose, placed, room))
        }
        #expect(placed.count - 1 == 6)
    }

    @Test func deskChairIsProposedOnItsDesksSeatLine() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("office-small"))
        let desk = F.item("walnut-desk", .desk, width: 1.4, depth: 0.7, height: 0.75, x: 0.35, z: 1.55, yaw: 90)
        let chair = I.intentItem("desk-chair-1", .deskChair)
        let size = ItemSize(width: 0.6, depth: 0.6, height: 1)
        let proposal = poses(
            chair, size: size, [.seatedAt(item: "desk-chair-1", desk: "walnut-desk")], placed: [desk], in: room)
        let first = try #require(proposal.poses.first)
        let placed = try standing(chair, size, first, [desk], room)
        let line = DeskChairAtDeskRule.seatLine(of: desk, for: placed)
        #expect(isClose(first.position, line.midpoint, within: 1e-9))
        #expect(first.yawDegrees == 270)
        let context = RuleContext(prepared: room, layout: I.layout(room, [desk, placed]))
        #expect(DeskChairAtDeskRule().evaluate(context).first?.score == 1)
    }

    @Test func rugIsSizedForItsGroup() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let c = RuleConstants.standard
        let sofa = F.item(
            "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 2.135, z: 4.4, yaw: 180, zone: "media")
        let table = F.item(
            "coffee-table-1", .coffeeTable, width: 1.2, depth: 0.6, height: 0.43, x: 2.135, z: 3.12, yaw: 180,
            zone: "media")
        let rug = I.intentItem("rug-1", .rug, zone: "media", width: 2.4...3.1, depth: 1.8...2.4)
        let relationships: [Relationship] = [
            .onRug(items: ["sofa-1"], rug: "rug-1", legs: .front),
            .onRug(items: ["coffee-table-1"], rug: "rug-1", legs: .all),
        ]
        let members = SizeChooser.rugMembers(of: "rug-1", in: relationships, placed: [sofa, table])
        let sizes = SizeChooser.rugSizes(for: rug, serving: members)
        let size = try #require(sizes.first)
        #expect(size.width >= 2.2 + 2 * c.rugPastSofaIdeal.lowerBound - 1e-9)
        #expect(abs((size.width / SizeChooser.step).rounded() * SizeChooser.step - size.width) < 1e-9)
        let pose = try #require(poses(rug, size: size, relationships, placed: [sofa, table], in: room).poses.first)
        let placed = try standing(rug, size, pose, [sofa, table], room)
        let layout = I.layout(room, [sofa, table, placed], zones: [ZoneIntent(id: "media", purpose: .media)])
        let finding = try #require(RugSizingRule().evaluate(RuleContext(prepared: room, layout: layout)).first)
        for measurement in finding.measurements where ["underSeat", "pastSofaEnd"].contains(measurement.key) {
            #expect(measurement.ideal?.contains(measurement.value) == true, "\(measurement)")
        }
        for relationship in relationships {
            #expect(
                RelationGeometry.check(
                    relationship, in: layout, room: room, directions: room.directions, constants: c
                ).status == .holds)
        }
    }

    @Test func besideRightIsTheObserversRight() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let lamp = I.intentItem("lamp-1", .floorLamp)
        let size = ItemSize(width: 0.35, depth: 0.35, height: 1.6)
        for (yaw, side) in [(0.0, 1.0), (180.0, -1.0)] {
            // Facing +z, the observer's right is +x; turned to face −z, it is −x.
            let chair = F.item("chair-1", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2.4, yaw: yaw)
            let proposal = poses(
                lamp, size: size, [.beside(item: "lamp-1", target: .item(id: "chair-1"), side: .right, gapRange: nil)],
                placed: [chair], in: room)
            #expect(!proposal.poses.isEmpty)
            for pose in proposal.poses {
                #expect((pose.position.x - 2) * side > 0.4, "\(yaw): \(pose)")
            }
        }
    }

    /// The review's `bedroom-office` case: every spot beside the desk is in the closet's approach or through
    /// `wall-2`, and the fallback used to put the lamp in a corner 3 m away. Now it is reported unplaced, naming the
    /// relation, for the search to move the desk.
    @Test func aLampBesideADeskStaysBesideIt() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("bedroom-bay"))
        let desk = F.item(
            "desk-1", .desk, width: 1.4, depth: 0.7, height: 0.75, x: 0.37, z: 3.35, yaw: 90, zone: "work")
        let lamp = I.intentItem("floor-lamp-1", .floorLamp, zone: "work")
        let size = ItemSize(width: 0.4, depth: 0.4, height: 1.7)
        let beside = Relationship.beside(
            item: "floor-lamp-1", target: .item(id: "desk-1"), side: .either, gapRange: nil)
        let proposal = poses(lamp, size: size, [beside], placed: [desk], in: room)
        #expect(proposal.poses.isEmpty, "\(proposal.poses)")
        let reason = try #require(proposal.reason)
        #expect(reason.contains("only beside desk-1 places it"), "\(reason)")
        // Every rule that rejected a pose is named with its count: half the spots run through `wall-2`, half stand in
        // the closet's approach.
        #expect(reason.contains("6 poses broke containment"), "\(reason)")
        #expect(reason.contains("6 poses broke doorApproachClear"), "\(reason)")
    }

    /// A spot beside the target taken by another piece: the item slides along the side to a clear one, still within
    /// `besideDefaultGap`, and never leaves the side.
    @Test func besideSlidesAlongTheTargetsSide() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let c = RuleConstants.standard
        // A sofa facing −z; a plant level with the front half of its right side (the observer's right is −x).
        let sofa = F.item("sofa-1", .sofa, width: 2.0, depth: 1.0, height: 0.85, x: 2.2, z: 3.0, yaw: 180)
        let plant = F.item("plant-1", .plant, width: 0.5, depth: 0.5, height: 1.2, x: 0.9, z: 2.75)
        let table = I.intentItem("side-table-1", .sideTable)
        let size = ItemSize(width: 0.45, depth: 0.45, height: 0.55)
        let beside = Relationship.beside(item: "side-table-1", target: .item(id: "sofa-1"), side: .right, gapRange: nil)
        let proposal = poses(table, size: size, [beside], placed: [sofa, plant], in: room)
        let first = try #require(proposal.poses.first)
        let standing = try standing(table, size, first, [sofa, plant], room)
        #expect(standing.position.x < 1.2)
        #expect(standing.position.z > 3.0, "slid toward the sofa's back: \(first)")
        #expect(standing.footprint.shape.distance(to: sofa.footprint.shape) <= c.besideDefaultGap + 1e-9)
        for pose in proposal.poses {
            let placed = try self.standing(table, size, pose, [sofa, plant], room)
            #expect(placed.footprint.shape.distance(to: sofa.footprint.shape) <= c.besideDefaultGap + 1e-9)
        }
    }

    /// Standing on a rug places nothing, so a lamp on a rug beside a boxed-in chair is beside the chair or unplaced,
    /// never sent across the room by the fallback.
    @Test func aLampOnARugBesideAChairStaysBesideIt() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let chair = F.item("chair-1", .armchair, width: 0.8, depth: 0.8, x: 2.1, z: 2.4)
        let blockers = [
            F.item("block-1", .other, width: 0.8, depth: 1.2, x: 2.1 - 0.4 - 0.41, z: 2.4),
            F.item("block-2", .other, width: 0.8, depth: 1.2, x: 2.1 + 0.4 + 0.41, z: 2.4),
        ]
        let lamp = I.intentItem("lamp-1", .floorLamp)
        let size = ItemSize(width: 0.4, depth: 0.4, height: 1.6)
        let relationships: [Relationship] = [
            .beside(item: "lamp-1", target: .item(id: "chair-1"), side: .either, gapRange: nil),
            .onRug(items: ["lamp-1"], rug: "rug-1", legs: .off),
        ]
        let proposal = poses(lamp, size: size, relationships, placed: [chair] + blockers, in: room)
        #expect(proposal.poses.isEmpty, "\(proposal.poses)")
        #expect(proposal.reason?.contains("only beside chair-1 places it") == true, "\(proposal.reason ?? "")")
        #expect(proposal.reason?.contains("broke noOverlap") == true, "\(proposal.reason ?? "")")
    }

    @Test func besideWithNoRangePrefersANearPose() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let c = RuleConstants.standard
        let chair = F.item("chair-1", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2.4)
        let beside = Relationship.beside(item: "lamp-1", target: .item(id: "chair-1"), side: .right, gapRange: nil)
        func lamp(gap: Double) -> PlacedItem {
            F.item("lamp-1", .floorLamp, width: 0.4, depth: 0.4, x: 2.4 + gap + 0.2, z: 2.4)
        }
        let near = try F.check(beside, [chair, lamp(gap: c.besideDefaultGap - 0.01)], in: room.room)
        let far = try F.check(beside, [chair, lamp(gap: c.besideDefaultGap + 0.01)], in: room.room)
        // Each also meets the preference for the front two thirds of the chair's side, level with its center.
        #expect(near.status == .holds && near.preferencesMet == 2 && near.preferencesTotal == 2)
        #expect(far.status == .holds && far.preferencesMet == 1 && far.preferencesTotal == 2)

        // Offered far first, the proposer still ranks the near pose first.
        let item = I.intentItem("lamp-1", .floorLamp)
        let proposer = Proposer(
            item: item, size: ItemSize(width: 0.4, depth: 0.4, height: 1.6), relationships: [beside], zones: [],
            placed: [chair], room: room, directions: room.directions, constants: c)
        let farPose = Pose(position: Vec2(x: 3.2, z: 2.4), yawDegrees: 0)
        let nearPose = Pose(position: Vec2(x: 2.65, z: 2.4), yawDegrees: 0)
        let accepted = proposer.accept([farPose, nearPose], checking: [beside])
        #expect(accepted.poses.map(\.pose) == [nearPose, farPose])
    }

    @Test func cornerPosesUseOnlyConvexCorners() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-l-shaped"))
        let chair = I.intentItem("chair-1", .armchair)
        let size = ItemSize(width: 0.8, depth: 0.8, height: 0.9)
        let proposal = poses(chair, size: size, [.inCorner(item: "chair-1", wallIDs: nil)], placed: [], in: room)
        #expect(!proposal.poses.isEmpty)
        let reflex = Vec2(x: 3.5, z: 2)
        let convex = RoomCorner.convex(in: room.room).map(\.vertex)
        #expect(!convex.contains(reflex))
        var used = Set<Vec2>()
        for pose in proposal.poses {
            let box = OrientedBox(
                center: pose.position, width: size.width, depth: size.depth, yawDegrees: pose.yawDegrees)
            let nearest = convex.indices.min {
                box.center.distance(to: convex[$0]) < box.center.distance(to: convex[$1])
            }!
            #expect(box.center.distance(to: convex[nearest]) < 0.7, "\(pose)")
            #expect(box.center.distance(to: reflex) > 0.7, "\(pose)")
            used.insert(convex[nearest])
        }
        // The corner at (3.5, 0) is in the door's approach; the chair stands in each of the others.
        #expect(used == [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 6, z: 5), Vec2(x: 6, z: 2)], "\(used)")
    }

    @Test func aCornerRelationInARoomWithNoFreeCornerYieldsNoPose() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let (w, d) = (4.27, 4.88)
        let blocks = [(0.5, 0.5), (0.5, d - 0.5), (w - 0.5, d - 0.5), (w - 0.5, 0.5)].enumerated().map {
            index, corner in
            F.item("block-\(index)", .other, width: 1, depth: 1, x: corner.0, z: corner.1)
        }
        let chair = I.intentItem("chair-1", .armchair)
        let proposal = poses(
            chair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.9), [.inCorner(item: "chair-1", wallIDs: nil)],
            placed: blocks, in: room)
        #expect(proposal.poses.isEmpty)
        #expect(proposal.reason?.contains("chair-1") == true, "\(proposal.reason ?? "")")
    }

    /// A wall lamp (decision 930) hangs on a wall with its center at `wallLampCenterHeight`, a wall item's pose and no
    /// other.
    @Test func aWallLampHangsOnAWallAtItsOwnHeight() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let lamp = I.intentItem("wall-lamp-1", .wallLamp, zone: "media", mount: .wall)
        let size = ItemSize(width: 0.2, depth: 0.15, height: 0.3)
        let proposal = poses(lamp, size: size, [], placed: [], in: room)
        #expect(!proposal.poses.isEmpty)
        for pose in proposal.poses {
            let hung = try standing(lamp, size, pose, [], room)
            #expect(hung.mount == .wall)
            #expect(isClose(hung.elevation + size.height / 2, room.constants.wallLampCenterHeight))
        }
    }

    @Test func aCeilingLightHangsOverItsZoneUnderTheCeiling() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
        let sofa = F.item(
            "sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 2.135, z: 4.4, yaw: 180, zone: "media")
        let table = F.item(
            "coffee-table-1", .coffeeTable, width: 1.2, depth: 0.6, height: 0.43, x: 2.135, z: 3.2, yaw: 180,
            zone: "media")
        let light = I.intentItem("ceiling-light-1", .ceilingLight, zone: "media", mount: .surface)
        let size = ItemSize(width: 0.5, depth: 0.5, height: 0.15)
        let proposal = poses(light, size: size, [], placed: [sofa, table], in: room)
        let first = try #require(proposal.poses.first)
        #expect(isClose(first.position, Vec2(x: 2.135, z: 3.8), within: 1e-9))
        #expect(room.directions.yaws.contains(first.yawDegrees))
        #expect(proposal.poses.count > 1)
        for pose in proposal.poses {
            let hung = try standing(light, size, pose, [sofa, table], room)
            #expect(isClose(hung.elevation, room.room.ceilingHeight - size.height))
            #expect(hung.mount == .surface)
            #expect(QuickChecks.rejects(hung, among: [sofa, table], in: room) == nil)
        }
        // With nothing placed in its zone it hangs over the middle of the room.
        let alone = try #require(poses(light, size: size, [], placed: [], in: room).poses.first)
        #expect(isClose(alone.position, room.outline.centroid, within: 1e-9))
    }

    @Test func impossibleSizeYieldsNoPoseAndAReason() throws {
        let room = try PreparedRoom(try fixtureCatalog.room("office-small"))
        let sofa = I.intentItem("sofa-1", .sofa, width: 4.0...4.5, depth: 0.9...1.0, height: 0.8...0.9)
        let slots = WallSlots.find(in: room, occupied: [], depth: 1.0, height: 0.9)
        let size = try #require(SizeChooser.sizes(for: sofa, slots: slots).first)
        #expect(size.width == 4.5)
        let proposal = poses(sofa, size: size, [.againstWall(item: "sofa-1", wallID: nil)], placed: [], in: room)
        #expect(proposal.poses.isEmpty)
        let reason = try #require(proposal.reason)
        #expect(reason.contains("sofa-1"), "\(reason)")
        #expect(reason.contains("no free run along any wall is 14′ 9"), "\(reason)")
    }

    @Test func sizesAreRoundedToTheStepInsideTheirRanges() {
        let item = I.intentItem("sofa-1", .sofa, width: 1.83...2.37, depth: 0.81...0.99, height: 0.8...0.8)
        let slots = [WallSlot(wallID: "wall-1", start: 0, end: 2.17), WallSlot(wallID: "wall-2", start: 1, end: 2)]
        let sizes = SizeChooser.sizes(for: item, slots: slots)
        #expect(sizes.map(\.width) == [2.15, 2.0, 1.85])
        #expect(sizes.map(\.depth) == [0.95, 0.9, 0.85])
        #expect(sizes.allSatisfy { $0.height == 0.8 })
        // No slot holds the smallest width: the widest is offered.
        let narrow = SizeChooser.sizes(for: item, slots: [WallSlot(wallID: "wall-1", start: 0, end: 1)])
        #expect(narrow.first?.width == 2.35)
        // A range too narrow for a multiple of the step keeps its own bounds.
        let odd = I.intentItem("lamp-1", .tableLamp, width: 0.31...0.34)
        #expect(SizeChooser.sizes(for: odd, slots: []).map(\.width) == [0.34, 0.325, 0.31])
    }

    /// The largest intent's walk: every anchor gets a pose, no proposal passes its limit, and the ceiling light is
    /// offered somewhere. It prints how long each call took, for the report; the time is not asserted, since a debug
    /// build on a shared machine says little about it.
    @Test func proposalsOnTheLargestIntentStayWithinTheirLimit() throws {
        let name = try #require(
            try IntentFixtures.names.max { try I.load($0).intent.items.count < I.load($1).intent.items.count })
        let (room, intent, kept) = try I.load(name)
        let limit = 40
        let steps = I.placeGreedily(intent, kept: kept, in: room, limit: limit)
        for step in steps {
            if step.item.isAnchor || step.item.kind == .ceilingLight {
                #expect(!step.proposal.poses.isEmpty, "\(step.item.id): \(step.proposal.reason ?? "")")
            }
        }
        // Asked for fewer poses than it has, the proposer returns exactly that many, and the best-ranked: the first of
        // the longer list, drawn from the same generator.
        for (index, step) in steps.enumerated() where step.proposal.poses.count > 5 {
            var generator = SeededGenerator(seed: 1).split(index)
            let short = PoseProposer.poses(
                for: step.item, size: step.size, relationships: intent.relationships, zones: intent.zones,
                placed: step.placed, in: room, directions: room.directions, generator: &generator, limit: 5)
            #expect(short == Array(step.proposal.poses.prefix(5)), "\(step.item.id)")
        }
        let total = steps.map(\.seconds).reduce(0, +)
        let slowest = steps.max { $0.seconds < $1.seconds }
        print(
            "proposalTiming: \(name), \(steps.count) items, \(String(format: "%.4f", total)) s in all, mean "
                + "\(String(format: "%.4f", total / Double(max(steps.count, 1)))) s, slowest \(slowest?.item.id ?? "") "
                + "\(String(format: "%.4f", slowest?.seconds ?? 0)) s; poses per item: "
                + steps.map { "\($0.item.id) \($0.proposal.poses.count)" }.joined(separator: ", "))
    }
}
