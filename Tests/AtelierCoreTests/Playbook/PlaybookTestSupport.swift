import AtelierCore
import Foundation

/// Playbooks for the tests: the made-up files under `Tests/Support/Playbook/`, playbooks built in code, and the
/// shipped one.
///
/// `Tests/Support/Playbook/shipped/` stands in for a shipped playbook (two files and one profile); `override/` for the
/// owner's override (a replacement for `living-room.md`, a new file, a profile that replaces the shipped one by ID, and
/// a living designer, which loads only from an override); `extra/` holds files a test copies where it needs them; and
/// `lint-failing/` is a shipped playbook whose one entry states a number.
enum PlaybookTestSupport {
    /// `Tests/Support/Playbook/`.
    static let supportRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Support/Playbook")

    static let shipped = supportRoot.appendingPathComponent("shipped")
    static let override = supportRoot.appendingPathComponent("override")
    static let extra = supportRoot.appendingPathComponent("extra")

    /// The repository's shipped `Playbook/`.
    static let repositoryPlaybook = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Playbook")

    /// A playbook of one general file, `general.md`, whose one entry has `principle` and a plain plan line.
    static func playbook(principle: String, inPlan: String = "Set it where the room allows.") -> Playbook {
        playbook(entries: [entry("A made-up entry", principle: principle, inPlan: inPlan)])
    }

    /// A playbook of one general file, `general.md`, holding `entries`.
    static func playbook(entries: [PlaybookEntry]) -> Playbook {
        Playbook(
            files: [PlaybookFile(path: "general.md", title: "General", appliesTo: [], version: 1, entries: entries)],
            profiles: [], personal: nil, warnings: [])
    }

    static func entry(
        _ title: String,
        principle: String = "A plain principle.",
        inPlan: String = "A plain plan.",
        ruleIDs: [RuleID] = []
    ) -> PlaybookEntry {
        PlaybookEntry(title: title, principle: principle, inPlan: inPlan, source: .generalPractice, ruleIDs: ruleIDs)
    }

    /// A new, empty temporary directory.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("playbook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Copies `file` to `directory/relativePath`, creating the directories between.
    static func copy(_ file: URL, to directory: URL, as relativePath: String) throws {
        let destination = directory.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: file, to: destination)
    }
}
