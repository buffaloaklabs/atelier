import Foundation

/// One opening's covering (decision 881): on a `Room`, what is there; on a `Layout`, what the variant proposes instead
/// (decision 882). The opening is a window, or a door or closet door with `glazed` true.
public struct OpeningCovering: Codable, Sendable, Equatable {
    public var openingID: String
    public var covering: WindowCovering

    public init(openingID: String, covering: WindowCovering) {
        self.openingID = openingID
        self.covering = covering
    }

    /// What covers each opening, the one reader every export and view uses (decision 882): one entry per opening that
    /// has a covering, in opening order, the layout's proposal for it, else the room's. An opening without an entry is
    /// drawn bare; a `none` entry is kept, and draws nothing.
    public static func effective(room: Room, layout: Layout?) -> [OpeningCovering] {
        room.openings.compactMap { opening in
            layout?.proposedCoverings?.first { $0.openingID == opening.id }
                ?? room.coverings?.first { $0.openingID == opening.id }
        }
    }
}

extension [OpeningCovering] {
    /// `nil` when empty, else these coverings: how an answer or an edit stores them.
    var nonEmpty: [OpeningCovering]? { isEmpty ? nil : self }

    /// These coverings in the order of `openings`, entries naming none of them left out.
    func sorted(by openings: [Opening]) -> [OpeningCovering] {
        openings.compactMap { opening in first { $0.openingID == opening.id } }
    }

    /// Problems with these coverings against `openings`, each with its JSON Pointer path under `path`: nothing in it,
    /// an entry naming no opening, or one that cannot take a covering (a passage, or a door without glass), an opening
    /// listed twice, entries out of opening order, `onDoor` on a window, and each covering's own problems.
    func check(at path: String, openings: [Opening], into issues: inout IssueList) {
        if isEmpty { issues.add(path, "is empty; leave it out instead") }
        let order = Dictionary(openings.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var lastIndex = -1
        var inOrder = true
        for (index, entry) in enumerated() {
            let entryPath = "\(path)/\(index)"
            if let openingIndex = order[entry.openingID] {
                let opening = openings[openingIndex]
                if !seen.insert(entry.openingID).inserted {
                    issues.add("\(entryPath)/openingID", "lists opening '\(entry.openingID)' again")
                } else {
                    if openingIndex < lastIndex { inOrder = false }
                    lastIndex = openingIndex
                }
                if !opening.canTakeCovering {
                    let why =
                        opening.isDoor
                        ? "a \(opening.kind.rawValue) not marked as having glass" : "a \(opening.kind.rawValue)"
                    issues.add("\(entryPath)/openingID", "names '\(entry.openingID)', \(why), which takes no covering")
                } else if entry.covering.mount == .onDoor && !opening.isDoor {
                    issues.add(
                        "\(entryPath)/covering/mount",
                        "is onDoor, but '\(entry.openingID)' is a \(opening.kind.rawValue)")
                }
            } else {
                issues.add("\(entryPath)/openingID", "names unknown opening '\(entry.openingID)'")
            }
            entry.covering.check(at: "\(entryPath)/covering", into: &issues)
        }
        if !inOrder { issues.add(path, "is not in opening order") }
    }
}
