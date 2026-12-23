import AtelierCore
import Foundation

/// A made-up MagicPlan `plan.xml` for tests and the app's screenshots, with the real file's structure and its traps.
/// Every name, uid and number is made up; the output is the same every time.
///
/// The writer always emits the structure of the real file: a `<plan>` root with made-up names and a plan-level
/// `<values>`, a non-empty `EmbeddedSymbols`, and per floor an `aggregation`, `constraints`, `symbolInstance id="floor"`
/// with the floor's name and ceiling, one floor-level instance per wall item with ids in the `W-<floor>-<n>` style and
/// `<hex>.<hex>` uids (`.auto` on a twin's), a wire whose instance has values of its own, and its furniture, each piece
/// naming a floor-level instance `F-<floor>-<n>`; each room with
/// `x`, `y`, `rotation` in radians, `type`, `constraints`, its points with values of their own, its wall items with
/// every attribute a real one has, its furniture, and an `aggregationLastValidRoom` repeating it with its points moved
/// 0.3 m, another label, another ceiling, one extra door and one extra piece of furniture. Coordinates have four decimals; `u` has six, as the real file's precision
/// needs for a position to 0.1 mm.
///
/// A plan with a `RoomSpec.floorType` also has the forms such a choice comes from (decision 1386): one MagicPlan shows
/// for a room and another symbol, with a heading, the "Floor Type" list, whose options are `floorTypes`, and a second
/// list whose values differ from its names, and one for a category. Its rooms with a floor type choose from the second
/// list too, and every repeated room names another floor type. A plan with none has neither.
public struct SyntheticMagicPlanExport: Sendable {
    public struct RoomSpec: Sendable {
        /// MagicPlan's room type, such as "Living Room".
        public var type: String
        public var label: String?
        /// `floorRoom@x`, `@y`, in the floor's frame.
        public var origin: Vec2
        /// Radians, written as is; the points are already in floor axes.
        public var rotation: Double
        /// Room-relative, clockwise on the page, as MagicPlan writes them.
        public var points: [Vec2]
        public var ceilingHeight: Double?
        public var items: [ItemSpec]
        /// The room's `<furniture>`, in order.
        public var furniture: [FurnitureSpec]
        /// The `floorRoom`'s `uid`; `nil` takes the next made-up one. Set to keep a room's uid between two plans
        /// (decision 1048).
        public var uid: String?
        /// The value the room holds for the "Floor Type" list, as written; `nil` writes none (decision 1386).
        public var floorType: String?

        public init(
            type: String, label: String? = nil, origin: Vec2, rotation: Double = 0, points: [Vec2],
            ceilingHeight: Double? = nil, items: [ItemSpec] = [], furniture: [FurnitureSpec] = [], uid: String? = nil,
            floorType: String? = nil
        ) {
            self.type = type
            self.label = label
            self.origin = origin
            self.rotation = rotation
            self.points = points
            self.ceilingHeight = ceilingHeight
            self.items = items
            self.furniture = furniture
            self.uid = uid
            self.floorType = floorType
        }
    }

    public struct ItemSpec: Sendable {
        public enum Element: String, Sendable { case door, window, wideOpening }
        public var element: Element
        public var symbolID: String
        /// The wall: from point `wallIndex` to the next.
        public var wallIndex: Int
        /// The center along the wall, 0…1.
        public var u: Double
        public var width: Double
        public var orientation: Int
        public var autoCreated: Bool
        /// Written as edited values only when set; a height of 0 writes MagicPlan's "to the ceiling".
        public var height: Double?
        public var sill: Double?
        /// The `type` attribute: 0 for glass and French doors and every other wall item, 1 otherwise.
        public var typeCode: Int
        /// The floor-level instance's `id`, when not the next `W-<floor>-<n>`.
        public var instanceID: String?
        /// The floor-level instance's `uid`; `nil` takes the next made-up one. Set to keep an opening's uid between two
        /// plans (decision 1048).
        public var uid: String?

        public init(
            element: Element, symbolID: String, wallIndex: Int, u: Double, width: Double, orientation: Int = 0,
            autoCreated: Bool = false, height: Double? = nil, sill: Double? = nil, typeCode: Int = 1,
            instanceID: String? = nil, uid: String? = nil
        ) {
            self.element = element
            self.symbolID = symbolID
            self.wallIndex = wallIndex
            self.u = u
            self.width = width
            self.orientation = orientation
            self.autoCreated = autoCreated
            self.height = height
            self.sill = sill
            self.typeCode = typeCode
            self.instanceID = instanceID
            self.uid = uid
        }
    }

