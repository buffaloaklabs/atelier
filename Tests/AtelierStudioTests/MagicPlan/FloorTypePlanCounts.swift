import AtelierCore
import Foundation

@testable import AtelierStudio

/// How many rooms of a plan have each of MagicPlan's floor types (decision 1386). An option outside MagicPlan's five
/// words is the owner's own, so it is counted as "another option" and its words are kept nowhere.
struct FloorTypePlanCounts: Equatable {
    static let anotherOption = "another option"

    var rooms = 0
    var none = 0
    /// By the table's word, or `anotherOption`.
    var byOption: [String: Int] = [:]
    /// How the plan's list was found: by its name, as the only list, or not at all.
    var list: String

    init(planXML: Data) throws {
        let file = try MagicPlanPlanFile(data: planXML)
        list = file.floorTypeField.map { $0.isNamedFloorType ? "named Floor Type" : "the only list" } ?? "not found"
        for room in file.floors.flatMap(\.rooms) {
            rooms += 1
            guard let word = room.floorTypeWord?.lowercased() else {
                none += 1
                continue
            }
            byOption[MagicPlanFloorTypes.table[word] == nil ? Self.anotherOption : word, default: 0] += 1
        }
    }

    var lines: [String] {
        ["rooms: \(rooms); the floor type's list: \(list)"]
            + byOption.sorted { $0.key < $1.key }.map { "  \($0.key) × \($0.value)" } + ["  no floor type × \(none)"]
    }
}
