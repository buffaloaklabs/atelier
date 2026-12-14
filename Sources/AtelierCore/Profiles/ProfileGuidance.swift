import Foundation

/// A work a profile draws on.
public struct ProfileSource: Codable, Sendable, Equatable {
    /// How the profile's author knows what the work says.
    public enum Checked: String, Codable, Sendable, CaseIterable {
        /// Read in the work itself.
        case source
        /// Read in another work that cites it.
        case secondhand
        /// Not checked yet.
        case unverified
    }

    /// The ID guidance entries cite it by.
    public var id: String
    public var citation: String
    public var checked: Checked

    public init(id: String, citation: String, checked: Checked) {
        self.id = id
        self.citation = citation
        self.checked = checked
    }
}

/// One line of guidance for the model that proposes a layout.
public struct GuidanceEntry: Codable, Sendable, Equatable {
    public var text: String
    /// The source it comes from; `nil` is "unsourced".
    public var sourceID: String?

    public init(text: String, sourceID: String?) {
        self.text = text
        self.sourceID = sourceID
    }
}

/// Which furniture a profile leans toward. Parsed and validated, and unused while the output is a plan.
public struct ProfileSelection: Codable, Sendable, Equatable {
    public enum HeightBias: String, Codable, Sendable, CaseIterable {
        case low
        case standard
    }

    public var favoredKinds: [FurnitureKind]
    public var avoidedKinds: [FurnitureKind]
    public var heightBias: HeightBias?

    public init(favoredKinds: [FurnitureKind], avoidedKinds: [FurnitureKind], heightBias: HeightBias?) {
        self.favoredKinds = favoredKinds
        self.avoidedKinds = avoidedKinds
        self.heightBias = heightBias
    }
}

// MARK: - Parsing a profile file

extension DesignProfile {
    /// The body's sections, by their heading text.
    static let sectionKeys = [
        "Arrangement": "arrangement",
        "Avoid": "avoid",
        "Window coverings": "coveringGuidance",
    ]

    /// The profile in a Markdown file with YAML front matter: the front matter decoded through
    /// `ContractCoding.decoder`, with `arrangement`, `avoid` and optional `coveringGuidance` from the body's
    /// `## Arrangement`, `## Avoid` and `## Window coverings` sections, then validated.
    ///
    /// The front matter is checked against the profile's schema first, so an unknown key, a missing field or a value
    /// of the wrong type is refused with its JSON Pointer; it may not write `arrangement`, `avoid` or
    /// `coveringGuidance` itself. Each section is a list of `- <text> (source: <id>)` or `- <text> (unsourced)` lines,
    /// between them allowed. Prose before the first `##` heading is not read. Any other `##` heading, a repeated or
    /// empty section, a list item without a citation, a list item outside a section, and any other line inside a
    /// section are errors naming their line in the file. `path` names the file in every error.
    public static func parse(_ text: String, path: String) throws(PlaybookError) -> DesignProfile {
        // CRLF and lone CR line endings read as LF, so lines are numbered as in the LF copy of the file.
        let text = FrontMatter.normalizingLineEndings(text)
        let json: Data
        let body: String
        do {
            (json, body) = try FrontMatter.split(text)
        } catch {
            throw .frontMatter(path: path, line: error.line, message: error.message)
        }
        let firstBodyLine = text.utf8.dropLast(body.utf8.count).count { $0 == 0x0A } + 1
        let sections = try parseSections(body, firstLine: firstBodyLine, path: path)

        guard var object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
            throw .invalidProfile(path: path, issues: [ValidationIssue(path: "", problem: "is not a JSON object")])
        }
        var issues: [ValidationIssue] = []
        for (heading, key) in sectionKeys.sorted(by: { $0.value < $1.value }) {
            if object[key] != nil {
                issues.append(
                    ValidationIssue(
                        path: "/\(key)",
                        problem: "is read from the body's '## \(heading)' section; the front matter may not write it"))
            }
            if key == "coveringGuidance", sections[key] == nil { continue }
            object[key] = (sections[key] ?? []).map { entry -> [String: Any] in
                var value: [String: Any] = ["text": entry.text]
                value["sourceID"] = entry.sourceID
                return value
            }
        }
        guard issues.isEmpty else { throw .invalidProfile(path: path, issues: issues) }