    /// A `<furniture>` (decision 571): its type, where the type is written, its floor-level instance and its own `uid`,
    /// and its sizes as written, so a trap can write "nan".
    public struct FurnitureSpec: Sendable {
        /// MagicPlan's symbol; `nil` writes none anywhere.
        public var symbol: String?
        /// Writes the symbol as the element's `symbolId`.
        public var symbolOnElement: Bool
        /// Writes the symbol as its instance's `symbol`.
        public var symbolOnInstance: Bool
        /// Writes a floor-level instance and names it in `symbolInstance`.
        public var hasInstance: Bool
        /// Gives that instance a `uid`.
        public var instanceHasUID: Bool
        /// Gives the element a `uid` of its own.
        public var elementHasUID: Bool
        public var width: String
        public var depth: String
        /// `nil` writes no height.
        public var height: String?
        /// `x`, `y` and `angle` as written: room-relative meters and radians (decision 1045).
        public var x: String
        public var y: String
        public var angle: String
        /// The instance's `uid`, when it has one; `nil` takes the next made-up one.
        public var uid: String?

        public init(
            symbol: String?, symbolOnElement: Bool = false, symbolOnInstance: Bool = true, hasInstance: Bool = true,
            instanceHasUID: Bool = true, elementHasUID: Bool = false, width: String, depth: String,
            height: String? = "0.8000", x: String = "1.0000", y: String = "1.0000", angle: String = "0.0000",
            uid: String? = nil
        ) {
            self.symbol = symbol
            self.symbolOnElement = symbolOnElement
            self.symbolOnInstance = symbolOnInstance
            self.hasInstance = hasInstance
            self.instanceHasUID = instanceHasUID
            self.elementHasUID = elementHasUID
            self.width = width
            self.depth = depth
            self.height = height
            self.x = x
            self.y = y
            self.angle = angle
            self.uid = uid
        }

        /// A piece with its type on its instance, which has a `uid`, sizes in meters, centered at `at`, room-relative
        /// (1 m, 1 m when not given), turned `angle` radians.
        public static func plain(
            _ symbol: String, width: Double, depth: Double, height: Double? = nil, at center: Vec2? = nil,
            angle: Double = 0, uid: String? = nil
        ) -> FurnitureSpec {
            FurnitureSpec(
                symbol: symbol, width: String(format: "%.4f", width), depth: String(format: "%.4f", depth),
                height: height.map { String(format: "%.4f", $0) }, x: String(format: "%.4f", center?.x ?? 1),
                y: String(format: "%.4f", center?.z ?? 1), angle: String(format: "%.4f", angle), uid: uid)
        }
    }

    /// A floor-level symbol instance with no wall item, such as a decoy whose `uid` is another instance's `id`.
    public struct InstanceSpec: Sendable {
        public var id: String
        public var uid: String
        public var values: [String: String]

        public init(id: String, uid: String, values: [String: String]) {
            self.id = id
            self.uid = uid
            self.values = values
        }
    }

    public struct FloorSpec: Sendable {
        public var floorType: Int
        public var floorName: String?
        public var ceilingHeight: Double?
        public var interiorWallWidth: Double?
        public var rooms: [RoomSpec]
        public var extraInstances: [InstanceSpec]
        /// `<furniture>` directly in the floor, outside any room.
        public var furniture: [FurnitureSpec]

        public init(
            floorType: Int, floorName: String? = nil, ceilingHeight: Double? = nil, interiorWallWidth: Double? = nil,
            rooms: [RoomSpec], extraInstances: [InstanceSpec] = [], furniture: [FurnitureSpec] = []
        ) {
            self.floorType = floorType
            self.floorName = floorName
            self.ceilingHeight = ceilingHeight
            self.interiorWallWidth = interiorWallWidth
            self.rooms = rooms
            self.extraInstances = extraInstances
            self.furniture = furniture
        }
    }

    /// The plan's interior wall width, as every made-up plan writes it, in meters.
    static let interiorWallWidth = 0.12

    /// The "Floor Type" list's options, each value with its name: five the table names, then one a made-up owner added.
    public static let floorTypes: [(value: String, name: String)] = [
        ("Hardwood", "Hardwood"), ("Tile", "Tile"), ("Concrete", "Concrete"), ("Carpet", "Carpet"),
        ("Decking", "Decking"), ("made-up-option-6", "Made-up Cork"),
    ]

    public var floors: [FloorSpec]

    public init(floors: [FloorSpec]) {
        self.floors = floors
    }

    /// The `plan.xml` text.
    public func planXML() -> String {
        var writer = Writer()
        return writer.plan(floors)
    }

