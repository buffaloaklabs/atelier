import AtelierCore
import Foundation

extension PluginCheck {
    /// The test cases of a tier-2 plugin: each folder under `tests/` with a `responses.jsonl` or an `expected.jsonl`.
    public static func programCaseNames(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { name in
            let root = folder.appending(path: name)
            return !name.hasPrefix(".")
                && ["responses.jsonl", "expected.jsonl"].contains {
                    FileManager.default.fileExists(atPath: root.appending(path: $0).path)
                }
        }.sorted()
    }

    /// The offline check of a program plugin (decision 967): the manifest's findings, then the program asked to `check`
    /// once and to `read` once per case, each over a `StandInTransport` that answers from the case's `responses.jsonl`
    /// (`{url, status, headers, body}` a line, in the order asked per address), with `settings.json` beside it for the
    /// settings, `state.json` for the cursor a run partway through a pass starts from (decision 1160) and
    /// `expected.jsonl` for the products it should make. It makes no request, and it runs the program only
    /// when `ownerTrusts` is true: the owner's yes, or a plugin already installed. `writeFiles` rewrites each case's
    /// `expected.jsonl` and `exchange.jsonl` (the recording the stand-in host replays) from what the program does now.
    public static func runProgram(
        folder: URL, cases casesFolder: URL? = nil, host: any PluginProgramHosting, ownerTrusts: Bool,
        writeFiles: Bool = false, elapsed: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) async -> PluginCheckReport {
        let manifest: PluginManifest
        do {
            manifest = try PluginManifest.read(try Data(contentsOf: folder.appending(path: "plugin.json")))
        } catch let error as PluginManifestError {
            return PluginCheckReport(manifestError: error.description, findings: [], cases: [])
        } catch {
            return PluginCheckReport(manifestError: "plugin.json could not be read", findings: [], cases: [])
        }
        var findings = PluginManifestValidator.validate(manifest) + ProgramFiles.findings(for: manifest, in: folder)
        guard manifest.tier == 2, !findings.contains(where: { $0.severity == .error }) else {
            return PluginCheckReport(manifestError: nil, findings: findings, cases: [])
        }
        guard ownerTrusts else {
            findings.append(
                ManifestFinding(
                    severity: .error, path: "/program",
                    message: "the program was not run: it needs the owner's trust first"))
            return PluginCheckReport(manifestError: nil, findings: findings, cases: [])
        }
        var results: [PluginCheckReport.Case] = []
        let root = casesFolder ?? folder.appending(path: "tests")
        results.append(
            await checkRun(
                manifest: manifest, folder: folder, host: host, record: writeFiles ? root : nil, elapsed: elapsed))
        for name in programCaseNames(in: root) {
            results.append(
                await programCase(
                    name, in: root.appending(path: name), manifest: manifest, folder: folder, host: host,
                    writeFiles: writeFiles, elapsed: elapsed))
        }
        return PluginCheckReport(manifestError: nil, findings: findings, cases: results)
    }

    // MARK: Runs

    private static func session(
        manifest: PluginManifest, host: any PluginProgramHosting, prepared: PreparedProgram,
        settings: [String: String], transport: StandInTransport, record: Bool, elapsed: @escaping @Sendable () -> Double
    ) -> ProgramSession {
        var values: [String: String] = [:]
        var secrets: [String] = []
        for setting in manifest.settings {
            if setting.secret {
                values[setting.key] = "check-secret-value"
                secrets.append("check-secret-value")
            } else {
                values[setting.key] = settings[setting.key] ?? ""
            }
        }
        let redactor = SecretRedactor(secrets: secrets)
        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let resolved = ResolvedSettings(values: values, secretValues: secrets)
        // The manifest's own access and `robots.txt` rules, over the recorded answers (decisions 1152 and 1153).
        let (policed, policy) = ProgramFetchPolicy.transport(
            base: transport, manifest: manifest, access: manifest.terms.automatedAccess, settings: resolved,
            redactor: redactor,
            pacer: RequestPacer(requestsPerSecond: limits.requestsPerSecond, sleep: { _ in }))
        return ProgramSession(
            manifest: manifest, settings: resolved, host: host,
            launch: prepared.launch, transport: policed, policy: policy, redactor: redactor,
            expectedHeader: CatalogHeader(
                source: manifest.id, termsVersion: manifest.terms.termsVersion, complete: true,
                terms: manifest.terms.catalogTerms),
            fetchedAt: checkDate, maxRecords: limits.maxRecords, record: record, elapsed: elapsed)
    }

    private static func failed(_ name: String, _ why: String) -> PluginCheckReport.Case {
        PluginCheckReport.Case(
            name: name, rows: 0, products: 0, invalidRows: 0, mappedColumns: [], unmappedColumns: [], problems: [why],
            compared: false, difference: why, isProgram: true)
    }

    private static func checkRun(
        manifest: PluginManifest, folder: URL, host: any PluginProgramHosting, record: URL?,
        elapsed: @escaping @Sendable () -> Double
    ) async -> PluginCheckReport.Case {
        let prepared: PreparedProgram
        do { prepared = try await ProgramLaunchBuilder.make(manifest: manifest, folder: folder, host: host) } catch {
            return failed("(check)", error.description)
        }
        defer { prepared.cleanUp() }
        let outcome = await session(
            manifest: manifest, host: host, prepared: prepared, settings: [:], transport: StandInTransport(),
            record: record != nil, elapsed: elapsed
        ).run(.check)
        if let record, outcome.failure == nil {
            try? Data((outcome.transcript.joined(separator: "\n") + "\n").utf8).write(
                to: record.appending(path: "check.exchange.jsonl"), options: .atomic)
        }
        var report = PluginCheckReport.Case(
            name: "(check)", rows: 0, products: 0, invalidRows: 0, mappedColumns: [], unmappedColumns: [],
            problems: outcome.problems, compared: false, difference: nil, isProgram: true)
        if let failure = outcome.failure {
            report.difference = "the run failed: \(failure)."
        } else if outcome.checkNotOffered {
            report.problems.append("The program offers no check.")
        } else if let checked = outcome.checked, !checked.ok {
            report.difference = "the program's check said it is not ready: \(checked.message ?? "no reason given")."
        }
        return report
    }

