import AtelierCore
import Foundation

/// MagicPlan's native plan file, `plan.xml`, read with `XMLParser`: what the importer needs and nothing else
/// (decision 353). Meters; one frame per floor, x right, y down the page (Atelier's x and z). The root's project and
/// device names are never read.
///
/// Only a `floorRoom`'s direct children are read: the file repeats each room inside its `aggregationLastValidRoom`. A
/// `<values>` belongs to the element it sits directly in, so the values of a point, a wire's symbol instance, the plan's
/// root or `EmbeddedSymbols` are never taken for a floor's or a room's. Unknown elements and attributes are ignored.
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
    }

    struct Room: Sendable, Equatable {
        var uid: String
        /// MagicPlan's room type, such as "Children Bedroom".
        var type: String
        var label: String?
        /// `floorRoom@x`, `@y`.
        var origin: Vec2
        /// Radians as written; read, never applied: the points are already in floor axes.
        var rotation: Double
        /// `interior_x`, `interior_y`, room-relative, in file order.
        var points: [Vec2]
        /// `values/value key="ceilingHeight"`.
        var ceilingHeight: Double?
        /// The `<door>`, `<window>` and `<wideOpening>` direct children, in file order.
        var items: [WallItem]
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
    }

    var mpVersion: String
    var interiorWallWidth: Double
    var exteriorWallWidth: Double
    var floors: [Floor]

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
    var error: MagicPlanPlanFileError?

    private var path: [String] = []
    private var instanceID: String?
    private var valueKey: String?
    private var text = ""
    private var room: MagicPlanPlanFile.Room?
    private var collectingLabel = false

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
            interiorWallWidth = attributes["interiorWallWidth"].flatMap(Double.init) ?? 0
            exteriorWallWidth = attributes["exteriorWallWidth"].flatMap(Double.init) ?? 0
        }
        path.append(name)
        do throws(MagicPlanPlanFileError) {
            switch path {
            case ["plan", "floor"]:
                floors.append(
                    MagicPlanPlanFile.Floor(
                        uid: attributes["uid"] ?? "", floorType: attributes["floorType"].flatMap(Int.init) ?? 0,
                        position: floors.count + 1, name: nil, ceilingHeight: nil, interiorWallWidth: nil, rooms: [],
                        symbolValues: [:]))
            case ["plan", "floor", "symbolInstance"]:
                instanceID = attributes["id"]
            case ["plan", "floor", "symbolInstance", "values", "value"],
                ["plan", "floor", "floorRoom", "values", "value"]:
                valueKey = attributes["key"]
                text = ""
            case ["plan", "floor", "floorRoom"]:
                room = MagicPlanPlanFile.Room(
                    uid: attributes["uid"] ?? "", type: attributes["type"] ?? "",
                    origin: Vec2(
                        x: try number(attributes, "x", in: "floorRoom"), z: try number(attributes, "y", in: "floorRoom")
                    ),
                    rotation: attributes["rotation"].flatMap(Double.init) ?? 0, points: [], ceilingHeight: nil,
                    items: [])
            case ["plan", "floor", "floorRoom", "label"]:
                collectingLabel = true
                text = ""
            case ["plan", "floor", "floorRoom", "point"]:
                room?.points.append(
                    Vec2(
                        x: try number(attributes, "interior_x", in: "point"),
                        z: try number(attributes, "interior_y", in: "point")))
            case ["plan", "floor", "floorRoom", "door"], ["plan", "floor", "floorRoom", "window"],
                ["plan", "floor", "floorRoom", "wideOpening"]:
                let element = MagicPlanPlanFile.WallItem.Element(rawValue: name)!
                let wallIndex = try number(attributes, "point", in: name)
                room?.items.append(
                    MagicPlanPlanFile.WallItem(
                        element: element,
                        symbolID: attributes["symbolId"] ?? (element == .wideOpening ? "dooropening" : ""),
                        symbolInstanceID: attributes["symbolInstance"], wallIndex: Int(wallIndex),
                        u: try number(attributes, "u", in: name), width: try number(attributes, "width", in: name),
                        orientation: attributes["orientation"].flatMap(Int.init) ?? 0,
                        autoCreated: attributes["autoCreated"] == "1",
                        timestamp: attributes["timestamp"].flatMap(Double.init)))
            default:
                break
            }
        } catch {
            self.error = error
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if valueKey != nil || collectingLabel { text += string }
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
                    case "ceilingHeight": floors[floors.count - 1].ceilingHeight = Double(value).flatMap(positive)
                    case "interiorWallWidth":
                        floors[floors.count - 1].interiorWallWidth = Double(value).flatMap(positive)
                    default: break
                    }
                }
            }
            valueKey = nil
        case ["plan", "floor", "floorRoom", "values", "value"]:
            if valueKey == "ceilingHeight" {
                room?.ceilingHeight = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap(positive)
            }
            valueKey = nil
        case ["plan", "floor", "symbolInstance"]:
            instanceID = nil
        case ["plan", "floor", "floorRoom", "label"]:
            let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
            room?.label = label.isEmpty ? nil : label
            collectingLabel = false
        case ["plan", "floor", "floorRoom"]:
            if let room, !floors.isEmpty { floors[floors.count - 1].rooms.append(room) }
            room = nil
        default:
            break
        }
        path.removeLast()
    }

    private func number(_ attributes: [String: String], _ key: String, in element: String)
        throws(MagicPlanPlanFileError) -> Double
    {
        guard let text = attributes[key] else { throw .malformed(element: element, reason: "no \(key)") }
        guard let value = Double(text), value.isFinite else {
            throw .malformed(element: element, reason: "\(key) is not a number")
        }
        return value
    }

    private func positive(_ value: Double) -> Double? {
        value.isFinite && value > 0 ? value : nil
    }
}
