import AtelierCore
import Foundation

/// Two arrangements of the owner's room an interview may compare, each placed by the solver (decision 2156).
public struct InterviewArrangements: Sendable, Equatable {
    public var contrast: InterviewContrast
    /// One layout a side, each passing every hard rule.
    public var layouts: [Layout]

    public init(contrast: InterviewContrast, layouts: [Layout]) {
        self.contrast = contrast
        self.layouts = layouts
    }
}

/// The contrasts an interview may show for each type of room, and the layouts that show them (decision 2156). A side
/// says only what its layout is sure to hold: every item required, every relation met. The coordinator's, changeable.
public enum InterviewContrasts {
    typealias Solve = @Sendable (SolverInput) async -> SolverOutput

    struct Recipe: Sendable {
        var contrast: InterviewContrast
        var intents: [DesignIntent]
        /// What each side's caption says faces what, by item ID, checked on the layout itself: the solver takes a sofa
        /// well to one side of a TV as facing it, and a picture of that is not what the caption says.
        var facing: [[(seat: String, target: String)]] = [[], []]
    }

    /// How far a seat may be turned from what it is said to face.
    static let facingAngle = 30.0

    /// A smaller search than a design's: these are pictures to choose between, made while the owner answers.
    static let options = SolverOptions(count: 4, evaluationBudget: 6000, workers: 4, retryBudgetFactor: 1)

    /// The pairs that came out for `room` around `kept`, in the recipes' order. A pair is left out when a side breaks a
    /// hard rule, leaves out an item or misses a relation, when both sides stand alike, or when a kept piece already
    /// fills the part of one of its main pieces.
    public static func arrangements(room: PreparedRoom, kept: [PlacedItem], now: Date) async -> [InterviewArrangements]
    {
        await arrangements(room: room, kept: kept, now: now, solve: { await LayoutSolver.solve($0) })
    }

    static func arrangements(
        room: PreparedRoom, kept: [PlacedItem], now: Date, solve: Solve
    ) async -> [InterviewArrangements] {
        var found: [InterviewArrangements] = []
        for recipe in recipes(for: room.room) {
            let anchors = Set(recipe.intents.flatMap(\.items).filter(\.isAnchor).map(\.kind))
            guard !kept.contains(where: { anchors.contains($0.kind) }) else { continue }
            var layouts: [Layout] = []
            for (intent, facing) in zip(recipe.intents, recipe.facing) {
                if Task.isCancelled { return found }
                let output = await solve(
                    SolverInput(
                        room: room, intent: intent, keptItems: kept, seed: 1, createdAt: now, options: options))
                guard let best = plainest(output, facing: facing) else { break }
                layouts.append(best.layout)
            }
            guard layouts.count == recipe.intents.count, differ(layouts) else { continue }
            found.append(InterviewArrangements(contrast: recipe.contrast, layouts: layouts))
        }
        return found
    }

    /// The layout that shows its caption most plainly: of those that hold every item and relation, the one that meets the
    /// most of what each relation prefers, such as a coffee table centered on its sofa, and then the best scored.
    static func plainest(_ output: SolverOutput, facing: [(seat: String, target: String)] = []) -> ScoredLayout? {
        guard output.unplaced.isEmpty, output.failedRelationships.isEmpty else { return nil }
        var best: ScoredLayout?
        for layout in output.layouts where layout.report.isValid && layout.droppedItemIDs.isEmpty {
            guard facing.allSatisfy({ faces($0.seat, $0.target, in: layout.layout) }), tvsStand(in: layout.layout)
            else { continue }
            if layout.preferencesMet > best?.preferencesMet ?? -1 { best = layout }
        }
        return best
    }

    static func faces(_ seat: String, _ target: String, in layout: Layout) -> Bool {
        guard let seat = layout.item(seat), let target = layout.item(target) else { return false }
        let toward = target.position - seat.position
        let front = Vec2(x: 0, z: 1).rotated(byDegrees: seat.yawDegrees)
        let length = toward.length
        return length > 0 && front.dot(toward) / length >= cos(facingAngle * .pi / 180)
    }

    /// Whether every TV is over a TV stand, where there is one.
    private static func tvsStand(in layout: Layout) -> Bool {
        let stands = layout.items.filter { $0.kind == .tvStand }
        guard !stands.isEmpty else { return true }
        return layout.items.filter { $0.kind == .tv && $0.mount == .surface }.allSatisfy { tv in
            stands.contains { $0.footprint.shape.contains(tv.position) }
        }
    }