    /// Writes `plan.xml` into `folder`, creating it.
    public func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(planXML().utf8).write(to: folder.appending(path: "plan.xml"), options: .atomic)
    }

    /// MagicPlan's room type for an Atelier room type, the inverse of the importer's proposal where one exists.
    public static func magicPlanType(of roomType: RoomType) -> String {
        switch roomType {
        case .livingRoom: "Living Room"
        case .bedroom: "Bedroom"
        case .diningRoom: "Dining Room"
        case .homeOffice: "Office"
        case .other, .unspecified: "Other"
        }
    }

    /// The fixture rooms on one floor in a row along +x, 1 m apart, each as a room of its MagicPlan type, its doors and
    /// closet doors as `doorhinged` with an orientation made from the fixture's hinged swing (none: 0), a hinged pair as
    /// `doordoublehinged` with orientation 0 (decision 860), windows as
    /// `windowhung`, passages as `dooropening`; heights and sills written as edited values only where they differ from
    /// `MagicPlanDefaults`. Each room's ceiling is written as its own.
    public static func row(of rooms: [AtelierCore.Room]) -> SyntheticMagicPlanExport {
        var specs: [RoomSpec] = []
        var x = 0.0
        for room in rooms {
            let spec = roomSpec(of: room, at: x)
            let width = (room.outline.map(\.x).max() ?? 0) - (room.outline.map(\.x).min() ?? 0)
            specs.append(spec)
            x += width + 1
        }
        return SyntheticMagicPlanExport(floors: [FloorSpec(floorType: 0, rooms: specs)])
    }

    /// `row(of:)`, and behind the first closet door of the first bedroom among `rooms` a reach-in as MagicPlan writes
    /// one: a room of type `Closet`, labeled "Made-up Reach-in", with the bedroom's ceiling as its own, 0.61 m deep and
    /// 0.15 m wider than the door on each side, its near face the plan's interior wall width behind the bedroom's wall,
    /// listing the door as an automatic twin (decision 1321). Without such a door, `row(of:)` alone.
    public static func withClosets(_ rooms: [AtelierCore.Room]) -> SyntheticMagicPlanExport {
        var export = row(of: rooms)
        for (index, room) in rooms.enumerated() where room.roomType == .bedroom {
            // The bedroom's items are its openings on known walls, in order.
            let openings = room.openings.filter { room.wall($0.wallID) != nil }
            guard let position = openings.firstIndex(where: { $0.kind == .closetDoor }),
                let door = openings[position].segment(in: room), let inward = openings[position].inwardNormal(in: room)
            else { continue }
            let spec = export.floors[0].rooms[index]
            let minimum = Vec2(x: room.outline.map(\.x).min() ?? 0, z: room.outline.map(\.z).min() ?? 0)
            let toFloor = spec.origin - minimum - inward * interiorWallWidth
            let near = [door.a - door.direction * 0.15 + toFloor, door.b + door.direction * 0.15 + toFloor]
            // Along the wall and back: clockwise on the page, since the room lies on the other side of its wall.
            let corners = near + near.reversed().map { $0 - inward * 0.61 }
            let origin = Vec2(x: corners.map(\.x).min() ?? 0, z: corners.map(\.z).min() ?? 0)
            var twin = spec.items[position]
            twin.wallIndex = 0
            twin.u = 0.5
            twin.autoCreated = true
            export.floors[0].rooms.append(
                RoomSpec(
                    type: "Closet", label: "Made-up Reach-in", origin: origin, points: corners.map { $0 - origin },
                    ceilingHeight: room.ceilingHeight, items: [twin]))
            break
        }
        return export
    }

    public enum CabinetsError: Error, Equatable, CustomStringConvertible {
        /// The first room, by its label or type, has no place for the run and the island.
        case noFreeWall(room: String)

        public var description: String {
            switch self {
            case .noFreeWall(let room):
                "The \(room) has no wall without an opening that is long enough for the made-up cabinets, with room for "
                    + "an island in front of it."
            }
        }
    }

    /// Adds made-up kitchen cabinets to the first room, along its longest wall without an opening (decision 1373), each
    /// placed and turned as `FeatureReading` reads it. Centered on the wall, end to end and 24″ deep: a 15″, an 18″, a
    /// drawer, an adjustable and a filler base cabinet, the 18″ one drawn 0.02 m through the wall and the adjustable
    /// one with no height. Over the first three, a wall cabinet each; 1 m in front of the run, an island; and an object
    /// named only by a made-up UUID, as MagicPlan's library names one. Their uids are `mu-cab-1` to `mu-cab-10`, in
    /// that order. A room without such a wall is refused and nothing is added.
    public mutating func addCabinets() throws(CabinetsError) {
        guard let floor = floors.firstIndex(where: { !$0.rooms.isEmpty }) else { throw .noFreeWall(room: "plan") }
        let room = floors[floor].rooms[0]
        let bases: [(symbol: String, width: Double, through: Double, height: Double?)] = [
            ("basecabinet15.us", 0.381, 0, 0.914), ("basecabinet18.us", 0.4572, 0.02, 0.914),
            ("basecabinetdrawers.us", 0.4572, 0, 0.914), ("basecabinetadjustable.us", 0.9144, 0, nil),
            ("basecabinetfiller.us", 0.0762, 0, 0.914),
        ]
        let depth = 0.6096
        let island = (width: 1.5, depth: 0.9)
        let run = bases.map(\.width).reduce(0, +)
        // Clear of the walls at each end, so no cabinet is nearer to one of them than to its own.
        let endClearance = 0.3
        let count = room.points.count
        let walls = (0..<count).filter { index in !room.items.contains { $0.wallIndex == index } }
            .map { Segment(a: room.points[$0], b: room.points[($0 + 1) % count]) }
        guard let wall = walls.max(by: { $0.length < $1.length }), wall.length >= run + 2 * endClearance else {
            throw .noFreeWall(room: room.label ?? room.type)
        }
        // The points run clockwise on the page, so the room is on this side of the wall.
        let inward = Vec2(x: -wall.direction.z, z: wall.direction.x)
        let yaw = Angle.normalized(atan2(inward.x, inward.z) * 180 / .pi)
        func box(along: Double, off: Double, width: Double, depth: Double) -> OrientedBox {
            OrientedBox(
                center: wall.a + wall.direction * along + inward * (off + depth / 2), width: width, depth: depth,
                yawDegrees: yaw)
        }
        let outline = Polygon(vertices: room.points)
        let whole = box(along: wall.length / 2, off: 0, width: run, depth: depth)
        let islandBox = box(along: wall.length / 2, off: depth + 1, width: island.width, depth: island.depth)
        guard outline.contains(whole.shape, tolerance: 0.001), outline.contains(islandBox.shape, tolerance: 0.001)
        else {
            throw .noFreeWall(room: room.label ?? room.type)
        }

        // The inverse of `FurnitureFrame`'s reading.
        var furniture: [FurnitureSpec] = []
        func add(_ symbol: String, _ box: OrientedBox, height: Double?) {
            let position = FurnitureFrame.position(box.center, rotation: room.rotation, sign: -FurnitureFrame.sign)
            let angle = -FurnitureFrame.sign * box.yawDegrees * .pi / 180 - room.rotation
            furniture.append(
                .plain(
                    symbol, width: box.width, depth: box.depth, height: height, at: position, angle: angle,
                    uid: "mu-cab-\(furniture.count + 1)"))
        }
        var start = (wall.length - run) / 2
        var centers: [Double] = []
        for base in bases {
            centers.append(start + base.width / 2)
            start += base.width
        }
        for (base, center) in zip(bases, centers) {
            add(
                base.symbol, box(along: center, off: -base.through, width: base.width, depth: depth),
                height: base.height)
        }
        for (base, center) in zip(bases, centers).prefix(3) {
            add("wallcabinet", box(along: center, off: 0, width: base.width, depth: 0.3048), height: 0.762)
        }
        add("islandkitchen", islandBox, height: 0.914)
        add(
            "furniture-00000000-0000-4000-8000-00000000000c",
            box(along: endClearance, off: depth + 1, width: 0.4, depth: 0.4), height: 0.5)
        floors[floor].rooms[0].furniture += furniture
    }

    /// `row(of:)` with the real file's traps added, for the importer's tests and the screenshots. The first floor,
    /// "Made-up Floor" (ceiling 2.5 m), holds the row, then a hall (`rotation` 2.8492, no ceiling of its own, labeled)
    /// with an outlet, a switch and a painting among its doors, a glass door with `type` 0, a double door, a pocket
    /// door, a wide opening to the ceiling, an edited window found by its instance's `id` beside a decoy whose `uid` is
    /// that `id`, a door it shares with the closet listed in the hall only and one listed in both (the closet's an
    /// automatic twin); the closet (only a `type`, a ceiling of its own); and a laundry whose edited window rises
    /// 0.40 m above its ceiling. The second floor (`floorType` −52, unnamed, no ceiling) and the third (`floorType` 1,
    /// "Made-up Upstairs", its own interior wall width) hold one room each.
    ///
    /// Furniture (decision 571), the made-up kinds of `trapFurniture`: in the hall, a sofa typed on its element, two
    /// armchairs typed on their instance, a coffee table with no height, a bathtub (not furniture), an invented type and
    /// a library symbol named by a UUID (unmapped), and four left out: an armchair whose width is "nan", a rug whose
    /// depth is 0, one with no type anywhere and one with no ID anywhere; a bench on the first floor outside any room,
    /// whose ID is its own `uid`; a desk on the second floor whose instance has no `uid`, so its ID is the floor's and
    /// the instance's; and in the upstairs bedroom a double bed and two nightstands.
    ///
    /// Floor types (decision 1386): Hardwood in the row's first room and Carpet in its others, Tile in the hall, Concrete
    /// in the closet, the made-up owner's own Made-up Cork in the laundry, none in the second floor's room and Decking
    /// upstairs.
    public static func withTraps(_ rooms: [AtelierCore.Room]) -> SyntheticMagicPlanExport {
        var export = row(of: rooms)
        for index in export.floors[0].rooms.indices {
            export.floors[0].rooms[index].floorType = index == 0 ? "Hardwood" : "Carpet"
        }
        let rectangle = { (width: Double, depth: Double) -> [Vec2] in
            [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: depth), Vec2(x: 0, z: depth)]
        }
        let hall = RoomSpec(
            type: "Hall", label: "Made-up Hall", origin: Vec2(x: 0, z: 10), rotation: 2.8492,
            points: rectangle(6, 3),
            items: [
                ItemSpec(element: .door, symbolID: "outlet", wallIndex: 0, u: 0.1, width: 0.1, typeCode: 0),
                ItemSpec(
                    element: .door, symbolID: "doorglass", wallIndex: 0, u: 0.25, width: 0.9, orientation: 1,
                    typeCode: 0),
                ItemSpec(element: .door, symbolID: "switch", wallIndex: 0, u: 0.4, width: 0.08, typeCode: 0),
                ItemSpec(element: .door, symbolID: "doordoublehinged", wallIndex: 0, u: 0.6, width: 1.5),
                ItemSpec(element: .door, symbolID: "doorpocket", wallIndex: 0, u: 0.85, width: 0.8, height: 2.03),
                // Shared with the closet: listed here only, then listed in both.
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 1, u: 0.8 / 3, width: 0.8, orientation: 2),
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 1, u: 2.2 / 3, width: 0.8, orientation: 0),
                ItemSpec(element: .door, symbolID: "painting", wallIndex: 2, u: 0.2, width: 0.6, typeCode: 0),
                ItemSpec(element: .wideOpening, symbolID: "dooropening", wallIndex: 2, u: 0.5, width: 2.0, height: 0),
                ItemSpec(
                    element: .window, symbolID: "windowhung", wallIndex: 3, u: 0.5, width: 1.0, height: 1.3, sill: 0.9,
                    instanceID: "W-3-0"),
            ],
            furniture: [
                FurnitureSpec(
                    symbol: "sofa", symbolOnElement: true, symbolOnInstance: false, width: "2.1000", depth: "0.9000",
                    height: "0.8500"),
                .plain("armchair", width: 0.85, depth: 0.8, height: 0.95),
                .plain("armchair", width: 0.85, depth: 0.8, height: 0.95),
                .plain("coffeetable", width: 1.1, depth: 0.6),
                .plain("bathtub", width: 1.7, depth: 0.75, height: 0.6),
                .plain("madeupwidget", width: 0.5, depth: 0.5, height: 0.5),
                .plain("furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10", width: 0.6, depth: 0.4, height: 1.0),
                FurnitureSpec(symbol: "armchair", width: "nan", depth: "0.8000"),
                FurnitureSpec(symbol: "rug", width: "2.0000", depth: "0.0000", height: "0.0100"),
                FurnitureSpec(symbol: nil, width: "0.5000", depth: "0.5000"),
                FurnitureSpec(
                    symbol: "sidetable", symbolOnElement: true, symbolOnInstance: false, hasInstance: false,
                    width: "0.5000", depth: "0.5000"),
            ], floorType: "Tile")
        let closet = RoomSpec(
            type: "Closet", origin: Vec2(x: 6.12, z: 10), points: rectangle(2, 3), ceilingHeight: 2.4,
            items: [
                ItemSpec(
                    element: .door, symbolID: "doorhinged", wallIndex: 3, u: 0.8 / 3, width: 0.8, orientation: 3,
                    autoCreated: true)
            ], floorType: "Concrete")
        let laundry = RoomSpec(
            type: "Laundry Room", label: "Made-up Laundry", origin: Vec2(x: 10, z: 10), points: rectangle(3, 2.5),
            ceilingHeight: 2.0,
            items: [
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.3, width: 0.8, height: 1.95),
                ItemSpec(element: .window, symbolID: "windowhung", wallIndex: 2, u: 0.5, width: 1.0, height: 1.4),
            ], floorType: "made-up-option-6")
        export.floors[0].floorName = "Made-up Floor"
        export.floors[0].ceilingHeight = 2.5
        export.floors[0].rooms += [hall, closet, laundry]
        export.floors[0].extraInstances = [
            InstanceSpec(id: "W-1-90", uid: "W-3-0", values: ["wallItemDistanceToFloor": "0.3"])
        ]
        export.floors[0].furniture = [
            FurnitureSpec(
                symbol: "bench", symbolOnElement: true, symbolOnInstance: false, hasInstance: false,
                elementHasUID: true, width: "1.2000", depth: "0.4000", height: "0.4500")
        ]
        let studio = RoomSpec(
            type: "Office", label: "Made-up Studio", origin: Vec2(x: 0, z: 0), points: rectangle(3.5, 3),
            items: [ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 1, u: 0.5, width: 0.8, height: 2.03)])
        let upstairs = RoomSpec(
            type: "Bedroom", label: "Made-up Bedroom", origin: Vec2(x: -7, z: 2), points: rectangle(4, 3.5),
            items: [
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.2, width: 0.8, orientation: 2),
                ItemSpec(element: .window, symbolID: "windowcasement", wallIndex: 2, u: 0.5, width: 1.2, sill: 0.8),
            ],
            furniture: [
                .plain("doublebed", width: 1.4, depth: 2.0, height: 0.55),
                .plain("nightstand", width: 0.5, depth: 0.4, height: 0.6),
                .plain("nightstand", width: 0.5, depth: 0.4, height: 0.6),
            ], floorType: "Decking")
        export.floors.append(
            FloorSpec(
                floorType: -52, rooms: [studio],
                furniture: [
                    FurnitureSpec(
                        symbol: "desk", instanceHasUID: false, width: "1.4000", depth: "0.7000", height: "0.7500")
                ]))
        export.floors.append(
            FloorSpec(
                floorType: 1, floorName: "Made-up Upstairs", ceilingHeight: 2.6, interiorWallWidth: 0.127,
                rooms: [upstairs]))
        return export
    }

    /// A fixture room as a MagicPlan room at `x` along the row: points clockwise on the page, starting at the outline's
    /// first vertex, so fixture wall `k` is the file's wall `n − 1 − k`, run the other way.
    static func roomSpec(of room: AtelierCore.Room, at x: Double) -> RoomSpec {
        let minimum = Vec2(x: room.outline.map(\.x).min() ?? 0, z: room.outline.map(\.z).min() ?? 0)
        let count = room.outline.count
        let points = (0..<count).map { room.outline[(count - $0) % count] - minimum }
        var items: [ItemSpec] = []
        for opening in room.openings {
            guard let wallIndex = room.walls.firstIndex(where: { $0.id == opening.wallID }) else { continue }
            let wall = room.walls[wallIndex]
            let fileWall = (count - 1 - wallIndex) % count
            let center = wall.length - opening.offset - opening.width / 2
            let element: ItemSpec.Element = opening.kind == .window ? .window : .door
            let symbol: String
            let defaults: (height: Double, sill: Double)
            switch opening.kind {
            case .window:
                symbol = "windowhung"
                defaults = (MagicPlanDefaults.windowHeight, MagicPlanDefaults.windowSill)
            case .passage:
                symbol = "dooropening"
                defaults = (MagicPlanDefaults.doorHeight, MagicPlanDefaults.doorSill)
            case .door, .closetDoor:
                // A hinged pair is MagicPlan's double hinged door, whose orientation the importer does not read
                // (decision 860).
                symbol =
                    opening.swing.map { $0.style == .hinged && $0.isPair } == true ? "doordoublehinged" : "doorhinged"
                defaults = (MagicPlanDefaults.doorHeight, MagicPlanDefaults.doorSill)
            }
            var orientation = 0
            if let swing = opening.swing, swing.style == .hinged, !swing.isPair {
                if swing.hinge == .nearStart { orientation |= 2 }
                if swing.direction == .outward { orientation |= 1 }
            }
            items.append(
                ItemSpec(
                    element: element, symbolID: symbol, wallIndex: fileWall, u: center / wall.length,
                    width: opening.width, orientation: orientation,
                    height: abs(opening.height - defaults.height) > 1e-9 ? opening.height : nil,
                    sill: abs(opening.sillHeight - defaults.sill) > 1e-9 ? opening.sillHeight : nil))
        }
        return RoomSpec(
            type: magicPlanType(of: room.roomType), origin: Vec2(x: x, z: 0), points: points,
            ceilingHeight: room.ceilingHeight, items: items)
    }
}

