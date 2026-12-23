import AtelierCore
import Foundation

/// MagicPlan's native plan file, `plan.xml`, read with `XMLParser`: what the importer needs and nothing else
/// (decision 353). Meters; one frame per floor, x right, y down the page (Atelier's x and z). The root's project and
/// device names are never read.
///
/// Only a `floorRoom`'s direct children are read: the file repeats each room inside its `aggregationLastValidRoom`. A
/// `<values>` belongs to the element it sits directly in, so the values of a point, a wire's symbol instance, the plan's
/// root or `EmbeddedSymbols` are never taken for a floor's or a room's. Unknown elements and attributes are ignored.
/// Of `EmbeddedSymbols`, only the list fields of the forms MagicPlan shows for a room are read, to find the floor type
/// (decision 1385), and of a room's values only its ceiling height and that field's are kept.
/// `<furniture>` is read only as a direct child of a `<floor>` or a `<floorRoom>`, for the furniture import (decision 571).
struct MagicPlanPlanFile: Sendable {
    struct Floor: Sendable, Equatable {
        var uid: String
        /// As written; not contiguous (−1, 0, −52, 1, 2 occurs), so only logged.
        var floorType: Int
        /// 1, 2, … in file order.
        var position: Int
        /// The `floorName` value of `symbolInstance id="floor"`, when set.
        var name: String?
        /// That symbol instance's `ceilingHeight` value, when set.
        var ceilingHeight: Double?
        /// That symbol instance's `interiorWallWidth` value, when set: the floor's own interior wall width.
        var interiorWallWidth: Double?
        var rooms: [Room]
        /// Each floor-level `<symbolInstance>`'s own `<values>`, keyed by its `id` (such as `W-1-0`), which is what a
        /// wall item's `symbolInstance` attribute names; never by its `uid`.
        var symbolValues: [String: [String: String]]
        /// The floor's ceiling height, present but not a length (decision 369).
        var ceilingProblem: String?
        /// The `<furniture>` directly in the floor, outside any room, in file order (decision 571).
        var furniture: [Furniture] = []
        /// Each floor-level `<symbolInstance>`'s `symbol` and `uid`, keyed by its `id` (decision 571).
        var instances: [String: Instance] = [:]
    }

    /// A floor-level `<symbolInstance>`'s attributes the furniture import reads.
    struct Instance: Sendable, Equatable {
        var symbol: String?
        var uid: String?
    }

    /// A `<furniture>`: what the furniture import reads of it (decision 571), and its position and angle, which only a
    /// fixed object's proposal reads (decisions 1045 and 1372).
    struct Furniture: Sendable, Equatable {
        /// `symbolId`, when the element carries one.
        var symbolID: String?
        /// The `symbolInstance` attribute: the `id` of a floor-level instance.
        var instanceID: String?
        /// The element's own `uid`, when it carries one.
        var uid: String?
        var width: Double?
        var depth: Double?
        /// `nil` when missing or not a finite number; the height is unconfirmed either way (decision 576).
        var height: Double?
        /// A width or depth missing or not a finite number.
        var problems: [String] = []
        /// `x` and `y`: its center, from the room's origin in the room's own axes for a room's furniture
        /// (`FurnitureFrame`), in the floor's frame for the floor's own; `nil` when missing or not finite. An
        /// interpretation, unconfirmed on a real file (decisions 1045 and 1372).
        var position: Vec2? = nil
        /// `angle`, read as radians like a room's `rotation`; `nil` when missing or not finite.
        var angle: Double? = nil
        /// Every attribute's name as written, sorted, for the owner's check alone (decision 1373).
        var attributeNames: [String] = []
    }

