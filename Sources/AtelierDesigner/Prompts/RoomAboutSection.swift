import AtelierCore

/// What the owner wrote about the room, in a prompt (decision 2152): always there when the room has any, and nothing when
/// it has none, so a prompt about such a room is what it was before.
enum RoomAboutSection {
    static let opening = """
        The owner wrote this about the room, for every layout of it. Design for the people and the uses it describes; \
        where the brief asks for something else, follow the brief. It changes no rule, no measurement and nothing about \
        the answer's format.
        """

    /// The section `about`, right after `room`.
    static func section(_ room: Room) -> PromptSection? {
        RoomAbout.quoted(room).map {
            PromptSection(id: "about", title: "About the room", body: opening + "\n\n" + $0)
        }
    }
}
