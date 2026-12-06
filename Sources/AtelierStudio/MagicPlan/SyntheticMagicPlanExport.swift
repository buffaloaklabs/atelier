import AtelierCore
import Foundation

/// A made-up MagicPlan `plan.xml` for tests and the app's screenshots, with the real file's structure and its traps.
/// Every name, uid and number is made up; the output is the same every time.
///
/// The writer always emits the structure of the real file: a `<plan>` root with made-up names and a plan-level
/// `<values>`, a non-empty `EmbeddedSymbols`, and per floor an `aggregation`, `constraints`, `symbolInstance id="floor"`
/// with the floor's name and ceiling, one floor-level instance per wall item with ids in the `W-<floor>-<n>` style and
/// `<hex>.<hex>` uids (`.auto` on a twin's), a wire whose instance has values of its own, and furniture; each room with
/// `x`, `y`, `rotation` in radians, `type`, `constraints`, its points with values of their own, its wall items with
/// every attribute a real one has, and an `aggregationLastValidRoom` repeating it with its points moved 0.3 m, another
/// label, another ceiling and one extra door. Coordinates have four decimals; `u` has six, as the real file's precision
/// needs for a position to 0.1 mm.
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
        /// Writes one piece of furniture in the room.
        public var furniture: Bool

        public init(
            type: String, label: String? = nil, origin: Vec2, rotation: Double = 0, points: [Vec2],
            ceilingHeight: Double? = nil, items: [ItemSpec] = [], furniture: Bool = false
        ) {
            self.type = type
            self.label = label
            self.origin = origin
            self.rotation = rotation
            self.points = points
            self.ceilingHeight = ceilingHeight
            self.items = items
            self.furniture = furniture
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

        public init(
            element: Element, symbolID: String, wallIndex: Int, u: Double, width: Double, orientation: Int = 0,
            autoCreated: Bool = false, height: Double? = nil, sill: Double? = nil, typeCode: Int = 1,
            instanceID: String? = nil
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

        public init(
            floorType: Int, floorName: String? = nil, ceilingHeight: Double? = nil, interiorWallWidth: Double? = nil,
            rooms: [RoomSpec], extraInstances: [InstanceSpec] = []
        ) {
            self.floorType = floorType
            self.floorName = floorName
            self.ceilingHeight = ceilingHeight
            self.interiorWallWidth = interiorWallWidth
            self.rooms = rooms
            self.extraInstances = extraInstances
        }
    }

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
    /// closet doors as `doorhinged` with an orientation made from the fixture's hinged swing (none: 0), windows as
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

    /// `row(of:)` with the real file's traps added, for the importer's tests and the screenshots. The first floor,
    /// "Made-up Floor" (ceiling 2.5 m), holds the row, then a hall (`rotation` 2.8492, no ceiling of its own, labeled)
    /// with an outlet, a switch and a painting among its doors, a glass door with `type` 0, a double door, a pocket
    /// door, a wide opening to the ceiling, an edited window found by its instance's `id` beside a decoy whose `uid` is
    /// that `id`, a door it shares with the closet listed in the hall only and one listed in both (the closet's an
    /// automatic twin); the closet (only a `type`, a ceiling of its own); and a laundry whose edited window rises
    /// 0.40 m above its ceiling. The second floor (`floorType` −52, unnamed, no ceiling) and the third (`floorType` 1,
    /// "Made-up Upstairs", its own interior wall width) hold one room each.
    public static func withTraps(_ rooms: [AtelierCore.Room]) -> SyntheticMagicPlanExport {
        var export = row(of: rooms)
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
            ], furniture: true)
        let closet = RoomSpec(
            type: "Closet", origin: Vec2(x: 6.12, z: 10), points: rectangle(2, 3), ceilingHeight: 2.4,
            items: [
                ItemSpec(
                    element: .door, symbolID: "doorhinged", wallIndex: 3, u: 0.8 / 3, width: 0.8, orientation: 3,
                    autoCreated: true)
            ])
        let laundry = RoomSpec(
            type: "Laundry Room", label: "Made-up Laundry", origin: Vec2(x: 10, z: 10), points: rectangle(3, 2.5),
            ceilingHeight: 2.0,
            items: [
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.3, width: 0.8, height: 1.95),
                ItemSpec(element: .window, symbolID: "windowhung", wallIndex: 2, u: 0.5, width: 1.0, height: 1.4),
            ])
        export.floors[0].floorName = "Made-up Floor"
        export.floors[0].ceilingHeight = 2.5
        export.floors[0].rooms += [hall, closet, laundry]
        export.floors[0].extraInstances = [
            InstanceSpec(id: "W-1-90", uid: "W-3-0", values: ["wallItemDistanceToFloor": "0.3"])
        ]
        let studio = RoomSpec(
            type: "Office", label: "Made-up Studio", origin: Vec2(x: 0, z: 0), points: rectangle(3.5, 3),
            items: [ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 1, u: 0.5, width: 0.8, height: 2.03)])
        let upstairs = RoomSpec(
            type: "Bedroom", label: "Made-up Bedroom", origin: Vec2(x: -7, z: 2), points: rectangle(4, 3.5),
            items: [
                ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.2, width: 0.8, orientation: 2),
                ItemSpec(element: .window, symbolID: "windowcasement", wallIndex: 2, u: 0.5, width: 1.2, sill: 0.8),
            ], furniture: true)
        export.floors.append(FloorSpec(floorType: -52, rooms: [studio]))
        export.floors.append(
            FloorSpec(
                floorType: 1, floorName: "Made-up Upstairs", ceilingHeight: 2.6, interiorWallWidth: 0.127,
                rooms: [upstairs]))
        return export
    }

    /// A fixture room as a MagicPlan room at `x` along the row: points clockwise on the page, starting at the outline's
    /// first vertex, so fixture wall `k` is the file's wall `n − 1 − k`, run the other way.
    private static func roomSpec(of room: AtelierCore.Room, at x: Double) -> RoomSpec {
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
                symbol = "doorhinged"
                defaults = (MagicPlanDefaults.doorHeight, MagicPlanDefaults.doorSill)
            }
            var orientation = 0
            if let swing = opening.swing, swing.style == .hinged {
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
    private var counter = 0
    private var text = ""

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
        text = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        line(
            0,
            "<plan name=\"Made-up House\" deviceName=\"Made-up Device\" mpVersion=\"2026.45.0\" "
                + "compatVersion=\"1\" interiorWallWidth=\"0.1200\" exteriorWallWidth=\"0.2500\" "
                + "id=\"made-up-plan\" uid=\"\(uid())\" type=\"0\" currentFloor=\"0\">")
        line(1, values([("date", "2026-12-05"), ("statistics.interiorWalls", "1")]))
        line(1, "<EmbeddedSymbols>")
        line(
            2,
            "<form><symbol id=\"made-up-form\">\(values([("ceilingHeight", "9.9000")]))</symbol>"
                + "<field name=\"made-up-field\"/><name>Made-up form</name></form>")
        line(1, "</EmbeddedSymbols>")
        for (index, floor) in floors.enumerated() {
            self.floor(floor, position: index + 1)
        }
        line(0, "</plan>")
        return text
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
                let instanceUID = uid() + (item.autoCreated ? ".auto" : "")
                line(
                    2,
                    "<symbolInstance id=\"\(id)\" uid=\"\(instanceUID)\" symbol=\"\(item.symbolID)\">"
                        + "\(values(pairs))</symbolInstance>")
            }
            instanceIDs.append(ids)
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
        line(
            2,
            "<furniture x=\"0.5000\" y=\"0.5000\" angle=\"0.0000\" width=\"0.4000\" depth=\"0.4000\" "
                + "height=\"0.8000\" symbolInstance=\"F-\(position)-0\" type=\"0\"/>")
        for (index, room) in floor.rooms.enumerated() {
            self.room(room, instanceIDs: instanceIDs[index], position: position)
        }
        line(1, "</floor>")
    }

    private mutating func room(_ room: SyntheticMagicPlanExport.RoomSpec, instanceIDs: [String], position: Int) {
        let roomUID = uid()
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
        if let ceiling = room.ceilingHeight { line(3, values([("ceilingHeight", number(ceiling))])) }
        for (index, item) in room.items.enumerated() {
            line(3, self.item(item, instanceID: instanceIDs[index]))
        }
        if room.furniture {
            line(
                3,
                "<furniture x=\"1.0000\" y=\"1.0000\" angle=\"0.0000\" width=\"0.9000\" depth=\"0.4000\" "
                    + "height=\"0.8000\" symbolInstance=\"F-\(position)-\(next())\" type=\"0\"/>")
        }
        // The repeated room MagicPlan keeps inside, with moved points, another label and ceiling, and an extra door.
        line(3, "<aggregationLastValidRoom \(attributes)>")
        line(4, "<label>Made-up Old Label</label>")
        for point in room.points {
            line(4, "<point interior_x=\"\(number(point.x + 0.3))\" interior_y=\"\(number(point.z + 0.3))\"/>")
        }
        line(4, values([("ceilingHeight", "3.3000")]))
        for (index, item) in room.items.enumerated() {
            line(4, self.item(item, instanceID: instanceIDs[index]))
        }
        line(
            4,
            self.item(
                SyntheticMagicPlanExport.ItemSpec(
                    element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.5, width: 0.7),
                instanceID: "W-\(position)-99"))
        line(3, "</aggregationLastValidRoom>")
        line(2, "</floorRoom>")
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