/// Writes the XML text, numbering uids and timestamps from counters so the output never changes.
private struct Writer {
    private static let floorTypeKey = "qcustomfield.aaaa1111q1"
    private static let conditionKey = "qcustomfield.aaaa1111q2"

    private var counter = 0
    private var text = ""
    private var hasFloorTypes = false

    private mutating func next() -> Int {
        counter += 1
        return counter
    }

    private mutating func uid() -> String {
        let n = next()
        return String(format: "%08x.%08x", n &* 2_654_435_761 & 0xffff_ffff, n)
    }

    private func number(_ value: Double) -> String {
        String(format: "%.4f", value)
    }

    private mutating func line(_ indent: Int, _ content: String) {
        text += String(repeating: "  ", count: indent) + content + "\n"
    }

    private func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private func values(_ pairs: [(String, String)]) -> String {
        "<values>" + pairs.map { "<value key=\"\($0.0)\">\(escaped($0.1))</value>" }.joined() + "</values>"
    }

    mutating func plan(_ floors: [SyntheticMagicPlanExport.FloorSpec]) -> String {
        hasFloorTypes = floors.contains { $0.rooms.contains { $0.floorType != nil } }
        text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        line(
            0,
            "<plan name=\"Made-up House\" deviceName=\"Made-up Device\" mpVersion=\"2026.45.0\" "
                + "compatVersion=\"1\" "
                + "interiorWallWidth=\"\(number(SyntheticMagicPlanExport.interiorWallWidth))\" "
                + "exteriorWallWidth=\"0.2500\" "
                + "id=\"made-up-plan\" uid=\"\(uid())\" type=\"0\" currentFloor=\"0\">")
        line(1, values([("date", "2026-12-05"), ("statistics.interiorWalls", "1")]))
        line(1, "<EmbeddedSymbols>")
        line(
            2,
            "<form><symbol id=\"made-up-form\">\(values([("ceilingHeight", "9.9000")]))</symbol>"
                + "<field name=\"made-up-field\"/><name>Made-up form</name></form>")
        if hasFloorTypes { floorTypeForms() }
        line(1, "</EmbeddedSymbols>")
        for (index, floor) in floors.enumerated() {
            self.floor(floor, position: index + 1)
        }
        line(0, "</plan>")
        return text
    }

