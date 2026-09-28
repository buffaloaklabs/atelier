import AtelierCore
import AtelierDesigner
import Foundation

/// One eval case: a fixture room, a brief, and the soft score a layout must reach (spec section 9).
public struct EvalCase: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// `<room>--<slug>`, the same as the file's name without `.case.json`.
    public var id: String
    /// The fixture room's name, such as `living-rect`.
    public var room: String
    public var brief: DesignBrief
    public var minimumSoftScore: Double

    public init(
        schemaVersion: Int = EvalCase.currentSchemaVersion,
        id: String,
        room: String,
        brief: DesignBrief,
        minimumSoftScore: Double
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.room = room
        self.brief = brief
        self.minimumSoftScore = minimumSoftScore
    }

    /// The room's type. `EvalSuite.load` checks that it matches the fixture room's.
    public var roomType: RoomType {
        brief.roomType
    }
}
