import ArgumentParser
import AtelierCore
import AtelierEvals
import AtelierStudio
import Foundation

/// `atelier catalog`: the local model catalog under the data directory (decisions 430 and 441).
public struct CatalogCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "catalog",
        abstract: "List and show the local model catalog's entries, and set paid generation's cap and keys.",
        subcommands: [List.self, Show.self, Settings.self]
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

    /// `atelier catalog settings`.
    public struct Settings: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "settings",
            abstract: "Show or set paid generation's monthly cap and the keys' 1Password references.",
            discussion: """
                Writes the options given to generation.json in the data directory, then prints the settings and this \
                month's spend on generations from the budget ledger. A reference names a 1Password item \
                (op://vault/item/field); the secret itself is never read here. Exit 0; 2 on a usage error.
                """
        )

        @Option(help: "The most paid generation may spend in a calendar month, in US dollars.")
        var monthlyCap: String?

        @Option(help: "The Tripo API key's 1Password reference, op://vault/item/field.")
        var tripoReference: String?

        @Option(help: "The Sketchfab token's 1Password reference, op://vault/item/field.")
        var sketchfabReference: String?

        public init() {}

        public func run() async throws {
            try await execute(console: .standard)
        }

        func execute(console: Console) async throws {
            let data = DataDirectory.url(environment: CommandEnvironment.current.variables)
            var settings = try GenerationSettings.read(dataDirectory: data)
            if monthlyCap != nil || tripoReference != nil || sketchfabReference != nil {
                if let monthlyCap {
                    let text = monthlyCap.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "$", with: "")
                    guard let amount = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), amount >= 0
                    else {
                        throw ValidationError("\(monthlyCap) is not an amount in dollars.")
                    }
                    settings.monthlyCapUSD = amount
                }
                if let tripoReference { settings.tripoKeyReference = tripoReference.isEmpty ? nil : tripoReference }
                if let sketchfabReference {
                    settings.sketchfabTokenReference = sketchfabReference.isEmpty ? nil : sketchfabReference
                }
                do {
                    try settings.write(to: data)
                } catch {
                    throw ValidationError(error.description)
                }
            }
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            let spent = try await ledger.monthSpending(calendar: .current)
            console.output("Monthly cap: \(Money(amount: settings.monthlyCapUSD, currency: "USD").words)")
            console.output("Spent this month: \(Money(amount: spent, currency: "USD").words)")
            console.output("Tripo key: \(settings.tripoKeyReference ?? "not set")")
            console.output("Sketchfab token: \(settings.sketchfabTokenReference ?? "not set")")
        }
    }
}