    struct Room: Sendable, Equatable {
        var uid: String
        /// MagicPlan's room type, such as "Children Bedroom".
        var type: String
        var label: String?
        /// `floorRoom@x`, `@y`.
        var origin: Vec2
        /// Radians as written. Never applied to the points, which are already in floor axes; only a fixed object's
        /// position and angle are turned by it (`FurnitureFrame`).
        var rotation: Double
        /// `interior_x`, `interior_y`, room-relative, in file order.
        var points: [Vec2]
        /// `values/value key="ceilingHeight"`.
        var ceilingHeight: Double?
        /// The `<door>`, `<window>` and `<wideOpening>` direct children, in file order.
        var items: [WallItem]
        /// What could not be read: a number missing, not a number or not finite, a wall index that is not one. An
        /// item that cannot be read is left out and named here (decision 365).
        var problems: [String] = []
        /// The room's ceiling height, present but not a length (decision 369).
        var ceilingProblem: String?
        /// The `<furniture>` direct children, in file order (decision 571).
        var furniture: [Furniture] = []
        /// The room's choice in MagicPlan's floor type list, in the list's words (decision 1385); `nil` when it has
        /// none. Not the floor's `floorType`, which is the building level.
        var floorTypeWord: String?
    }

    struct WallItem: Sendable, Equatable {
        enum Element: String, Sendable, Equatable { case door, window, wideOpening }
        var element: Element
        /// `symbolId`; a `<wideOpening>` carries "dooropening".
        var symbolID: String
        /// The `symbolInstance` attribute: the `id` of the floor-level instance holding its edited values.
        var symbolInstanceID: String?
        /// `point`: the wall from vertex `wallIndex` to the next, in file order.
        var wallIndex: Int
        /// The center along the wall, 0…1.
        var u: Double
        var width: Double
        var orientation: Int
        var autoCreated: Bool
        /// Seconds since 1970, with a fraction.
        var timestamp: Double?
        /// The keys of its instance's `<values>`, sorted, for the owner's check alone (decision 1373).
        var valueKeys: [String] = []
    }

    var mpVersion: String
    var interiorWallWidth: Double
    var exteriorWallWidth: Double
    var floors: [Floor]
    /// Plan-wide values that could not be read.
    var problems: [String]
    /// The list the rooms' floor types are chosen from (decision 1385); `nil` when the plan has none.
    var floorTypeField: MagicPlanFloorTypes.Field?

    init(data: Data) throws(MagicPlanPlanFileError) {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.shouldResolveExternalEntities = false
        let parsed = parser.parse()
        if let error = reader.error { throw error }
        guard reader.sawPlan else { throw .notAPlan }
        guard parsed else {
            throw .malformed(
                element: "plan", reason: parser.parserError.map { String(describing: $0) } ?? "not well-formed XML")
        }
        guard !reader.floors.isEmpty else { throw .notAPlan }
        mpVersion = reader.mpVersion
        interiorWallWidth = reader.interiorWallWidth
        exteriorWallWidth = reader.exteriorWallWidth
        floors = reader.floors
        problems = reader.problems
        // The forms may stand before the floors or after them.
        floorTypeField = MagicPlanFloorTypes.field(among: reader.roomFields)
        if let field = floorTypeField {
            let words = field.words
            for (floor, room, values) in reader.roomValues {
                floors[floor].rooms[room].floorTypeWord = MagicPlanFloorTypes.word(for: values[field.id], among: words)
            }
        }
    }
}

extension MagicPlanPlanFile {
    /// `text` as a finite number; `nil` for anything else, including "nan" and "inf", which `Double` accepts.
    static func finite(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
    }
}

enum MagicPlanPlanFileError: Error, Equatable, CustomStringConvertible {
    /// The root is not `<plan>`, or it holds no `<floor>`.
    case notAPlan
    case malformed(element: String, reason: String)

    var description: String {
        switch self {
        case .notAPlan:
            "The file is not a MagicPlan plan.xml: its root is not <plan> with at least one <floor>."
        case .malformed(let element, let reason):
            "The MagicPlan plan.xml is malformed at <\(element)>: \(reason)"
        }
    }
}

/// Heights and sills MagicPlan uses for an opening never edited, and the ceiling it uses when neither the room nor its
/// floor sets one (decision 353). They are what MagicPlan's own resolved values give for every opening `plan.xml`
/// leaves without a value, on both projects examined. A window's value, or a ceiling, taken from here is imported as
/// unconfirmed (decision 356).
enum MagicPlanDefaults {
    /// Door, glass, pocket, double and French doors, and `dooropening`: 2.04 m from the floor.
    static let doorHeight = 2.04
    static let doorSill = 0.0
    /// Every window family: 1.2 m tall, 1.0 m above the floor.
    static let windowHeight = 1.2
    static let windowSill = 1.0
    static let ceilingHeight = 2.44
}

