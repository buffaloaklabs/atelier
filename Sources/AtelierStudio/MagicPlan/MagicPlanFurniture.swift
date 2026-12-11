import AtelierCore
import Foundation

/// The furniture of a MagicPlan `plan.xml`, each piece with its type, its stable ID, the floor and room it stands in, and
/// its size, or the reason it was left out (decision 571). Position and angle are not read: nothing places it.
///
/// The type is the element's `symbolId`, else the `symbol` of the floor-level instance its `symbolInstance` names. The
/// stable ID, which a second import matches (decision 575), is that instance's `uid`, else the element's own `uid`, else
/// the floor's `uid` and the instance's `id` together. A piece of furniture with no type, no ID, an ID another holds, or
/// a width or depth that is not a length up to `PieceForm.maximumMeters` is left out and listed as a problem.
public struct MagicPlanFurniture: Sendable, Equatable {
    /// Where a piece's ID was read, which the owner check counts.
    public enum IDSource: String, Sendable, CaseIterable {
        case instanceUID, elementUID, floorAndInstance
    }

    /// Where a piece's type was read, which the owner check counts.
    public enum TypeSource: String, Sendable, CaseIterable {
        case element, instance
    }

    public struct Item: Sendable, Equatable {
        public var furnitureID: String
        /// MagicPlan's symbol, as written.
        public var type: String
        /// The floor's name, as the room importer names it.
        public var floor: String
        /// The room's name, as the room importer names it; `nil` for furniture on the floor outside any room.
        public var room: String?
        public var width: Double
        public var depth: Double
        /// The file's height when it is a length up to `PieceForm.maximumMeters`.
        public var height: Double?
        public var idSource: IDSource
        public var typeSource: TypeSource
    }

    /// In file order: floor by floor, the floor's own furniture, then each room's.
    public var items: [Item]
    /// What was left out, and why: "Made-up Floor, Made-up Hall: furniture F-1-9: no type; left out."
    public var problems: [String]
    /// Each problem's kind of reason, in the same order: what the owner check prints, since a reason's text can quote
    /// the file (decision 583).
    public var reasons: [Reason]

    /// Why a piece of furniture was left out, without any of the file's text.
    public enum Reason: String, Sendable, CaseIterable {
        /// A width, depth or height the reader could not take as a number, or no width or depth in the file.
        case unreadableSize
        case noType
        case noStableID
        case longID
        /// A width or depth the reader took that is not a length above 0 and up to `PieceForm.maximumMeters`.
        case sizeOutOfRange
        case repeatedID
    }

    /// The furniture of the `plan.xml` in `data`.
    public static func read(planXML data: Data) throws(MagicPlanImportError) -> MagicPlanFurniture {
        let file: MagicPlanPlanFile
        do {
            file = try MagicPlanPlanFile(data: data)
        } catch {
            throw .notAPlan(error.description)
        }
        return read(file)
    }

    /// The furniture of the `plan.xml` at `url`, or in the folder at `url`.
    public static func read(at url: URL) throws(MagicPlanImportError) -> MagicPlanFurniture {
        try read(planXML: MagicPlanImporter.planData(at: url))
    }

    static func read(_ file: MagicPlanPlanFile) -> MagicPlanFurniture {
        var items: [Item] = []
        var problems: [String] = []
        var reasons: [Reason] = []
        var seen: Set<String> = []
        for floor in file.floors {
            let floorName = MagicPlanImporter.floorName(floor)
            let roomNames = MagicPlanImporter.roomNames(floor)
            var placed: [(furniture: MagicPlanPlanFile.Furniture, room: String?)] = floor.furniture.map { ($0, nil) }
            for (room, name) in zip(floor.rooms, roomNames) {
                placed += room.furniture.map { ($0, name) }
            }
            for (number, entry) in placed.enumerated() {
                let furniture = entry.furniture
                let place = "\(floorName), \(entry.room ?? "on the floor")"
                let name = "furniture \(furniture.instanceID.map { "\($0.prefix(40))" } ?? "#\(number + 1)")"
                func leaveOut(_ reason: String, _ kind: Reason) {
                    problems.append("\(place): \(name): \(reason); left out.")
                    reasons.append(kind)
                }
                if !furniture.problems.isEmpty {
                    leaveOut(furniture.problems.joined(separator: ", "), .unreadableSize)
                    continue
                }
                let instance = furniture.instanceID.flatMap { floor.instances[$0] }
                let type: String
                let typeSource: TypeSource
                if let symbol = nonEmpty(furniture.symbolID) {
                    (type, typeSource) = (symbol, .element)
                } else if let symbol = nonEmpty(instance?.symbol) {
                    (type, typeSource) = (symbol, .instance)
                } else {
                    leaveOut("no type", .noType)
                    continue
                }
                let furnitureID: String
                let idSource: IDSource
                if let uid = nonEmpty(instance?.uid) {
                    (furnitureID, idSource) = (uid, .instanceUID)
                } else if let uid = nonEmpty(furniture.uid) {
                    (furnitureID, idSource) = (uid, .elementUID)
                } else if let id = nonEmpty(furniture.instanceID), !floor.uid.isEmpty {
                    (furnitureID, idSource) = ("\(floor.uid)/\(id)", .floorAndInstance)
                } else {
                    leaveOut("no ID MagicPlan keeps, so a second import could not tell it apart", .noStableID)
                    continue
                }
                guard furnitureID.count <= Piece.MagicPlanOrigin.maximumIDLength else {
                    leaveOut("an ID longer than \(Piece.MagicPlanOrigin.maximumIDLength) characters", .longID)
                    continue
                }
                // Sizes first, so furniture left out for its size never claims its ID from a later one.
                // The reader lists a missing width or depth as a problem, handled above; this never skips silently.
                guard let width = furniture.width, let depth = furniture.depth else {
                    leaveOut("no width or depth", .unreadableSize)
                    continue
                }
                var lengthProblems: [String] = []
                for (label, value) in [("width", width), ("depth", depth)] where !isLength(value) {
                    lengthProblems.append("\(label) \(value) m is not a length above 0 and up to \(maximumWords)")
                }
                guard lengthProblems.isEmpty else {
                    leaveOut(lengthProblems.joined(separator: ", "), .sizeOutOfRange)
                    continue
                }
                guard seen.insert(furnitureID).inserted else {
                    leaveOut("the ID of furniture read before it", .repeatedID)
                    continue
                }
                items.append(
                    Item(
                        furnitureID: furnitureID, type: type, floor: floorName, room: entry.room, width: width,
                        depth: depth, height: furniture.height.flatMap { isLength($0) ? $0 : nil }, idSource: idSource,
                        typeSource: typeSource))
            }
        }
        return MagicPlanFurniture(items: items, problems: problems, reasons: reasons)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `PieceForm.maximumMeters` in words, "6 m", so the text follows the limit.
    static var maximumWords: String {
        "\(PieceForm.maximumMeters.formatted(.number.precision(.fractionLength(0...2)).locale(Locale(identifier: "en_US")))) m"
    }

    /// Finite, above zero and at most `PieceForm.maximumMeters`, so the piece sheet can edit it.
    static func isLength(_ value: Double) -> Bool {
        value.isFinite && value > 0 && value <= PieceForm.maximumMeters
    }
}