    /// Whether the two look different: another set of kinds, or a shared item that stands or faces elsewhere.
    static func differ(_ layouts: [Layout]) -> Bool {
        guard layouts.count == 2 else { return false }
        let kinds = layouts.map { $0.items.map(\.kind.rawValue).sorted() }
        if kinds[0] != kinds[1] { return true }
        return layouts[0].items.contains { item in
            guard let other = layouts[1].item(item.id) else { return true }
            let turn = abs(item.yawDegrees - other.yawDegrees)
            return item.position.distance(to: other.position) >= ConversationConstants.alternativeMinimumMove
                || min(turn, 360 - turn) >= ConversationConstants.alternativeMinimumTurn
        }
    }

    // MARK: The recipes

    static func recipes(for room: Room) -> [Recipe] {
        switch room.roomType {
        case .livingRoom: [talkOrScreen, oneGroupOrTwo]
        case .bedroom: [bedPlace, deskOrChair]
        case .homeOffice: [deskFacing(room)].compactMap { $0 }
        case .diningRoom: [diningStorage]
        case .other, .unspecified: []
        }
    }

    private static func item(
        _ id: String, _ kind: FurnitureKind, in zone: String = "main", anchor: Bool = false, mount: Mount = .floor
    ) -> ItemIntent {
        let size = kind.typicalSize
        func range(_ bounds: ClosedRange<Double>) -> LengthRange {
            LengthRange(min: bounds.lowerBound, max: bounds.upperBound)
        }
        return ItemIntent(
            id: id, kind: kind, zoneID: zone, widthRange: range(size.width), depthRange: range(size.depth),
            heightRange: range(size.height), required: true, isAnchor: anchor, mount: mount)
    }

    private static func intent(
        _ zones: [ZoneIntent], _ items: [ItemIntent], _ relations: [Relationship], _ words: String
    ) -> DesignIntent {
        DesignIntent(zones: zones, items: items, relationships: relations, rationale: words)
    }

    private static func recipe(
        _ id: String, _ first: DesignIntent, _ second: DesignIntent,
        facing: [[(seat: String, target: String)]] = [[], []]
    ) -> Recipe {
        Recipe(
            contrast: InterviewContrast(id: id, sides: [first.rationale, second.rationale]), intents: [first, second],
            facing: facing)
    }

    private static let eachOther = [(seat: "sofa-1", target: "armchair-1"), (seat: "armchair-1", target: "sofa-1")]

    private static let sofaGroup = [
        item("sofa-1", .sofa, anchor: true), item("coffee-table-1", .coffeeTable), item("armchair-1", .armchair),
    ]
    /// A sofa in the middle of a room is a picture of something else, and one at a wall is never turned at an angle.
    private static let sofaAtTheWall = Relationship.againstWall(item: "sofa-1", wallID: nil)
    private static let coffeeByTheSofa = Relationship.inFrontOf(
        item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: nil)

    private static let facingSeats = intent(
        [ZoneIntent(id: "main", purpose: .conversation)], sofaGroup,
        [
            sofaAtTheWall, coffeeByTheSofa,
            // In front as well as facing: a chair behind the sofa faces it too.
            .inFrontOf(item: "armchair-1", target: .item(id: "sofa-1"), gapRange: nil),
            .faces(item: "armchair-1", target: .item(id: "sofa-1"), distanceRange: nil),
        ],
        "the seats face each other, for talking")

    private static let talkOrScreen = recipe(
        "talk-or-screen", facingSeats,
        intent(
            [ZoneIntent(id: "main", purpose: .media, focalPoint: .item(id: "tv-1"))],
            sofaGroup + [
                item("tv-stand-1", .tvStand, anchor: true), item("tv-1", .tv, mount: .surface),
            ],
            [
                .againstWall(item: "tv-stand-1", wallID: nil),
                .centeredOn(item: "tv-1", target: .item(id: "tv-stand-1")),
                sofaAtTheWall,
                .facesFocalPoint(item: "sofa-1", distanceRange: nil),
                .facesFocalPoint(item: "armchair-1", distanceRange: nil),
                .beside(item: "armchair-1", target: .item(id: "sofa-1"), side: .either, gapRange: nil),
                coffeeByTheSofa,
            ], "the seats face a TV"),
        facing: [
            eachOther,
            [(seat: "sofa-1", target: "tv-1"), (seat: "armchair-1", target: "tv-1"), (seat: "tv-1", target: "sofa-1")],
        ])