/// The `XMLParser` delegate behind `MagicPlanPlanFile`, which keeps the path of open elements and reads only the
/// elements the reading rules name.
private final class Reader: NSObject, XMLParserDelegate {
    var sawPlan = false
    var mpVersion = ""
    var interiorWallWidth = 0.0
    var exteriorWallWidth = 0.0
    var floors: [MagicPlanPlanFile.Floor] = []
    var problems: [String] = []
    var error: MagicPlanPlanFileError?
    /// The list fields of the forms with a `<symbol id="room"/>`, in file order.
    var roomFields: [MagicPlanFloorTypes.Field] = []
    /// The values of each room that has any, by the room's place in `floors`.
    var roomValues: [(floor: Int, room: Int, values: [String: String])] = []

    private var path: [String] = []
    private var instanceID: String?
    private var valueKey: String?
    private var text = ""
    private var room: MagicPlanPlanFile.Room?
    private var collectingLabel = false
    private var collectingName = false
    private var nameIsEnglish = false
    private var values: [String: String] = [:]
    private var formFields: [MagicPlanFloorTypes.Field] = []
    private var formIsForRooms = false
    private var field: MagicPlanFloorTypes.Field?

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String] = [:]
    ) {
        guard error == nil else { return }
        if path.isEmpty {
            guard name == "plan" else {
                error = .notAPlan
                parser.abortParsing()
                return
            }
            sawPlan = true
            mpVersion = attributes["mpVersion"] ?? ""
            interiorWallWidth = attributes["interiorWallWidth"].flatMap(MagicPlanPlanFile.finite).flatMap(positive) ?? 0
            exteriorWallWidth = attributes["exteriorWallWidth"].flatMap(MagicPlanPlanFile.finite).flatMap(positive) ?? 0
            // A wall width past a meter is not a wall; it would let an opening reach every parallel edge.
            if interiorWallWidth > 1 { interiorWallWidth = 0 }
            if exteriorWallWidth > 1 { exteriorWallWidth = 0 }
            for key in ["interiorWallWidth", "exteriorWallWidth"] where attributes[key] != nil {
                let width = key == "interiorWallWidth" ? interiorWallWidth : exteriorWallWidth
                if width == 0 { problems.append("\(key) is not a wall's width; shared openings reach 0.05 m") }
            }
        }
        path.append(name)
        switch path {
        case ["plan", "floor"]:
            floors.append(
                MagicPlanPlanFile.Floor(
                    uid: attributes["uid"] ?? "", floorType: attributes["floorType"].flatMap(Int.init) ?? 0,
                    position: floors.count + 1, name: nil, ceilingHeight: nil, interiorWallWidth: nil, rooms: [],
                    symbolValues: [:]))
        case ["plan", "floor", "symbolInstance"]:
            instanceID = attributes["id"]
            if let id = attributes["id"], !floors.isEmpty {
                floors[floors.count - 1].instances[id] = MagicPlanPlanFile.Instance(
                    symbol: attributes["symbol"], uid: attributes["uid"])
            }
        case ["plan", "floor", "furniture"]:
            if !floors.isEmpty { floors[floors.count - 1].furniture.append(furniture(attributes)) }
        case ["plan", "floor", "floorRoom", "furniture"]:
            room?.furniture.append(furniture(attributes))
        case ["plan", "floor", "symbolInstance", "values", "value"],
            ["plan", "floor", "floorRoom", "values", "value"]:
            valueKey = attributes["key"]
            text = ""
        case ["plan", "EmbeddedSymbols", "form"]:
            formFields = []
            formIsForRooms = false
        case ["plan", "EmbeddedSymbols", "form", "symbol"]:
            if attributes["id"] == "room" { formIsForRooms = true }
        case ["plan", "EmbeddedSymbols", "form", "field"]:
            if attributes["type"] == "list", let id = attributes["id"] { field = MagicPlanFloorTypes.Field(id: id) }
        case ["plan", "EmbeddedSymbols", "form", "field", "option"]:
            field?.options.append(MagicPlanFloorTypes.Field.Option(value: attributes["value"] ?? ""))
        case ["plan", "EmbeddedSymbols", "form", "field", "name"],
            ["plan", "EmbeddedSymbols", "form", "field", "option", "name"]:
            collectingName = field != nil
            nameIsEnglish = attributes["language"] == "en"
            text = ""
        case ["plan", "floor", "floorRoom"]:
            values = [:]
            var problems: [String] = []
            let x = number(attributes, "x", in: "floorRoom", problems: &problems) ?? 0
            let y = number(attributes, "y", in: "floorRoom", problems: &problems) ?? 0
            room = MagicPlanPlanFile.Room(
                uid: attributes["uid"] ?? "", type: attributes["type"] ?? "", origin: Vec2(x: x, z: y),
                rotation: attributes["rotation"].flatMap(MagicPlanPlanFile.finite) ?? 0, points: [],
                ceilingHeight: nil, items: [], problems: problems)
        case ["plan", "floor", "floorRoom", "label"]:
            collectingLabel = true
            text = ""
        case ["plan", "floor", "floorRoom", "point"]:
            var problems: [String] = []
            let x = number(attributes, "interior_x", in: "point", problems: &problems)
            let z = number(attributes, "interior_y", in: "point", problems: &problems)
            if let x, let z {
                room?.points.append(Vec2(x: x, z: z))
            } else {
                // A point that cannot be read leaves the outline unusable; the room says why.
                let number = (room?.points.count ?? 0) + 1
                room?.problems += problems.map { "point \(number): \($0)" }
                room?.problems.append("The room's outline is missing a point, so it cannot be used.")
            }
        case ["plan", "floor", "floorRoom", "door"], ["plan", "floor", "floorRoom", "window"],
            ["plan", "floor", "floorRoom", "wideOpening"]:
            let element = MagicPlanPlanFile.WallItem.Element(rawValue: name)!
            let symbol = attributes["symbolId"] ?? (element == .wideOpening ? "dooropening" : "")
            var problems: [String] = []
            let wallIndex = index(attributes, "point", in: name, problems: &problems)
            let u = number(attributes, "u", in: name, problems: &problems)
            let width = number(attributes, "width", in: name, problems: &problems)
            guard let wallIndex, let u, let width else {
                room?.problems += problems.map { "\(name) \(symbol): \($0); left out" }
                break
            }
            room?.items.append(
                MagicPlanPlanFile.WallItem(
                    element: element, symbolID: symbol, symbolInstanceID: attributes["symbolInstance"],
                    wallIndex: wallIndex, u: u, width: width,
                    orientation: attributes["orientation"].flatMap(Int.init) ?? 0,
                    autoCreated: attributes["autoCreated"] == "1",
                    timestamp: attributes["timestamp"].flatMap(MagicPlanPlanFile.finite)))
        default:
            break
        }
    }

    /// The `<name>` just read or `current`: of a name in several languages the English one counts, as the floor type
    /// table's words are English, else the first; a blank one never does.
    private func betterName(than current: String?) -> String? {
        guard MagicPlanFloorTypes.oneLine(text) != nil else { return current }
        return nameIsEnglish ? text : current ?? text
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if valueKey != nil || collectingLabel || collectingName { text += string }
    }

    func parser(
        _ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?
    ) {
        guard error == nil else { return }
        switch path {
        case ["plan", "floor", "symbolInstance", "values", "value"]:
            if let key = valueKey, let id = instanceID, !floors.isEmpty {
                floors[floors.count - 1].symbolValues[id, default: [:]][key] = text
                if id == "floor" {
                    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    switch key {
                    case "floorName" where !value.isEmpty: floors[floors.count - 1].name = value
                    case "ceilingHeight":
                        floors[floors.count - 1].ceilingHeight = Double(value).flatMap(positive)
                        if floors[floors.count - 1].ceilingHeight == nil {
                            floors[floors.count - 1].ceilingProblem =
                                "The floor's ceiling height \"\(value.prefix(40))\" is not a length."
                        }
                    case "interiorWallWidth":
                        floors[floors.count - 1].interiorWallWidth = Double(value).flatMap(positive)
                    default: break
                    }
                }
            }
            valueKey = nil
        case ["plan", "floor", "floorRoom", "values", "value"]:
            if let valueKey { values[valueKey] = text }
            if valueKey == "ceilingHeight" {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                room?.ceilingHeight = Double(value).flatMap(positive)
                if room?.ceilingHeight == nil {
                    room?.ceilingProblem = "The room's ceiling height \"\(value.prefix(40))\" is not a length."
                }
            }
            valueKey = nil
        case ["plan", "floor", "symbolInstance"]:
            instanceID = nil
        case ["plan", "floor", "floorRoom", "label"]:
            let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
            room?.label = label.isEmpty ? nil : label
            collectingLabel = false
        case ["plan", "floor", "floorRoom"]:
            if let room, !floors.isEmpty {
                floors[floors.count - 1].rooms.append(room)
                if !values.isEmpty {
                    roomValues.append((floors.count - 1, floors[floors.count - 1].rooms.count - 1, values))
                }
            }
            room = nil
        case ["plan", "EmbeddedSymbols", "form", "field", "name"]:
            let name = betterName(than: field?.name)
            field?.name = name
            collectingName = false
        case ["plan", "EmbeddedSymbols", "form", "field", "option", "name"]:
            if let last = field?.options.indices.last {
                let name = betterName(than: field?.options[last].name)
                field?.options[last].name = name
            }
            collectingName = false
        case ["plan", "EmbeddedSymbols", "form", "field"]:
            if let field { formFields.append(field) }
            field = nil
        case ["plan", "EmbeddedSymbols", "form"]:
            if formIsForRooms { roomFields += formFields }
        case ["plan", "floor"]:
            // Once every instance of the floor is read, wherever it stands.
            guard let floor = floors.indices.last else { break }
            for room in floors[floor].rooms.indices {
                for item in floors[floor].rooms[room].items.indices {
                    let id = floors[floor].rooms[room].items[item].symbolInstanceID
                    floors[floor].rooms[room].items[item].valueKeys =
                        id.flatMap { floors[floor].symbolValues[$0]?.keys.sorted() } ?? []
                }
            }
        default:
            break
        }
        path.removeLast()
    }

    /// A finite number, or `nil` with a problem: missing, not a number, or not finite ("nan", "inf").
    private func number(_ attributes: [String: String], _ key: String, in element: String, problems: inout [String])
        -> Double?
    {
        guard let text = attributes[key] else {
            problems.append("no \(key)")
            return nil
        }
        guard let value = MagicPlanPlanFile.finite(text) else {
            problems.append("\(key) \"\(text.prefix(40))\" is not a finite number")
            return nil
        }
        return value
    }

    /// A `<furniture>`'s attributes: its width and depth as finite numbers or a problem, its height when finite.
    private func furniture(_ attributes: [String: String]) -> MagicPlanPlanFile.Furniture {
        var problems: [String] = []
        let width = number(attributes, "width", in: "furniture", problems: &problems)
        let depth = number(attributes, "depth", in: "furniture", problems: &problems)
        let x = attributes["x"].flatMap(MagicPlanPlanFile.finite)
        let y = attributes["y"].flatMap(MagicPlanPlanFile.finite)
        let position = x.flatMap { x in y.map { Vec2(x: x, z: $0) } }
        return MagicPlanPlanFile.Furniture(
            symbolID: attributes["symbolId"], instanceID: attributes["symbolInstance"], uid: attributes["uid"],
            width: width, depth: depth, height: attributes["height"].flatMap(MagicPlanPlanFile.finite),
            problems: problems, position: position, angle: attributes["angle"].flatMap(MagicPlanPlanFile.finite),
            attributeNames: attributes.keys.sorted())
    }

    /// A non-negative whole number that fits an `Int`, or `nil` with a problem.
    private func index(_ attributes: [String: String], _ key: String, in element: String, problems: inout [String])
        -> Int?
    {
        guard let text = attributes[key] else {
            problems.append("no \(key)")
            return nil
        }
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), value >= 0 else {
            problems.append("\(key) \"\(text.prefix(40))\" is not a wall index")
            return nil
        }
        return value
    }

    private func positive(_ value: Double) -> Double? {
        value.isFinite && value > 0 ? value : nil
    }
}