    /// The forms of a plan with floor types: a room's, which another symbol shares, and a category's.
    private mutating func floorTypeForms() {
        func list(_ id: String, _ name: String, _ options: [(value: String, name: String)]) -> String {
            "<field id=\"\(id)\" type=\"list\"><name language=\"en\">\(name)</name>"
                + options.map {
                    "<option value=\"\(escaped($0.value))\"><name language=\"en\">\(escaped($0.name))</name></option>"
                }.joined() + "</field>"
        }
        line(
            2,
            "<form id=\"aaaa1111-2222-4333-8444-555566667777\" sortKey=\"1\"><symbol id=\"room\"/>"
                + "<symbol id=\"made-up-other\"/>"
                + "<field id=\"qfield_title.aaaa1111222243338444555566667777\" type=\"titleLabel\">"
                + "<name language=\"en\">Example Section</name></field>"
                + list(Self.floorTypeKey, "Floor Type", SyntheticMagicPlanExport.floorTypes)
                + list(Self.conditionKey, "Made-up Condition", [("1", "Made-up Good"), ("2", "Made-up Worn")])
                + "</form>")
        line(
            2,
            "<form id=\"bbbb1111-2222-4333-8444-555566667777\" sortKey=\"2\"><category id=\"made-up-category\"/>"
                + list("qcustomfield.bbbb1111q1", "Floor Type", [("Tile", "Tile")]) + "</form>")
    }

