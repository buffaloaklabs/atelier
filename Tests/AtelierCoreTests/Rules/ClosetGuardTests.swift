import Foundation
import Testing

@testable import AtelierCore

/// No rule reads a closet: the engine evaluates a closet's items against the closet as a small room and joins the
/// findings, so every rule stays what it was (decision 1315).
struct ClosetGuardTests {
    /// The folders that hold the rules, and the names their code must not use.
    static let guardedFolders = ["Sources/AtelierCore/Rules/Hard", "Sources/AtelierCore/Rules/Soft"]
    static let forbidden = ["closets", "Closet", "ClosetRegions", "closet(behind"]

    @Test func noRuleFileReadsACloset() throws {
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        var files = 0
        for folder in Self.guardedFolders {
            let folderURL = repo.appending(path: folder)
            let enumerator = FileManager.default.enumerator(at: folderURL, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                files += 1
                // `fixedFeatureClear`'s rationale names built-in closets, the fixed features, in words.
                let text = try String(contentsOf: url, encoding: .utf8)
                    .replacingOccurrences(of: "built-ins and closets are part of the room", with: "")
                for name in Self.forbidden where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
        }
        #expect(files > 30)
        #expect(found.isEmpty, "\(found)")
    }

    /// The search's folders, the four files through which it reaches closets, and the names other files must not use:
    /// the solver, repair and improve read closets only through `ClosetRegions`, in their entry files (decision 1316).
    static let searchFolders = [
        "Sources/AtelierCore/Solver", "Sources/AtelierCore/Repair", "Sources/AtelierCore/Improve",
    ]
    static let searchEntryFiles: Set<String> = ["LayoutSolver.swift", "LayoutRepairer.swift", "LayoutImprover.swift"]
    static let searchForbidden = ["closets", "Closet(", "asRoom", "closet(behind"]

    @Test func theSearchReachesClosetsOnlyThroughClosetRegions() throws {
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        var files = 0
        for folder in Self.searchFolders {
            let folderURL = repo.appending(path: folder)
            let enumerator = FileManager.default.enumerator(at: folderURL, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift", !Self.searchEntryFiles.contains(url.lastPathComponent) else {
                    continue
                }
                files += 1
                let text = try String(contentsOf: url, encoding: .utf8)
                for name in Self.searchForbidden where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
        }
        #expect(files > 10)
        #expect(found.isEmpty, "\(found)")
    }

    /// What finds a closet's built-ins beside the room's own, which only what changes, names or draws them may use: a rule,
    /// a search, a prompt or the notes on a room's looks reads the room's own list (decision 1812).
    @Test func noRuleSearchOrPromptReadsAClosetsBuiltIns() throws {
        let folders = [
            "Sources/AtelierCore/Rules", "Sources/AtelierCore/Solver", "Sources/AtelierCore/Repair",
            "Sources/AtelierCore/Improve", "Sources/AtelierCore/Profiles", "Sources/AtelierCore/Critique",
            "Sources/AtelierCore/Appearance", "Sources/AtelierDesigner", "Sources/AtelierEvals",
        ]
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        for folder in folders {
            var files = 0
            let enumerator = FileManager.default.enumerator(
                at: repo.appending(path: folder), includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                files += 1
                let text = try String(contentsOf: url, encoding: .utf8)
                for name in ["allFixedFeatures", "placedFeature(", "closet(holding"] where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
            #expect(files > 0, "\(folder)")
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// The designer's one file that reads closets, and what its other files may say: its name and its results, the
    /// closet doors and closet features every room could already have, in code and in the rule digest's words.
    static let noteFile = "ClosetItemsNote.swift"
    static let promptAllowed = [
        "ClosetItemsNote", "closetItems", "namesCloset", "closetDoor", #"\.closet\b"#, "closet door", "closet's doors",
        "closet feature",
    ]

    /// Models do not see closets (decision 1317): every prompt, picture and conversion reaches a closet item through
    /// `ClosetItemsNote`.
    @Test func noPromptReadsACloset() throws {
        let folder = fixturesRoot.deletingLastPathComponent().appending(path: "Sources/AtelierDesigner")
        var found: [String] = []
        var files = 0
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != Self.noteFile else { continue }
            files += 1
            var text = try String(contentsOf: url, encoding: .utf8)
            for allowed in Self.promptAllowed {
                text = text.replacingOccurrences(of: allowed, with: "", options: .regularExpression)
            }
            for line in text.components(separatedBy: "\n") where line.lowercased().contains("closet") {
                found.append("\(url.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        #expect(files > 20)
        #expect(found.isEmpty, "\(found)")
    }
}
