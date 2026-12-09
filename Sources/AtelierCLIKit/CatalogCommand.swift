import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

/// `atelier catalog`: the local model catalog under the data directory (decision 430).
public struct CatalogCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "catalog",
        abstract: "List and show the local model catalog's entries.",
        subcommands: [List.self, Show.self]
    )

    public init() {}

    static func catalog() -> LocalProductCatalog {
        LocalProductCatalog(url: LocalProductCatalog.standardURL(environment: CommandEnvironment.current.variables))
    }

    /// One line for an entry: its ID, maker, name, where its model came from, its size and its latest price.
    static func line(_ entry: CatalogEntry) -> String {
        let size =
            entry.dimensions.map {
                "\(Length.feetAndInches($0.width)) × \(Length.feetAndInches($0.depth)) × "
                    + Length.feetAndInches($0.height)
            } ?? "no size"
        let price = entry.latestPrice?.price.words ?? "no price"
        return [entry.id, entry.maker ?? "—", entry.name, entry.provenance.word, size, price].joined(separator: "  ")
    }

    /// `atelier catalog list`.
    public struct List: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List the catalog's entries.",
            discussion: """
                Prints one line per entry: its ID, maker, name, where its model came from (page, library, generated \
                or scan), its size in feet and inches, and the latest price seen; then a line for each entry that does \
                not read. With --json, prints the entries as a JSON array. Exit 0.
                """
        )

        @Flag(help: "Print the entries as JSON.")
        var json = false

        public init() {}

        public func run() async throws {
            try execute(console: .standard)
        }

        func execute(console: Console) throws {
            let (entries, problems) = CatalogCommand.catalog().scan()
            if json {
                let data = try ContractCoding.encoder.encode(entries)
                console.output(String(decoding: data, as: UTF8.self))
            } else if entries.isEmpty {
                console.output("The catalog is empty.")
            } else {
                for entry in entries { console.output(CatalogCommand.line(entry)) }
            }
            for problem in problems { console.error(problem) }
        }
    }

    /// `atelier catalog show <id>`.
    public struct Show: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "show",
            abstract: "Print one catalog entry.",
            discussion: "Prints the entry's entry.json. Exit 2 when it is missing or does not read."
        )

        @Argument(help: "The entry's ID, as `catalog list` prints it.")
        var id: String

        public init() {}

        public func run() async throws {
            try execute(console: .standard)
        }

        func execute(console: Console) throws {
            let entry: CatalogEntry
            do {
                entry = try CatalogCommand.catalog().entry(id: id)
            } catch {
                throw ValidationError(error.description)
            }
            console.output(String(decoding: try ContractCoding.encoder.encode(entry), as: UTF8.self))
        }
    }
}
