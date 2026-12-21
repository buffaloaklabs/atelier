import Foundation

/// Something a person reviewing the playbook should know, though nothing is wrong with it.
public enum PlaybookWarning: Sendable, Equatable, CustomStringConvertible {
    /// Where a file was read from.
    public enum Origin: String, Sendable, Equatable {
        case shipped
        case override
        case personal
    }

    /// A profile's own warning (`DesignProfile.warnings`), with the file it came from: its path relative to its
    /// directory for a shipped or override profile, its full path for the personal one.
    case profile(origin: Origin, path: String, id: String, warning: ProfileWarning)
    /// A Markdown file the loader does not read, since it is neither at the top of the directory nor directly in
    /// `profiles/`, by its path relative to the directory.
    case ignoredFile(origin: Origin, path: String)
    /// The learned targets' file cannot be read, is newer than this build reads or is not valid, so none of its
    /// targets reaches the personal profile (decision 1240). `path` is the file's full path.
    case learnedTargetsIgnored(path: String, reason: String)
    /// One learned target is left out of the personal profile, since a rule marks down what it asks for (decision 1242);
    /// the others are merged. `path` is the learned targets' file's full path.
    case learnedTargetSkipped(path: String, measure: TendencyMeasure, reason: String)

    public var description: String {
        switch self {
        case .profile(let origin, let path, let id, let warning):
            "\(origin.rawValue) \(path) (\(id)): \(warning)"
        case .ignoredFile(let origin, let path):
            "\(origin.rawValue) \(path): not read; playbook files go at the top of the directory and profiles "
                + "directly in profiles/"
        case .learnedTargetsIgnored(let path, let reason):
            "learned targets \(path): ignored; \(reason)"
        case .learnedTargetSkipped(let path, let measure, let reason):
            "learned targets \(path): the target for '\(measure.rawValue)' is skipped; \(reason)"
        }
    }
}

/// The design playbook: its Markdown files of general and room-type practice, the design profiles, and the owner's
/// personal profile, read from the shipped `Playbook/` and the owner's override.
///
/// `Playbook/` holds the playbook files (`general.md`, `living-room.md`, …; every `.md` file at the top of the
/// directory, by its name) and `profiles/<id>.md`, the profiles; any other Markdown file, in another subdirectory or
/// deeper in `profiles/`, is not read and gives a warning. The override, `ATELIER_DATA_DIR/playbook`,
/// has the same shape: a file at a shipped file's relative path replaces it, a new path adds a file, and a profile
/// with a shipped profile's `id` replaces it, else is added. The personal profile is one file,
/// `ATELIER_DATA_DIR/profile.md`, to which the loader adds the owner's accepted learned targets,
/// `ATELIER_DATA_DIR/taste/learned.json`, for the measures the file does not target (decision 1240).
public struct Playbook: Sendable {
    /// Every playbook file, sorted by path.
    public var files: [PlaybookFile]
    /// The shipped profiles in file-name order, each replaced in place by an override profile with its `id`, then the
    /// override's new profiles in file-name order.
    public var profiles: [DesignProfile]
    /// The owner's personal profile with the learned targets merged in, or one made from the learned targets alone when
    /// there is no hand-written one; `nil` with neither.
    public var personal: DesignProfile?
    /// The personal profile as `profile.md` has it, before the merge; `nil` when there is no such file.
    public var handWrittenPersonal: DesignProfile?
    /// The learned targets as read and validated; `nil` when there is no file, or when it was ignored
    /// (`PlaybookWarning.learnedTargetsIgnored`).
    public var learned: LearnedTargets?
    public var warnings: [PlaybookWarning]
    /// The full path each profile was read from, by `id`, which its lint findings name. The lint names a profile it
    /// has no path for `profiles/<id>.md`.
    public var profilePaths: [String: String]
    /// The full path the personal profile was read from, which its warnings and lint findings name: the learned
    /// targets' file for a profile made from them alone.
    public var personalPath: String?

    public init(
        files: [PlaybookFile],
        profiles: [DesignProfile],
        personal: DesignProfile?,
        warnings: [PlaybookWarning],
        profilePaths: [String: String] = [:],
        personalPath: String? = nil,
        handWrittenPersonal: DesignProfile? = nil,
        learned: LearnedTargets? = nil
    ) {
        self.files = files
        self.profiles = profiles
        self.personal = personal
        self.warnings = warnings
        self.profilePaths = profilePaths
        self.personalPath = personalPath
        self.handWrittenPersonal = handWrittenPersonal
        self.learned = learned
    }

    /// The profile with `id`, shipped or the override's.
    public func profile(id: String) -> DesignProfile? {
        profiles.first { $0.id == id }
    }

