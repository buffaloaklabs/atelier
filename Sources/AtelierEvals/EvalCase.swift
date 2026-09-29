import AtelierCore
import AtelierDesigner
import Foundation

/// One eval case: a fixture room, a brief, the soft score a layout must reach, and the soft rules that must judge it
/// (spec section 9).
public struct EvalCase: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// `<room>--<slug>`, the same as the file's name without `.case.json`.
    public var id: String
    /// The fixture room's name, such as `living-rect`.
    public var room: String
    public var brief: DesignBrief
    public var minimumSoftScore: Double
    /// Soft rules that must have an applicable finding: the rules that judge how the pieces the brief asks for relate,
    /// such as `tvViewingDistance` for a sofa and a TV. A rule that judges a relation applies only when the layout
    /// declares it (by zone, or by standing in a set relation), so without this list a layout that declares fewer
    /// relations is judged by fewer rules and can score higher. Each case's list is a subset of the rules that apply to
    /// its reference layout, chosen from the brief's required kinds and zones; `EvalReferenceTests` keeps the two in
    /// step. A case file written without the list expects none.
    public var expectedRules: [RuleID]
    /// Focal points the brief asks for: for each, some zone of that purpose with an item in it must name that focal
    /// point, such as a conversation zone arranged around the fireplace. A case file written without the list requires
    /// none.
    public var requiredFocalPoints: [RequiredFocalPoint]

    public init(
        schemaVersion: Int = EvalCase.currentSchemaVersion,
        id: String,
        room: String,
        brief: DesignBrief,
        minimumSoftScore: Double,
        expectedRules: [RuleID] = [],
        requiredFocalPoints: [RequiredFocalPoint] = []
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.room = room
        self.brief = brief
        self.minimumSoftScore = minimumSoftScore
        self.expectedRules = expectedRules
        self.requiredFocalPoints = requiredFocalPoints
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decode(Int.self, forKey: .schemaVersion),
            id: try container.decode(String.self, forKey: .id),
            room: try container.decode(String.self, forKey: .room),
            brief: try container.decode(DesignBrief.self, forKey: .brief),
            minimumSoftScore: try container.decode(Double.self, forKey: .minimumSoftScore),
            expectedRules: try container.decodeIfPresent([RuleID].self, forKey: .expectedRules) ?? [],
            requiredFocalPoints: try container.decodeIfPresent(
                [RequiredFocalPoint].self, forKey: .requiredFocalPoints) ?? [])
    }

    /// The room's type. `EvalSuite.load` checks that it matches the fixture room's.
    public var roomType: RoomType {
        brief.roomType
    }
}

/// A focal point a case requires of a zone: some zone of `purpose` must name `focalPoint`.
public struct RequiredFocalPoint: Codable, Sendable, Equatable {
    public var purpose: ZonePurpose
    public var focalPoint: FocalPoint

    public init(purpose: ZonePurpose, focalPoint: FocalPoint) {
        self.purpose = purpose
        self.focalPoint = focalPoint
    }

    /// Such as "a conversation zone facing feature fireplace-1".
    public var description: String {
        let target =
            switch focalPoint {
            case .item(let id): "item \(id)"
            case .opening(let id): "opening \(id)"
            case .feature(let id): "feature \(id)"
            case .wallPoint(let wallID, let offset): "\(wallID) at \(String(format: "%.2f", offset)) m"
            }
        return "a \(purpose.rawValue) zone facing \(target)"
    }
}