    private static let oneGroupOrTwo = recipe(
        "one-group-or-two", facingSeats,
        intent(
            [ZoneIntent(id: "main", purpose: .conversation), ZoneIntent(id: "reading", purpose: .reading)],
            [
                item("sofa-1", .sofa, anchor: true), item("coffee-table-1", .coffeeTable),
                item("armchair-1", .armchair, in: "reading"), item("floor-lamp-1", .floorLamp, in: "reading"),
            ],
            [
                sofaAtTheWall, coffeeByTheSofa, .inCorner(item: "armchair-1", wallIDs: nil),
                .beside(item: "floor-lamp-1", target: .item(id: "armchair-1"), side: .either, gapRange: nil),
            ], "a sofa, and a separate reading corner"), facing: [eachOther, []])

    private static let sleeping = ZoneIntent(id: "main", purpose: .sleeping, focalPoint: .item(id: "bed-1"))

    private static let bedPlace = recipe(
        "bed-place",
        intent(
            [sleeping],
            [item("bed-1", .bed, anchor: true), item("nightstand-1", .nightstand), item("nightstand-2", .nightstand)],
            [
                .againstWall(item: "bed-1", wallID: nil),
                .flanking(items: ["nightstand-1", "nightstand-2"], target: .item(id: "bed-1")),
            ], "the bed with a nightstand on each side"),
        intent(
            [sleeping], [item("bed-1", .bed, anchor: true), item("nightstand-1", .nightstand)],
            [
                .inCorner(item: "bed-1", wallIDs: nil),
                .beside(item: "nightstand-1", target: .item(id: "bed-1"), side: .either, gapRange: nil),
            ], "the bed in a corner, with more open floor"))

    private static let deskOrChair = recipe(
        "desk-or-chair",
        intent(
            [sleeping, ZoneIntent(id: "work", purpose: .work)],
            [
                item("bed-1", .bed, anchor: true), item("desk-1", .desk, in: "work"),
                item("desk-chair-1", .deskChair, in: "work"),
            ],
            [
                .againstWall(item: "bed-1", wallID: nil), .againstWall(item: "desk-1", wallID: nil),
                .seatedAt(item: "desk-chair-1", desk: "desk-1"),
            ], "the bed and a desk to work at"),
        intent(
            [sleeping, ZoneIntent(id: "reading", purpose: .reading)],
            [
                item("bed-1", .bed, anchor: true), item("armchair-1", .armchair, in: "reading"),
                item("floor-lamp-1", .floorLamp, in: "reading"),
            ],
            [
                .againstWall(item: "bed-1", wallID: nil), .inCorner(item: "armchair-1", wallIDs: nil),
                .beside(item: "floor-lamp-1", target: .item(id: "armchair-1"), side: .either, gapRange: nil),
            ], "the bed and a chair to read in"))

    /// Facing the wall, or the door; none in a room with no way in.
    private static func deskFacing(_ room: Room) -> Recipe? {
        guard let door = room.waysIn().first else { return nil }
        let work = [ZoneIntent(id: "main", purpose: .work)]
        let items = [item("desk-1", .desk, anchor: true), item("desk-chair-1", .deskChair)]
        let seated = Relationship.seatedAt(item: "desk-chair-1", desk: "desk-1")
        return recipe(
            "desk-facing",
            intent(work, items, [.againstWall(item: "desk-1", wallID: nil), seated], "a desk against the wall"),
            intent(
                work, items,
                [seated, .faces(item: "desk-chair-1", target: .opening(id: door.id), distanceRange: nil)],
                "a desk where you sit facing the door"))
    }

    private static let diningStorage: Recipe = {
        let zone = [ZoneIntent(id: "main", purpose: .dining)]
        let chairs = (1...4).map { "dining-chair-\($0)" }
        let table = [item("dining-table-1", .diningTable, anchor: true)] + chairs.map { item($0, .diningChair) }
        let around = Relationship.around(items: chairs, target: .item(id: "dining-table-1"))
        return recipe(
            "dining-storage",
            intent(zone, table, [around], "only the table and chairs, with more open floor"),
            intent(
                zone, table + [item("sideboard-1", .sideboard)],
                [around, .againstWall(item: "sideboard-1", wallID: nil)],
                "the table and chairs with a sideboard along the wall"))
    }()
}