    /// The playbook in `shipped`, with `override` laid over it and `personalProfile`, then linted against the
    /// standard catalog and constants.
    ///
    /// An `override` or `personalProfile` that does not exist is read as absent. A profile of a living designer is
    /// refused under `shipped` and read under `override`; two profiles with one `id` in one directory are refused; the
    /// personal profile must have `kind` `personal`. Every error names the file by its full path, and a lint finding
    /// names the full path of the file it is in.
    ///
    /// `learnedTargets` fills the measures the personal profile does not target (`merge(_:into:)`), and alone makes a
    /// personal profile. A file there that cannot be used is ignored with a warning rather than refused, since the
    /// owner never writes it by hand and an error would stop every prompt.
    public static func load(
        from shipped: URL, override: URL? = nil, personalProfile: URL? = nil, learnedTargets: URL? = nil
    ) throws(PlaybookError) -> Playbook {
        let shippedLayer = try Layer.read(shipped, isShipped: true)
        let overrideLayer = try override.flatMap { url throws(PlaybookError) in
            isDirectory(url) ? try Layer.read(url, isShipped: false) : nil
        }

        var files = shippedLayer.files
        var profiles = shippedLayer.profiles
        for (path, file) in overrideLayer?.files ?? [:] {
            files[path] = file
        }
        for profile in overrideLayer?.profiles ?? [] {
            if let index = profiles.firstIndex(where: { $0.profile.id == profile.profile.id }) {
                profiles[index] = profile
            } else {
                profiles.append(profile)
            }
        }

        var personal: (profile: DesignProfile, url: URL)?
        if let personalProfile, FileManager.default.fileExists(atPath: personalProfile.path) {
            let profile = try DesignProfile.parse(try read(personalProfile), path: personalProfile.path)
            guard profile.kind == .personal else { throw .personalProfileKind(path: personalProfile.path) }
            personal = (profile, personalProfile)
        }
        let handWritten = personal?.profile

        var learned: LearnedTargets?
        var learnedWarnings: [PlaybookWarning] = []
        if let learnedTargets, FileManager.default.fileExists(atPath: learnedTargets.path) {
            switch readLearned(learnedTargets) {
            case .success(let read):
                learned = read
                let result = merge(read.targets.map(\.tendency), into: handWritten)
                if let merged = result.profile {
                    personal = (merged, personal?.url ?? learnedTargets)
                }
                learnedWarnings += result.skipped.map {
                    .learnedTargetSkipped(path: learnedTargets.path, measure: $0.measure, reason: $0.reason)
                }
            case .failure(let ignored):
                learnedWarnings.append(.learnedTargetsIgnored(path: learnedTargets.path, reason: ignored.reason))
            }
        }

        let sortedFiles = files.keys.sorted().compactMap { files[$0] }
        var warnings: [PlaybookWarning] = shippedLayer.ignored.map { .ignoredFile(origin: .shipped, path: $0) }
        warnings += (overrideLayer?.ignored ?? []).map { .ignoredFile(origin: .override, path: $0) }
        for loaded in profiles {
            warnings += loaded.profile.warnings.map {
                .profile(origin: loaded.origin, path: loaded.relative, id: loaded.profile.id, warning: $0)
            }
        }
        if let personal {
            warnings += personal.profile.warnings.map {
                .profile(origin: .personal, path: personal.url.path, id: personal.profile.id, warning: $0)
            }
        }
        warnings += learnedWarnings

        let playbook = Playbook(
            files: sortedFiles.map(\.file), profiles: profiles.map(\.profile), personal: personal?.profile,
            warnings: warnings,
            profilePaths: Dictionary(profiles.map { ($0.profile.id, $0.url.path) }, uniquingKeysWith: { $1 }),
            personalPath: personal?.url.path, handWrittenPersonal: handWritten, learned: learned)

        // A playbook file's findings carry its relative path; they name the full path it was read from. A profile's
        // already name the full path, through `profilePaths`.
        let fullPaths = Dictionary(sortedFiles.map { ($0.file.path, $0.url.path) }, uniquingKeysWith: { $1 })
        let findings = PlaybookLint.check(playbook, catalog: .standard, constants: .standard)
        guard findings.isEmpty else {
            throw .lint(
                findings.map { finding in
                    var finding = finding
                    finding.path = fullPaths[finding.path] ?? finding.path
                    return finding
                })
        }
        return playbook
    }

    /// `handWritten` with each of `learned` whose measure it does not target added after its own targets, in
    /// `TendencyMeasure.allCases` order. With no hand-written profile, a profile of the added targets alone, or `nil`
    /// when there is none.
    ///
    /// A target that asks for what a rule marks down is not added, and its conflict is in `skipped` (decision 1242). The
    /// fit proposes no such target, but one accepted before the table of conflicts gained its row may be in the file.
    private static func merge(
        _ learned: [Tendency], into handWritten: DesignProfile?
    ) -> (profile: DesignProfile?, skipped: [TasteRuleConflict]) {
        var added: [Tendency] = []
        var skipped: [TasteRuleConflict] = []
        for measure in TendencyMeasure.allCases where handWritten?.target(measure) == nil {
            guard let target = learned.first(where: { $0.measure == measure }) else { continue }
            if let conflict = TasteConstants.standard.conflict(for: target) {
                skipped.append(conflict)
            } else {
                added.append(target)
            }
        }
        guard var merged = handWritten else { return (added.isEmpty ? nil : .learnedOnly(added), skipped) }
        merged.tendencies += added
        return (merged, skipped)
    }

