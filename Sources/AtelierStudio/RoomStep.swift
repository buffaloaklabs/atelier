import AtelierCore
import Foundation

/// A change of the room itself as an undo step, which every open session of the room holds: its type (decision 291) or
/// what is built into it (decision 1911).
public struct RoomStep: Sendable, Equatable {
    public enum Change: Sendable, Equatable {
        case type(before: RoomType, after: RoomType)
        case builtIns(BuiltInStep)
    }

    /// Tells the step apart from another that made the same change.
    public let id: UUID
    public let change: Change
    /// The variant whose session changed the room's type, which an undo or redo elsewhere shows (decision 330); `nil` when
    /// unknown, and for a change of its built-ins, which every layout shows.
    public let variant: String?

    public init(id: UUID = UUID(), change: Change, variant: String? = nil) {
        self.id = id
        self.change = change
        self.variant = variant
    }

    var changesType: Bool {
        if case .type = change { true } else { false }
    }

    /// The Edit menu's name for it.
    var name: String {
        switch change {
        case .type: EditSession.roomTypeStepName
        case .builtIns(let step): step.name
        }
    }
}

/// What a session did to a room step, for the room's other sessions to take (`EditSession.adopt(_:)`).
public enum RoomEvent: Sendable, Equatable {
    /// The step was made or redone.
    case changed(RoomStep)
    /// The step was undone.
    case undone(RoomStep)
    /// The step was dropped as stale, writing nothing: the room's type is `now`.
    case dropped(RoomStep, now: RoomType)

    /// The step the event is about.
    public var step: RoomStep {
        switch self {
        case .changed(let step), .undone(let step), .dropped(let step, _): step
        }
    }
}
