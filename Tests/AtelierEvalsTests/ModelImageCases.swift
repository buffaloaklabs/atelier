import AtelierCore
import CryptoKit
import Foundation

/// One picture the model and eval paths draw from the repo: a fixture room with no layout, an eval case's reference
/// layout in its room, or a golden SVG case. Its key is `<room>/<variant>`, with `variant` `empty` for no layout and
/// `reference-<case slug>` for an eval reference.
///
/// The same list lives in `AtelierDesignerTests/ModelImageCases.swift`; the two test targets cannot share a source file.
struct ModelImageCase: Sendable, CustomStringConvertible {
    let room: String
    let variant: String
    /// The layout's file, or `nil` for the empty room.
    let layoutURL: URL?

    var description: String { "\(room)/\(variant)" }

    func load() throws -> (room: Room, layout: Layout?) {
        let catalog = FixtureCatalog(root: ModelImageCases.repositoryRoot.appending(path: "Fixtures"))
        let room = try catalog.room(self.room)
        guard let layoutURL else { return (room, nil) }
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
            .validated(in: room)
        return (room, layout)
    }
}

enum ModelImageCases {
    static let repositoryRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
    static let digestFile = repositoryRoot.appending(path: "Fixtures/expected/model-images.sha256")

    /// The golden SVG cases of `SVGPlanWriterTests.goldenCases`.
    static let goldenCases: [(room: String, variant: String)] = [
        ("bedroom-closet-shelves", "good"), ("bedroom-closet-shelves", "dresser-on-shelves"),
        ("bedroom-closets", "good"), ("bedroom-closets", "dresser-in-walk-in"),
        ("dining-cabinets", "good"),
        ("bedroom-bay", "good"), ("bedroom-rect", "good"), ("dining-french", "good"), ("dining-rect", "good"),
        ("living-dining-open", "good"), ("living-l-shaped", "good"), ("living-narrow", "good"), ("living-rect", "good"),
        ("office-small", "good"),
        ("living-rect", "chair-in-door-swing"), ("living-l-shaped", "armchair-in-notch"),
        ("living-dining-open", "sideboard-on-column"), ("living-l-shaped", "tv-over-fireplace"),
    ]

    static var all: [ModelImageCase] { emptyRooms + withLayouts }

    static var withLayouts: [ModelImageCase] { references + goldens }

    static var emptyRooms: [ModelImageCase] {
        let rooms =
            (try? FileManager.default.contentsOfDirectory(atPath: repositoryRoot.appending(path: "Fixtures/rooms").path))
            ?? []
        return rooms.filter { $0.hasSuffix(".room.json") }.sorted().map { file in
            ModelImageCase(room: String(file.dropLast(".room.json".count)), variant: "empty", layoutURL: nil)
        }
    }

    static var references: [ModelImageCase] {
        let directory = repositoryRoot.appending(path: "Evals/reference")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(".layout.json") }.sorted().compactMap { file in
            let caseID = String(file.dropLast(".layout.json".count))
            guard let separator = caseID.range(of: "--") else { return nil }
            return ModelImageCase(
                room: String(caseID[..<separator.lowerBound]),
                variant: "reference-" + caseID[separator.upperBound...], layoutURL: directory.appending(path: file))
        }
    }

    static var goldens: [ModelImageCase] {
        goldenCases.map { room, variant in
            ModelImageCase(
                room: room, variant: variant,
                layoutURL: repositoryRoot.appending(path: "Fixtures/layouts/\(room)/\(variant).layout.json"))
        }
    }

    static var updating: Bool { ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The file's digests by key (`png/<room>/<variant>` or `svg/<room>/<variant>`).
    static func recorded() throws -> [String: String] {
        let text = try String(contentsOf: digestFile, encoding: .utf8)
        var digests: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            digests[String(parts[1])] = String(parts[0])
        }
        return digests
    }

    /// Writes one digest into the file, under a lock, since the cases (and both test targets) run in parallel.
    static func record(_ digest: String, for key: String) throws {
        let lockPath = FileManager.default.temporaryDirectory.appending(path: "atelier-model-images.lock").path
        let descriptor = open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard descriptor >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer {
            close(descriptor)
        }
        flock(descriptor, LOCK_EX)
        defer { flock(descriptor, LOCK_UN) }
        var digests = (try? recorded()) ?? [:]
        digests[key] = digest
        let text = digests.keys.sorted().map { "\(digests[$0]!)  \($0)" }.joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: digestFile, options: .atomic)
    }

    static let mismatchMessage =
        "The PNG a model sees changed. On this branch that is a regression (ruling 1). If the branch changed nothing in "
        + "rendering, CoreText or ImageIO changed with the OS: regenerate the digests on `main` with "
        + "ATELIER_UPDATE_GOLDENS=1 and commit them there first."
}
