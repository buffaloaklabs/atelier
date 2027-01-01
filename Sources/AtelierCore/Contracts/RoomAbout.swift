import Foundation

/// What the owner wrote about a room (`Room.about`, decision 2152): who uses it, how, and what they need of it. Every
/// prompt about the room quotes it; no rule, score, solver, repair or plan reads it.
public enum RoomAbout {
    /// The most characters kept. The coordinator's, changeable.
    public static let maximumLength = 1000

    /// `text` as it is stored: trimmed, its line breaks newlines, its other control characters dropped; `nil` when
    /// nothing is left.
    public static func tidied(_ text: String?) -> String? {
        guard let text else { return nil }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        }
        let tidied = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return tidied.isEmpty ? nil : tidied
    }

    /// What is written about `room` as a prompt quotes it, a "> " line for each of its lines, so none can start a
    /// section of its own; `nil` when nothing is.
    public static func quoted(_ room: Room) -> String? {
        let lines = (room.about ?? "").split(whereSeparator: \.isNewline)
            .map { QuotedName.clean(String($0), maximumLength: maximumLength, dropping: []) }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.map { "> \($0)" }.joined(separator: "\n")
    }
}
