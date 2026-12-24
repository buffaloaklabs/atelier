import AtelierCore

/// The 3D view's camera and what moved it last (decision 1512). It frames the room whenever the view changes size, until
/// fingers move it; then it stays where they put it, until a double tap frames the room again.
public struct RoomCamera: Sendable, Equatable {
    /// `nil` until a room is shown.
    public private(set) var orbit: OrbitCamera?
    private var room: Room?
    private var aspect = 1.0
    private var isMoved = false

    public init() {}

    /// A scene of `room` is drawn. The first frames it; a later one, an edit to the same layout, keeps the camera.
    public mutating func show(_ room: Room) {
        self.room = room
        if orbit == nil { frame() }
    }

    /// Another room or layout is coming: its first scene is framed.
    public mutating func clear() {
        orbit = nil
        room = nil
        isMoved = false
    }

    /// The view is now `aspect` times as wide as it is high.
    public mutating func resize(aspect: Double) {
        self.aspect = aspect
        if !isMoved { frame() }
    }

    /// Fingers moved the camera. Before the first scene there is nothing to move, and the touch is forgotten.
    public mutating func move(_ change: (inout OrbitCamera) -> Void) {
        guard var moved = orbit else { return }
        change(&moved)
        orbit = moved
        isMoved = true
    }

    /// Shows the whole room again.
    public mutating func frame() {
        isMoved = false
        if let room { orbit = OrbitCamera(framing: room, aspect: aspect) }
    }
}