    private static func programCase(
        _ name: String, in root: URL, manifest: PluginManifest, folder: URL, host: any PluginProgramHosting,
        writeFiles: Bool, elapsed: @escaping @Sendable () -> Double
    ) async -> PluginCheckReport.Case {
        let transport: StandInTransport
        do { transport = try recordedTransport(root.appending(path: "responses.jsonl")) } catch {
            return failed(name, "responses.jsonl does not read: \(error).")
        }
        var settings: [String: String] = [:]
        if let data = try? Data(contentsOf: root.appending(path: "settings.json")) {
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else {
                return failed(name, "settings.json is not an object of text values.")
            }
            settings = object
        }
        // A case may start partway through a pass, from the cursor a real run would hand back (decision 1160).
        let start: String?
        switch startingCursor(root.appending(path: stateFileName)) {
        case .success(let cursor): start = cursor
        case .failure(let why): return failed(name, why.message)
        }
        let prepared: PreparedProgram
        do { prepared = try await ProgramLaunchBuilder.make(manifest: manifest, folder: folder, host: host) } catch {
            return failed(name, error.description)
        }
        defer { prepared.cleanUp() }
        let outcome = await session(
            manifest: manifest, host: host, prepared: prepared, settings: settings, transport: transport,
            record: writeFiles, elapsed: elapsed
        ).run(.read(limit: nil, offline: true, state: start))
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let lines = outcome.products.compactMap {
            (try? encoder.encode(CatalogLine.product($0))).map { String(decoding: $0, as: UTF8.self) }
        }
        if writeFiles, outcome.failure == nil {
            try? Data((lines.joined(separator: "\n") + "\n").utf8).write(
                to: root.appending(path: "expected.jsonl"), options: .atomic)
            try? Data((outcome.transcript.joined(separator: "\n") + "\n").utf8).write(
                to: root.appending(path: "exchange.jsonl"), options: .atomic)
        }
        var report = PluginCheckReport.Case(
            name: name, rows: outcome.rows, products: outcome.products.count, invalidRows: outcome.invalidRows,
            mappedColumns: [], unmappedColumns: [], problems: outcome.problems, compared: false, difference: nil,
            isProgram: true)
        if let failure = outcome.failure {
            report.difference = "the run failed: \(failure)."
        } else if !outcome.reachedEnd {
            report.difference = "the run did not end complete."
        }
        if let expected = try? String(contentsOf: root.appending(path: "expected.jsonl"), encoding: .utf8) {
            report.compared = true
            let wanted = expected.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            if report.difference == nil || outcome.failure == nil,
                let difference = firstDifference(expected: wanted, got: lines)
            {
                report.difference = difference
            }
        }
        return report
    }

    /// A case's starting state, `tests/<case>/state.json` (decision 1160).
    public static let stateFileName = "state.json"

    struct StateFileProblem: Error { var message: String }

    /// The cursor in a case's `state.json`, written as the host hands it to the program in `read`'s `state`:
    /// `{"cursor": "<text>"}`, at most `ProgramProtocol.maximumCursorBytes`. No file is `nil`, a run from the start of a
    /// pass; a file that is not that object, or holds another key, is refused, so a typo is not read as a fresh pass.
    static func startingCursor(_ file: URL) -> Result<String?, StateFileProblem> {
        guard FileManager.default.fileExists(atPath: file.path) else { return .success(nil) }
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
            size <= PluginCeilings.programStateFileBytes, let data = try? Data(contentsOf: file),
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return .failure(StateFileProblem(message: "state.json is not an object such as {\"cursor\": \"page=2\"}."))
        }
        guard Set(object.keys) == ["cursor"], let cursor = object["cursor"] as? String else {
            return .failure(
                StateFileProblem(message: "state.json must hold only a text \"cursor\", as a read's state does."))
        }
        guard cursor.utf8.count <= ProgramProtocol.maximumCursorBytes else {
            return .failure(
                StateFileProblem(
                    message: "state.json's cursor is longer than \(ProgramProtocol.maximumCursorBytes) bytes."))
        }
        return .success(cursor)
    }

    /// A stand-in network that answers from `file`: each line `{url, status, headers, body}` (or `{url, error}` with
    /// `unreachable`, `timedOut` or `canceled`), several lines for an address answering in turn.
    static func recordedTransport(_ file: URL) throws -> StandInTransport {
        guard FileManager.default.fileExists(atPath: file.path) else { return StandInTransport() }
        var sequences: [String: [StandInTransport.Stub]] = [:]
        let text = try String(contentsOf: file, encoding: .utf8)
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                let url = object["url"] as? String
            else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "line \(index + 1)"]) }
            let stub: StandInTransport.Stub
            switch object["error"] as? String {
            case "unreachable"?: stub = .failure(.unreachable("recorded"))
            case "timedOut"?: stub = .failure(.timedOut)
            case "canceled"?: stub = .failure(.canceled)
            default:
                stub = .body(
                    Data((object["body"] as? String ?? "").utf8), status: object["status"] as? Int ?? 200,
                    headers: object["headers"] as? [String: String] ?? [:])
            }
            sequences[url, default: []].append(stub)
        }
        return StandInTransport(sequences: sequences)
    }
}