        let merged: Data
        do {
            merged = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        } catch {
            throw .invalidProfile(path: path, issues: [ValidationIssue(path: "", problem: "\(error)")])
        }
        let schemaIssues = JSONSchemaValidator.validate(
            merged, against: DesignProfile.jsonSchema, definitions: ContractSchemas.definitions)
        guard schemaIssues.isEmpty else { throw .invalidProfile(path: path, issues: schemaIssues) }

        let profile: DesignProfile
        do {
            profile = try ContractCoding.decoder.decode(DesignProfile.self, from: merged)
        } catch {
            throw .invalidProfile(path: path, issues: [ValidationIssue(path: "", problem: "\(error)")])
        }
        do {
            return try profile.validated()
        } catch {
            throw .invalidProfile(path: path, issues: error.issues)
        }
    }

    /// The guidance entries of each section, keyed by the profile field they fill.
    private static func parseSections(
        _ body: String, firstLine: Int, path: String
    ) throws(PlaybookError) -> [String: [GuidanceEntry]] {
        var sections: [String: [GuidanceEntry]] = [:]
        var current: (key: String, heading: String, line: Int)?

        func close() throws(PlaybookError) {
            guard let open = current else { return }
            if sections[open.key, default: []].isEmpty {
                throw .invalidEntry(
                    path: path, line: open.line, message: "the '## \(open.heading)' section is empty; give it entries")
            }
        }

        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        for (offset, rawLine) in lines.enumerated() {
            let lineNumber = firstLine + offset
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "##" || line.hasPrefix("## ") {
                try close()
                let heading = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                guard let key = sectionKeys[heading] else {
                    throw .invalidEntry(
                        path: path, line: lineNumber,
                        message: "'## \(heading)' is not a section of a profile; its sections are '## Arrangement', "
                            + "'## Avoid' and '## Window coverings'")
                }
                guard sections[key] == nil else {
                    throw .invalidEntry(
                        path: path, line: lineNumber, message: "the '## \(heading)' section appears a second time")
                }
                sections[key] = []
                current = (key, heading, lineNumber)
                continue
            }
            if line.isEmpty { continue }
            guard let open = current else {
                if line.hasPrefix("- ") {
                    throw .invalidEntry(
                        path: path, line: lineNumber,
                        message: "a list item before any section; entries go under '## Arrangement', '## Avoid' or "
                            + "'## Window coverings'")
                }
                continue
            }
            guard line.hasPrefix("- ") else {
                throw .invalidEntry(
                    path: path, line: lineNumber,
                    message: "expected a list item in the '## \(open.heading)' section, "
                        + "'- <text> (source: <id>)' or '- <text> (unsourced)'")
            }
            guard let entry = entry(from: String(line.dropFirst(2))) else {
                throw .invalidEntry(
                    path: path, line: lineNumber,
                    message: "the entry has no citation; end it with '(source: <id>)' or '(unsourced)'")
            }
            sections[open.key, default: []].append(entry)
        }
        try close()
        return sections
    }

    /// An entry's text and citation, or `nil` when it ends with neither `(source: <id>)` nor `(unsourced)` or has no
    /// text before it.
    private static func entry(from item: String) -> GuidanceEntry? {
        if let match = item.wholeMatch(of: /(.*\S)\s+\(source:\s*([^\s()]+)\)/) {
            return GuidanceEntry(text: String(match.1), sourceID: String(match.2))
        }
        if let match = item.wholeMatch(of: /(.*\S)\s+\(unsourced\)/) {
            return GuidanceEntry(text: String(match.1), sourceID: nil)
        }
        return nil
    }
}
