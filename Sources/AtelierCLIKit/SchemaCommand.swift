import ArgumentParser
import AtelierCore
import Foundation

/// `atelier schema`: writes the contract JSON Schemas, or checks that a directory holds the current ones.
public struct SchemaCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "schema",
        abstract: "Write the contracts' JSON Schemas, or check that checked-in ones are current."
    )

    @Option(help: "Write one <Contract>.schema.json file per contract into this directory.")
    var output: String?

    @Option(help: "Exit non-zero and name the files in this directory that differ from the generated schemas.")
    var check: String?

    public init() {}

    public func validate() throws {
        guard (output == nil) != (check == nil) else {
            throw ValidationError("Pass exactly one of --output <dir> or --check <dir>.")
        }
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing its report to `output` and problems to `errors`.
    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        if let output {
            let directory = URL(fileURLWithPath: output)
            try SchemaCommand.write(to: directory)
            print("Wrote \(ContractSchemas.all.count) schemas to \(directory.path)", to: &standardOutput)
        } else if let check {
            let differences = try SchemaCommand.differences(in: URL(fileURLWithPath: check))
            guard differences.isEmpty else {
                print("Schemas in \(check) are not current; run `just schema`:", to: &errors)
                for difference in differences {
                    print("  \(difference)", to: &errors)
                }
                throw ExitCode.failure
            }
            print("Schemas in \(check) are current.", to: &standardOutput)
        }
    }

    /// Writes every generated schema file into `directory`, creating it if needed.
    static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in ContractSchemas.files() {
            try file.data.write(to: directory.appendingPathComponent(file.name), options: .atomic)
        }
    }

    /// The schema files in `directory` that are missing, differ from the generated ones, or are not generated at
    /// all, each with the reason in parentheses, sorted by file name.
    static func differences(in directory: URL) throws -> [String] {
        let generated = ContractSchemas.files()
        var differences: [String] = []
        for file in generated {
            let url = directory.appendingPathComponent(file.name)
            guard let existing = try? Data(contentsOf: url) else {
                differences.append("\(file.name) (missing)")
                continue
            }
            if existing != file.data {
                differences.append("\(file.name) (differs)")
            }
        }
        let names = Set(generated.map(\.name))
        let present = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in present where name.hasSuffix(".schema.json") && !names.contains(name) {
            differences.append("\(name) (not generated)")
        }
        return differences.sorted()
    }
}

/// Standard output as a `TextOutputStream`, for `print(_:to:)`.
struct StandardOutput: TextOutputStream {
    mutating func write(_ string: String) {
        FileHandle.standardOutput.write(Data(string.utf8))
    }
}

/// Standard error as a `TextOutputStream`, for `print(_:to:)`.
struct StandardError: TextOutputStream {
    mutating func write(_ string: String) {
        FileHandle.standardError.write(Data(string.utf8))
    }
}
