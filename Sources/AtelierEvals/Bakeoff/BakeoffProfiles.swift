import AtelierCore
import AtelierDesigner
import Foundation

/// The bake-off's style vocabulary (decision 830): every style profile the loaded playbook holds, shipped and the
/// override's, sorted by title, then the personal profile. The page's choices, the judge's prompt and verdicts, the
/// metrics and the report all read this one list; nothing in the bake-off names a profile by count.
public enum BakeoffProfiles {
    /// The profiles of `playbook`, styles by title (case folded, then by ID), then the personal profile. A personal
    /// profile of learned targets alone is left out (`DesignProfile.isLearnedOnly`): it describes no style, and with it
    /// in the judge's prompt every stored judgment would read as stale (decision 1240).
    public static func vocabulary(_ playbook: Playbook) -> [DesignProfile] {
        sorted(playbook.profiles) + [playbook.personal].compactMap { $0 }.filter { !$0.isLearnedOnly }
    }

    /// `profiles` by title, case folded, then by ID.
    public static func sorted(_ profiles: [DesignProfile]) -> [DesignProfile] {
        profiles.sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
    }
}

/// A judge run made under another vocabulary than the loaded playbook's (decision 830): `page --run` and `report` refuse
/// it unless told to go on, so a page never shows, and a report never grades, a judgment against profiles that changed.
public struct BakeoffVocabularyChange: Error, Sendable, Equatable, CustomStringConvertible {
    /// Each run's differences, in words, by run name.
    public var differences: [String: [String]]

    public init(differences: [String: [String]]) { self.differences = differences }

    public var description: String {
        let runs = differences.keys.sorted().map { "\($0): \(differences[$0]!.joined(separator: "; "))" }
        return "Judged under another vocabulary than the playbook's. " + runs.joined(separator: ". ")
            + ". Judge again under a new run name, or pass --allow-vocabulary-change to go on."
    }
}

extension BakeoffProfiles {
    /// How the run `name` in `folder` differs from `profiles`, the loaded vocabulary in the order a judge uses it:
    /// profiles added or missing, a profile's version, or else the prompt's hash (the profiles' order or the
    /// prompt's text). Empty when it matches or judged nothing.
    public static func differences(run name: String, in folder: BakeoffFolder, profiles: [DesignProfile]) throws
        -> [String]
    {
        let log = BakeoffCallLog(folder: folder.run(named: name))
        let lines = try log.judgments()
        guard !lines.isEmpty else { return [] }
        var versions: [String: Int] = [:]
        for line in lines { versions.merge(line.profileVersions) { first, _ in first } }
        var seen: Set<String> = []
        let unique = profiles.filter { seen.insert($0.id).inserted }
        let loaded = Dictionary(unique.map { ($0.id, $0.version) }, uniquingKeysWith: { first, _ in first })
        var found: [String] = []
        let added = Set(loaded.keys).subtracting(versions.keys).sorted()
        let missing = Set(versions.keys).subtracting(loaded.keys).sorted()
        if !added.isEmpty { found.append("the playbook adds \(added.joined(separator: ", "))") }
        if !missing.isEmpty { found.append("the playbook lacks \(missing.joined(separator: ", "))") }
        for id in Set(versions.keys).intersection(loaded.keys).sorted() where versions[id] != loaded[id] {
            found.append("\(id) was version \(versions[id]!) and is \(loaded[id]!)")
        }
        // Each run is checked against the prompt version it judged under (decision 855).
        if found.isEmpty, let info = try log.info(),
            info.promptHash != StyleJudgePrompt.hash(profiles: unique, version: info.judgedPromptVersion)
        {
            found.append("the prompt differs: the profiles' order or the prompt's text changed")
        }
        return found
    }

    /// The differences of every run in `folder` that judged the sample's products (not the throughput set), by run.
    public static func differences(in folder: BakeoffFolder, profiles: [DesignProfile]) throws -> [String: [String]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.runs.path))?.sorted() ?? []
        var result: [String: [String]] = [:]
        for name in names {
            guard let info = try BakeoffCallLog(folder: folder.run(named: name)).info(), info.set != .throughput
            else { continue }
            let found = try differences(run: name, in: folder, profiles: profiles)
            if !found.isEmpty { result[name] = found }
        }
        return result
    }
}