    private mutating func floor(_ floor: SyntheticMagicPlanExport.FloorSpec, position: Int) {
        line(1, "<floor floorType=\"\(floor.floorType)\" uid=\"\(uid())\" rotation=\"0\" compassAngle=\"0\">")
        line(2, "<aggregation version=\"1\" migration=\"0\"/>")
        line(2, "<constraints/>")
        var floorValues: [(String, String)] = []
        if let name = floor.floorName { floorValues.append(("floorName", name)) }
        if let ceiling = floor.ceilingHeight { floorValues.append(("ceilingHeight", number(ceiling))) }
        if let width = floor.interiorWallWidth { floorValues.append(("interiorWallWidth", number(width))) }
        line(
            2, "<symbolInstance id=\"floor\" uid=\"\(uid())\" symbol=\"floor\">\(values(floorValues))</symbolInstance>")
        // The wall items' floor-level instances, in room then item order.
        var instanceIDs: [[String]] = []
        var itemNumber = 0
        for room in floor.rooms {
            var ids: [String] = []
            for item in room.items {
                itemNumber += 1
                let id = item.instanceID ?? "W-\(position)-\(itemNumber)"
                ids.append(id)
                var pairs: [(String, String)] = [("distanceUnit", "ft")]
                if let height = item.height { pairs.append(("wallItemHeight", number(height))) }
                if let sill = item.sill { pairs.append(("wallItemDistanceToFloor", number(sill))) }
                let instanceUID = item.uid ?? (uid() + (item.autoCreated ? ".auto" : ""))
                line(
                    2,
                    "<symbolInstance id=\"\(id)\" uid=\"\(instanceUID)\" symbol=\"\(item.symbolID)\">"
                        + "\(values(pairs))</symbolInstance>")
            }
            instanceIDs.append(ids)
        }
        // The furniture's floor-level instances: the floor's own, then each room's, numbered `F-<floor>-<n>`.
        var furnitureNumber = 0
        func furnitureIDs(_ furniture: [SyntheticMagicPlanExport.FurnitureSpec]) -> [String?] {
            furniture.map { spec in
                furnitureNumber += 1
                return spec.hasInstance ? "F-\(position)-\(furnitureNumber)" : nil
            }
        }
        let floorFurnitureIDs = furnitureIDs(floor.furniture)
        let roomFurnitureIDs = floor.rooms.map { furnitureIDs($0.furniture) }
        for (spec, id) in zip(
            floor.furniture + floor.rooms.flatMap(\.furniture), floorFurnitureIDs + roomFurnitureIDs.flatMap { $0 })
        {
            guard let id else { continue }
            var attributes = "id=\"\(id)\""
            if spec.instanceHasUID { attributes += " uid=\"\(spec.uid ?? uid())\"" }
            if spec.symbolOnInstance, let symbol = spec.symbol { attributes += " symbol=\"\(escaped(symbol))\"" }
            line(2, "<symbolInstance \(attributes)>\(values([("distanceUnit", "ft")]))</symbolInstance>")
        }
        for instance in floor.extraInstances {
            line(
                2,
                "<symbolInstance id=\"\(instance.id)\" uid=\"\(instance.uid)\" symbol=\"windowhung\">"
                    + "\(values(instance.values.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))</symbolInstance>"
            )
        }
        line(
            2,
            "<wires><wire><symbolInstance id=\"E-\(position)-1\" uid=\"\(uid())\" symbol=\"wire\">"
                + "\(values([("ceilingHeight", "9.9000")]))</symbolInstance></wire></wires>")
        for (spec, id) in zip(floor.furniture, floorFurnitureIDs) {
            line(2, furniture(spec, instanceID: id))
        }
        for (index, room) in floor.rooms.enumerated() {
            self.room(
                room, instanceIDs: instanceIDs[index], furnitureIDs: roomFurnitureIDs[index], position: position)
        }
        line(1, "</floor>")
    }