    /// Why a learned targets' file is not used.
    private struct LearnedFileProblem: Error {
        var reason: String
    }

    private static func readLearned(_ url: URL) -> Result<LearnedTargets, LearnedFileProblem> {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .failure(LearnedFileProblem(reason: "it cannot be read: \(error.localizedDescription)"))
        }
        do throws(ValidationError) {
            return .success(try LearnedTargets.parse(data))
        } catch {
            let issues = error.issues.map(\.description).joined(separator: "; ")
            return .failure(LearnedFileProblem(reason: "it is not valid: \(issues)"))
        }
    }

    /// `ATELIER_PLAYBOOK_DIR` when set, else the first `Playbook/` directory holding a `general.md` in `start` or one
    /// of its ancestors. (`general.md` tells the shipped playbook from `Sources/AtelierCore/Playbook/`, which holds
    /// code.)
    public static func locateShipped(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        startingAt start: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) -> URL? {
        if let override = environment["ATELIER_PLAYBOOK_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        var directory = URL(fileURLWithPath: start.standardizedFileURL.path)
        while true {
            let candidate = directory.appendingPathComponent("Playbook")
            if isDirectory(candidate),
                FileManager.default.fileExists(atPath: candidate.appendingPathComponent("general.md").path)
            {
                return candidate
            }
            // At the root a directory URL's parent is `/..`, so compare standardized paths.
            let parent = URL(fileURLWithPath: directory.deletingLastPathComponent().standardizedFileURL.path)
            if parent.path == directory.path || directory.path == "/" { return nil }
            directory = parent
        }
    }

    /// `ATELIER_DATA_DIR/playbook`, by default `~/Library/Application Support/Atelier/playbook`.
    public static func standardOverride(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        DataDirectory.url(environment: environment).appendingPathComponent("playbook")
    }

    /// `ATELIER_DATA_DIR/profile.md`, by default `~/Library/Application Support/Atelier/profile.md`.
    public static func standardPersonalProfile(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        DataDirectory.url(environment: environment).appendingPathComponent("profile.md")
    }

    /// `ATELIER_DATA_DIR/taste/learned.json`, by default
    /// `~/Library/Application Support/Atelier/taste/learned.json`.
    public static func standardLearnedTargets(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        DataDirectory.url(environment: environment).appendingPathComponent("taste/learned.json")
    }

    // MARK: - Reading a directory

    /// One directory's files and profiles, and the Markdown files it does not read.
    private struct Layer {
        var files: [String: (file: PlaybookFile, url: URL)]
        var profiles: [(profile: DesignProfile, origin: PlaybookWarning.Origin, relative: String, url: URL)]
        var ignored: [String]

        static func read(_ root: URL, isShipped: Bool) throws(PlaybookError) -> Layer {
            guard isDirectory(root) else {
                throw .unreadable(path: root.path, message: "no playbook directory there")
            }
            let origin: PlaybookWarning.Origin = isShipped ? .shipped : .override
            var layer = Layer(files: [:], profiles: [], ignored: [])
            for (relative, url) in try markdownFiles(in: root) {
                let parts = relative.split(separator: "/")
                if parts.count == 1 {
                    layer.files[relative] = (try PlaybookFile.parse(try Playbook.read(url), path: relative), url)
                } else if parts.count == 2, parts[0] == "profiles" {
                    let profile = try DesignProfile.parse(try Playbook.read(url), path: url.path)
                    if isShipped, profile.kind == .designer, profile.living == true {
                        throw .livingDesignerShipped(path: url.path)
                    }
                    guard !layer.profiles.contains(where: { $0.profile.id == profile.id }) else {
                        throw .duplicateProfileID(path: url.path, id: profile.id)
                    }
                    layer.profiles.append((profile, origin, relative, url))
                } else {
                    layer.ignored.append(relative)
                }
            }
            return layer
        }
    }

    /// Every `.md` file under `root`, hidden ones aside, as its path relative to `root` and its URL, sorted by path.
    private static func markdownFiles(in root: URL) throws(PlaybookError) -> [(String, URL)] {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        guard
            let enumerator = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
        else {
            throw .unreadable(path: root.path, message: "the directory cannot be listed")
        }
        var found: [(String, URL)] = []
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        for case let url as URL in enumerator where url.pathExtension == "md" {
            let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
            guard (try? resolved.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                resolved.path.hasPrefix(prefix)
            else { continue }
            found.append((String(resolved.path.dropFirst(prefix.count)), resolved))
        }
        return found.sorted { $0.0 < $1.0 }
    }

    private static func read(_ url: URL) throws(PlaybookError) -> String {
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw .unreadable(path: url.path, message: error.localizedDescription)
        }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
