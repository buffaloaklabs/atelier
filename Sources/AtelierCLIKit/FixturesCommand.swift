import ArgumentParser
import AtelierCore
import AtelierEvals
import AtelierStudio
import Foundation
import Synchronization

/// `atelier fixtures`: loads, schema-checks, validates and evaluates every fixture room and layout.
public struct FixturesCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "fixtures",
        abstract: "Load, validate and evaluate every fixture room and layout, every eval case, and the playbook.",
        discussion: """
            Prints one line per fixture, and one for the made-up piece catalog. A layout that breaks a design rule \
            on purpose is fine; the command exits 1 when a file fails to load, breaks its JSON Schema or fails \
            contract validation, and when the directory is missing or holds no fixtures. Every eval case must load \
            and its reference layout must pass it. The shipped playbook must load and pass its lint, read alone, \
            without the owner's override.
            """
    )

    @Option(help: "The fixtures directory, holding rooms/ and layouts/. Defaults to the repo's Fixtures/.")
    var root: String?

    @Option(
        help: """
            The evals directory, holding cases/ and reference/. Defaults to the repo's Evals/ when --root is not \
            given.
            """)
    var evals: String?

    @Option(
        help: """
            The shipped playbook directory to load and lint. Defaults to ATELIER_PLAYBOOK_DIR or the repo's \
            Playbook/ when --root is not given.
            """)
    var playbook: String?

    public init() {}

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing one line per fixture to `output` and each failure to `errors`.
    func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        let catalog: FixtureCatalog
        if let root {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue else {
                print("No fixtures directory at \(root).", to: &errors)
                throw ExitCode.failure
            }
            catalog = FixtureCatalog(root: URL(fileURLWithPath: root))
        } else {
            do {
                catalog = try FixtureCatalog()
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
        }
        var total = 0
        var failed = 0
        func fail(_ kind: String, _ name: String, _ reason: String) {
            failed += 1
            print("FAIL \(kind)  \(name): \(reason)", to: &errors)
        }

        // Load every room first, then check every layout at once (evaluating the rules is the slow part), then print
        // in catalog order.
        let rooms = catalog.rooms()
        var loaded: [String: Result<Room, LoadError>] = [:]
        var jobs: [(room: String, variant: String)] = []
        for name in rooms {
            loaded[name] = Result { () throws(LoadError) in
                try FixturesCommand.load(Room.self, from: catalog.roomURL(name)) { try $0.validated() }
            }
            jobs += catalog.layouts(forRoom: name).map { (name, $0) }
        }
        let verdicts = Mutex<[Int: Result<String, LoadError>]>([:])
        // Immutable copies for the concurrent loop, which must not capture the vars it was built from.
        let (allJobs, allLoaded) = (jobs, loaded)
        DispatchQueue.concurrentPerform(iterations: allJobs.count) { index in
            let (name, variant) = allJobs[index]
            guard case .success(let room) = allLoaded[name] else { return }
            let verdict = Result { () throws(LoadError) -> String in
                let layout = try FixturesCommand.load(
                    Layout.self, from: catalog.layoutURL(room: name, variant: variant)
                ) {
                    try $0.validated(in: room)
                }
                return FixturesCommand.verdict(RuleCatalog.standard.evaluate(room: room, layout: layout))
            }
            verdicts.withLock { $0[index] = verdict }
        }
        let results = verdicts.withLock { $0 }
        for name in rooms {
            total += 1
            let roomLoaded: Bool
            switch loaded[name] {
            case .success:
                print("ok  room    \(name)", to: &output)
                roomLoaded = true
            case .failure(let error):
                fail("room   ", name, error.description)
                roomLoaded = false
            case nil:
                roomLoaded = false
            }
            for (index, job) in jobs.enumerated() where job.room == name {
                total += 1
                let fixture = "\(name)/\(job.variant)"
                guard roomLoaded else {
                    fail("layout", fixture, "its room did not load")
                    continue
                }
                switch results[index] {
                case .success(let verdict): print("ok  layout  \(fixture)  \(verdict)", to: &output)
                case .failure(let error): fail("layout", fixture, error.description)
                case nil: fail("layout", fixture, "was not checked")
                }
            }
        }
        // The made-up piece catalog, when the fixtures hold one.
        if FileManager.default.fileExists(atPath: catalog.piecesURL.path) {
            total += 1
            do {
                let list = try FixturesCommand.load(PieceList.self, from: catalog.piecesURL) { try $0.validated() }
                print("ok  pieces  catalog  \(list.pieces.count) pieces", to: &output)
            } catch {
                fail("pieces", "catalog", error.description)
            }
        }
        // The made-up design script the studio's screenshots replay, when the fixtures hold one (decision 377).
        let script = catalog.root.appendingPathComponent("studio").appendingPathComponent("design-script.json")
        if FileManager.default.fileExists(atPath: script.path) {
            total += 1
            do {
                let service = try ScriptedDesignService(scriptAt: script, fixtures: catalog)
                print("ok  script  studio/design-script  \(service.script.attempts.count) attempts", to: &output)
            } catch {
                fail("script", "studio/design-script", String(describing: error))
            }
        }
        let evalsDirectory =
            evals.map { URL(fileURLWithPath: $0) }
            ?? (root == nil ? catalog.root.deletingLastPathComponent().appendingPathComponent("Evals") : nil)
        if let evalsDirectory {
            checkEvals(in: evalsDirectory, catalog: catalog, total: &total, output: &output, fail: fail)
        }
        // The playbook named by --playbook, else the shipped one when the fixtures are the repo's own.
        if let playbook {
            total += 1
            checkPlaybook(in: URL(fileURLWithPath: playbook), output: &output, fail: fail)
        } else if root == nil {
            total += 1
            checkPlaybook(in: nil, output: &output, fail: fail)
        }
        let layoutsDirectory = catalog.root.appendingPathComponent("layouts")
        let layoutRooms = (try? FileManager.default.contentsOfDirectory(atPath: layoutsDirectory.path)) ?? []
        for directory in layoutRooms.sorted() where !directory.hasPrefix(".") && !rooms.contains(directory) {
            total += 1
            fail("layout", "\(directory)/", "no room named '\(directory)'")
        }

        guard total > 0 else {
            print("No fixtures found in \(catalog.root.path).", to: &errors)
            throw ExitCode.failure
        }
        print(failed == 0 ? "\(total) fixtures, all valid." : "\(total) fixtures, \(failed) failed.", to: &output)
        if failed > 0 { throw ExitCode.failure }
    }

    /// Loads every eval case in `directory/cases` (`EvalSuite.load` checks each against its room and its kept items)
    /// and checks that each case's reference layout in `directory/reference` passes it.
    private func checkEvals(
        in directory: URL,
        catalog: FixtureCatalog,
        total: inout Int,
        output: inout some TextOutputStream,
        fail: (String, String, String) -> Void
    ) {
        let cases: [EvalCase]
        do {
            cases = try EvalSuite.load(from: directory.appendingPathComponent("cases"), fixtures: catalog)
        } catch {
            total += 1
            fail("case  ", directory.appendingPathComponent("cases").path, String(describing: error))
            return
        }
        let references = directory.appendingPathComponent("reference")
        for evalCase in cases {
            total += 1
            do {
                let room = try catalog.room(evalCase.room)
                let layout = try EvalReference.load(for: evalCase, from: references, room: room)
                let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
                guard problems.isEmpty else {
                    fail("case  ", evalCase.id, problems.joined(separator: "; "))
                    continue
                }
                let score = EvalReference.outcome(of: layout, for: evalCase, in: room).softScore ?? 0
                print(
                    "ok  case    \(evalCase.id)  reference passes \(String(format: "%.2f", score))", to: &output)
            } catch {
                fail("case  ", evalCase.id, "its reference layout did not load: \(error)")
            }
        }
        checkIntents(for: cases, catalog: catalog, total: &total, output: &output, fail: fail)
    }

    /// Checks that each eval case has a design intent in the catalog's `intents/`, named as the case, that it meets
    /// `DesignIntent`'s JSON Schema and validates against the case's room and kept items, and that no intent lacks a
    /// case.
    private func checkIntents(
        for cases: [EvalCase],
        catalog: FixtureCatalog,
        total: inout Int,
        output: inout some TextOutputStream,
        fail: (String, String, String) -> Void
    ) {
        for evalCase in cases {
            total += 1
            do {
                let room = try catalog.room(evalCase.room)
                let intent = try FixturesCommand.load(DesignIntent.self, from: catalog.intentURL(evalCase.id)) {
                    try $0.validated(in: room, keptItems: evalCase.brief.keptItems)
                }
                let items = intent.items.count == 1 ? "1 item" : "\(intent.items.count) items"
                let relations =
                    intent.relationships.count == 1 ? "1 relation" : "\(intent.relationships.count) relations"
                print("ok  intent  \(evalCase.id)  \(items), \(relations)", to: &output)
            } catch let error as LoadError {
                fail("intent", evalCase.id, error.description)
            } catch {
                fail("intent", evalCase.id, String(describing: error))
            }
        }
        let caseIDs = Set(cases.map(\.id))
        for name in catalog.intents() where !caseIDs.contains(name) {
            total += 1
            fail("intent", name, "no eval case named '\(name)'")
        }
    }

    /// Loads the shipped playbook in `directory`, or the one `Playbook.locateShipped()` finds when it is `nil`, alone,
    /// without the owner's override or personal profile, which also lints it.
    private func checkPlaybook(
        in directory: URL?, output: inout some TextOutputStream, fail: (String, String, String) -> Void
    ) {
        guard let shipped = directory ?? Playbook.locateShipped() else {
            fail("playbook", "Playbook/", "no Playbook/ directory found; set ATELIER_PLAYBOOK_DIR or run in the repo")
            return
        }
        do throws(PlaybookError) {
            let playbook = try Playbook.load(from: shipped)
            let files = playbook.files.count == 1 ? "1 file" : "\(playbook.files.count) files"
            let profiles = playbook.profiles.count == 1 ? "1 profile" : "\(playbook.profiles.count) profiles"
            print("ok  playbook  \(files), \(profiles)", to: &output)
        } catch {
            fail("playbook", shipped.path, error.description)
        }
    }

    /// `VALID 1.00`, or `INVALID 0.77 doorSwingClear` naming the hard rules that fail.
    static func verdict(_ report: RuleReport) -> String {
        let score = String(format: "%.2f", report.softScore)
        guard !report.isValid else { return "VALID \(score)" }
        let failing = report.summaries.filter { $0.severity == .hard && $0.status == .fail }.map(\.ruleID.rawValue)
        return "INVALID \(score) \(failing.joined(separator: ","))"
    }

    /// Reads a contract file, checks it against the contract's JSON Schema, decodes it and validates it.
    static func load<Value: Decodable & SchemaDescribed>(
        _ type: Value.Type,
        from url: URL,
        validate: (Value) throws -> Value
    ) throws(LoadError) -> Value {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw LoadError("No file at \(url.path).")
        }
        let issues = JSONSchemaValidator.validate(
            data, against: Value.jsonSchema, definitions: ContractSchemas.definitions)
        guard issues.isEmpty else {
            throw LoadError("breaks its schema: " + issues.map(\.description).joined(separator: "; "))
        }
        do {
            return try validate(try ContractCoding.decoder.decode(Value.self, from: data))
        } catch {
            throw LoadError(String(describing: error))
        }
    }
}
