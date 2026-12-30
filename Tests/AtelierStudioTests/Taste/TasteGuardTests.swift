import Foundation
import Testing

/// The owner's taste stays theirs: no test reaches the live log or the owner's data, two places alone open the live log,
/// and nothing that measures, plans or prompts reads the log or a rating (decision 1243). Each name is written in two
/// parts, so this file does not hold it.
struct TasteGuardTests {
    private static let liveLog = "TasteLog" + ".live"
    private static let defaultData = "DataDirectory.url" + "()"
    private static let ownersFolder = "Application Support/" + "Atelier"

    /// The test files that compare the default path as text and open nothing in it.
    private static let comparesTheDefaultPath: Set<String> = ["PlaybookLoaderTests.swift", "DataDirectoryTests.swift"]

    /// The names a test file may not hold that `text`, the file `name`, holds.
    private static func liveNames(in text: String, of name: String) -> [String] {
        let forbidden = [liveLog, defaultData] + (comparesTheDefaultPath.contains(name) ? [] : [ownersFolder])
        return forbidden.filter(text.contains)
    }

    /// The Swift files under `folder` of the repo, each with its text.
    private static func swiftFiles(in folder: String) throws -> [(path: String, text: String)] {
        let root = repoRoot.appending(path: folder)
        return try FileManager.default.subpathsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix(".swift") }
            .map { ("\(folder)/\($0)", try String(contentsOf: root.appending(path: $0), encoding: .utf8)) }
    }

    private static func fileName(_ path: String) -> String { String(path.split(separator: "/").last ?? "") }

    @Test func noTestNamesTheLiveLogOrTheOwnersData() throws {
        let files = try Self.swiftFiles(in: "Tests")
        #expect(files.count > 100)
        for file in files {
            let found = Self.liveNames(in: file.text, of: Self.fileName(file.path))
            #expect(found.isEmpty, "\(file.path): \(found)")
        }
    }

    @Test func theGuardCatchesALiveName() {
        let bad = [
            "let log = \(Self.liveLog)()", "let log = \(Self.liveLog)(environment: [:])",
            "let folder = \(Self.defaultData)", "let path = \"~/Library/\(Self.ownersFolder)/taste\"",
        ]
        for text in bad { #expect(Self.liveNames(in: text, of: "MadeUpTests.swift").count == 1, "\(text)") }
        #expect(Self.liveNames(in: "TasteLog(directory: folder)", of: "MadeUpTests.swift").isEmpty)
        // A file that compares the default path may do that alone.
        #expect(Self.liveNames(in: bad[3], of: "DataDirectoryTests.swift").isEmpty)
        #expect(Self.liveNames(in: bad[0], of: "DataDirectoryTests.swift") == [Self.liveLog])
    }

    /// The app and the `taste` command open the owner's log, and nothing else does.
    @Test func onlyTheAppAndTheCommandOpenTheLiveLog() throws {
        let allowed: Set<String> = ["StudioAppSupport.swift", "TasteCommand.swift"]
        for file in try Self.swiftFiles(in: "Sources") + Self.swiftFiles(in: "Apps") {
            guard !allowed.contains(Self.fileName(file.path)) else { continue }
            #expect(!file.text.contains(Self.liveLog), "\(file.path)")
        }
    }

    // MARK: - What measures reads no taste

    /// `FinishGuardTests.guardedFolders` (AtelierCoreTests), repeated since that target's tests are out of reach here;
    /// `theGuardedFoldersAreTheFinishGuards` keeps the two the same, but for `tasteFolder`.
    private static let guardedFolders = [
        "Sources/AtelierCore/Rules", "Sources/AtelierCore/Solver", "Sources/AtelierCore/Repair",
        "Sources/AtelierCore/Improve", "Sources/AtelierCore/Placement", "Sources/AtelierCore/Render",
        "Sources/AtelierDesigner", "Sources/AtelierCore/Critique", "Sources/AtelierCore/Profiles",
        "Sources/AtelierEvals",
        "Sources/AtelierStudio/Designer", "Sources/AtelierStudio/Suggestions", "Sources/AtelierStudio/PieceStyles",
        "Sources/AtelierStudio/Conversation",
    ]

    /// The taste log's own folder, which the finish guard covers and this one cannot (decision 1365).
    private static let tasteFolder = "Sources/AtelierStudio/Taste"

    /// The taste names that `text`, a file in `folder`, may not hold. `Profiles` holds the learned targets and their
    /// fit, since an accepted target reaches the personal profile by design; no other folder names them.
    private static func tasteNames(in text: String, of folder: String) -> [String] {
        let log = [
            "TasteEvent", "TasteLog", "TasteRatings", "TasteThumbs", "TasteRecording", "TasteSnapshot", "TasteEvidence",
            "TasteSweep",
            "TasteRunIndex", "taste/", "path: \"taste\"", "choices.jsonl",
        ]
        let targets = folder == "Sources/AtelierCore/Profiles" ? [] : ["LearnedTargets", "TasteFit"]
        return (log + targets).filter(text.contains)
    }

    /// The folders are read from the other guard's source, as text.
    @Test func theGuardedFoldersAreTheFinishGuards() throws {
        let file = repoRoot.appending(path: "Tests/AtelierCoreTests/Rules/FinishGuardTests.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        let start = try #require(text.range(of: "static let guardedFolders = ["))
        let list = try #require(text[start.upperBound...].split(separator: "]").first)
        // Between quotation marks: every second part.
        let folders = list.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
            .filter { !$0.offset.isMultiple(of: 2) }.map { String($0.element) }
        #expect(folders.sorted() == (Self.guardedFolders + [Self.tasteFolder]).sorted())
    }

    @Test func nothingThatMeasuresNamesTheLog() throws {
        for folder in Self.guardedFolders {
            let files = try Self.swiftFiles(in: folder)
            #expect(!files.isEmpty, "\(folder)")
            for file in files {
                let found = Self.tasteNames(in: file.text, of: folder)
                #expect(found.isEmpty, "\(file.path): \(found)")
            }
        }
    }

    @Test func theGuardCatchesATasteName() {
        let rules = "Sources/AtelierCore/Rules"
        #expect(Self.tasteNames(in: "func score(_ ratings: TasteRatings)", of: rules) == ["TasteRatings"])
        #expect(Self.tasteNames(in: "folder.appending(path: \"taste/x\")", of: rules) == ["taste/"])
        #expect(Self.tasteNames(in: "data.appending(path: \"taste\")", of: rules) == ["path: \"taste\""])
        #expect(Self.tasteNames(in: "folder.appending(path: \"choices.jsonl\")", of: rules) == ["choices.jsonl"])
        #expect(Self.tasteNames(in: "let learned: LearnedTargets", of: rules) == ["LearnedTargets"])
        #expect(Self.tasteNames(in: "let learned: LearnedTargets", of: "Sources/AtelierCore/Profiles").isEmpty)
        #expect(Self.tasteNames(in: "let taste = tasteMatches(product)", of: rules).isEmpty)
    }
}