    private mutating func room(
        _ room: SyntheticMagicPlanExport.RoomSpec, instanceIDs: [String], furnitureIDs: [String?], position: Int
    ) {
        let roomUID = room.uid ?? uid()
        let attributes =
            "uid=\"\(roomUID)\" x=\"\(number(room.origin.x))\" y=\"\(number(room.origin.z))\" "
            + "rotation=\"\(number(room.rotation))\" type=\"\(escaped(room.type))\" floor=\"\(position)\" "
            + "magicType=\"0\" capturedWithARkit=\"0\""
        line(2, "<floorRoom \(attributes)>")
        line(3, "<constraints/>")
        if let label = room.label { line(3, "<label>\(escaped(label))</label>") }
        for (index, point) in room.points.enumerated() {
            let next = room.points[(index + 1) % room.points.count]
            line(
                3,
                "<point uid=\"\(uid())\" interior_x=\"\(number(point.x))\" interior_y=\"\(number(point.z))\" "
                    + "time=\"\(1_790_000_000 + counter)\">"
                    + "\(values([("length", number(point.distance(to: next)))]))</point>")
        }
        var own: [(String, String)] = []
        if let ceiling = room.ceilingHeight { own.append(("ceilingHeight", number(ceiling))) }
        if let floorType = room.floorType {
            own += [(Self.floorTypeKey, floorType), (Self.conditionKey, "2")]
        }
        if !own.isEmpty { line(3, values(own)) }
        for (index, item) in room.items.enumerated() {
            line(3, self.item(item, instanceID: instanceIDs[index]))
        }
        for (spec, id) in zip(room.furniture, furnitureIDs) {
            line(3, furniture(spec, instanceID: id))
        }
        // The repeated room MagicPlan keeps inside, with moved points, another label and ceiling, and an extra door.
        line(3, "<aggregationLastValidRoom \(attributes)>")
        line(4, "<label>Made-up Old Label</label>")
        for point in room.points {
            line(4, "<point interior_x=\"\(number(point.x + 0.3))\" interior_y=\"\(number(point.z + 0.3))\"/>")
        }
        var earlier = [("ceilingHeight", "3.3000")]
        if hasFloorTypes { earlier.append((Self.floorTypeKey, room.floorType == "Tile" ? "Concrete" : "Tile")) }
        line(4, values(earlier))
        for (index, item) in room.items.enumerated() {
            line(4, self.item(item, instanceID: instanceIDs[index]))
        }
        line(
            4,
            self.item(
                SyntheticMagicPlanExport.ItemSpec(
                    element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.5, width: 0.7),
                instanceID: "W-\(position)-99"))
        for (spec, id) in zip(room.furniture, furnitureIDs) {
            line(4, furniture(spec, instanceID: id))
        }
        line(
            4,
            furniture(
                SyntheticMagicPlanExport.FurnitureSpec(
                    symbol: "armchair", symbolOnElement: true, hasInstance: false, elementHasUID: true,
                    width: "0.8000", depth: "0.8000"),
                instanceID: nil))
        line(3, "</aggregationLastValidRoom>")
        line(2, "</floorRoom>")
    }

