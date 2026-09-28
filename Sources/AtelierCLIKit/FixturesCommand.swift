import ArgumentParser
import AtelierCore
import Foundation

/// `atelier fixtures`: loads, schema-checks, validates and evaluates every fixture room and layout.
public struct FixturesCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "fixtures",
        abstract: "Load, validate and evaluate every fixture room and layout.",
        discussion: """
            Prints one line per fixture. A layout that breaks a design rule on purpose is fine; the command exits 1 \
            when a file fails to load, breaks its JSON Schema or fails contract validation, and when the directory is \
            missing or holds no fixtures.
            """
    )

    @Option(help: "The fixtures directory, holding rooms/ and layouts/. Defaults to the repo's Fixtures/.")
    var root: String?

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

        let rooms = catalog.rooms()
        for name in rooms {
            total += 1
            let room: Room
            do {
                room = try FixturesCommand.load(Room.self, from: catalog.roomURL(name)) { try $0.validated() }
            } catch {
                fail("room   ", name, error.description)
                for variant in catalog.layouts(forRoom: name) {
                    total += 1
                    fail("layout", "\(name)/\(variant)", "its room did not load")
                }
                continue
            }
            print("ok  room    \(name)", to: &output)
            for variant in catalog.layouts(forRoom: name) {
                total += 1
                let fixture = "\(name)/\(variant)"
                do {
                    let layout = try FixturesCommand.load(
                        Layout.self, from: catalog.layoutURL(room: name, variant: variant)
                    ) {
                        try $0.validated(in: room)
                    }
                    let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
                    print("ok  layout  \(fixture)  \(FixturesCommand.verdict(report))", to: &output)
                } catch {
                    fail("layout", fixture, error.description)
                }
            }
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
