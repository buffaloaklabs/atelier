import AtelierCore
import AtelierStudio

/// What VoiceOver says of a room's plan and its 3D view, neither of which it can read (decision 1513), in the words the
/// Mac's 3D view uses too (decision 1710).
extension OpenRoom {
    public var spokenSummary: String { SpokenText.summary(room: room, layout: layout) }
}