    /// A `<furniture>` with the attributes a real one has: position, angle, sizes, its instance and `type`.
    private mutating func furniture(_ spec: SyntheticMagicPlanExport.FurnitureSpec, instanceID: String?) -> String {
        var attributes = ""
        if spec.symbolOnElement, let symbol = spec.symbol { attributes += "symbolId=\"\(escaped(symbol))\" " }
        if spec.elementHasUID { attributes += "uid=\"\(uid())\" " }
        attributes += "x=\"\(spec.x)\" y=\"\(spec.y)\" angle=\"\(spec.angle)\" "
        attributes += "width=\"\(spec.width)\" depth=\"\(spec.depth)\" "
        if let height = spec.height { attributes += "height=\"\(height)\" " }
        if let instanceID { attributes += "symbolInstance=\"\(instanceID)\" " }
        return "<furniture \(attributes)type=\"0\"/>"
    }

    private mutating func item(_ item: SyntheticMagicPlanExport.ItemSpec, instanceID: String) -> String {
        let u = String(format: "%.6f", item.u)
        let width = number(item.width)
        return "<\(item.element.rawValue) symbolId=\"\(item.symbolID)\" symbolInstance=\"\(instanceID)\" "
            + "point=\"\(item.wallIndex)\" u=\"\(u)\" width=\"\(width)\" depth=\"0.1000\" "
            + "orientation=\"\(item.orientation)\" autoCreated=\"\(item.autoCreated ? 1 : 0)\" "
            + "timestamp=\"\(1_790_000_000 + next()).2500\" type=\"\(item.typeCode)\" interior_point=\"0\" "
            + "prevDim=\"0\" nextDim=\"0\" setWidth=\"\(width)\" refSymbolId=\"\(item.symbolID)\" refU=\"\(u)\" "
            + "refWidth=\"\(width)\" refDepth=\"0.1000\" refOrientation=\"\(item.orientation)\" refPrevDim=\"0\" "
            + "refNextDim=\"0\" refSetWidth=\"\(width)\" refType=\"\(item.typeCode)\" refWallItemType=\"0\"/>"
    }
}
