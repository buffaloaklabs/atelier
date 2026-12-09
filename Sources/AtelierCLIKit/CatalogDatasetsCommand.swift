import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierListing
#endif

extension CatalogCommand {
    /// `atelier catalog datasets`: the dataset match index, measurement only (decision 452).
    public struct Datasets: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "datasets",
            abstract: "Index the datasets' metadata and report how often imports match them.",
            discussion: """
                Measurement only: a match is recorded, never shown, and no dataset's model is downloaded, shown or \
                used. The owner downloads each dataset's metadata into the data directory's datasets/<name>/ folder.
                """,
            subcommands: [Index.self, Report.self]
        )

        public init() {}

        /// `atelier catalog datasets index`.
        public struct Index: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "index",
                abstract: "Build the match index from the datasets' metadata in the data directory.",
                discussion: """
                    Reads Amazon Berkeley Objects' listings_*.json.gz files from anywhere under datasets/abo/ in the \
                    data directory (CC BY 4.0, credited to Amazon.com) and writes datasets/abo/index.jsonl: each \
                    listing's item ID (an ASIN), brand, item name, model number and 3D model ID, nothing else; the \
                    model is never fetched. Downloads nothing. \
                    Exit 0; 1 when a file does not read; 2 when there is no metadata to index.
                    """
            )

            public init() {}

            public func run() async throws {
                try await execute(console: .standard)
            }

            func execute(console: Console) async throws {
                #if os(macOS)
                    let data = DataDirectory.url(environment: CommandEnvironment.current.variables)
                    let folder = DatasetMatchIndex.folder(dataDirectory: data).appending(
                        path: ABOMetadataIndexer.dataset)
                    guard !ABOMetadataIndexer.listingFiles(under: folder).isEmpty else {
                        console.error(
                            "No listings_*.json.gz files are under \(folder.path). Download abo-listings.tar from "
                                + "Amazon Berkeley Objects and unpack it there.")
                        throw ExitCode(2)
                    }
                    let result: ABOMetadataIndexer.Result
                    do {
                        result = try ABOMetadataIndexer.read(folder: folder)
                        try DatasetMatchIndex.write(
                            result.records,
                            to: DatasetMatchIndex.indexURL(dataDirectory: data, dataset: ABOMetadataIndexer.dataset))
                    } catch {
                        console.error("The ABO metadata could not be indexed: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                    let identified = result.records.filter { !$0.identifiers.isEmpty }.count
                    let named = result.records.filter { $0.maker != nil && $0.name != nil }.count
                    let modeled = result.records.filter { $0.modelID != nil }.count
                    console.output(
                        "abo: \(result.files) files, \(result.listings) listings, \(result.records.count) products "
                            + "indexed (\(identified) with an identifier, \(named) with a brand and a name, \(modeled) with a model)."
                    )
                #else
                    console.error("Indexing datasets needs macOS.")
                    throw ExitCode(2)
                #endif
            }
        }

        /// `atelier catalog datasets report`.
        public struct Report: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "report",
                abstract: "Print how many imports were looked up and how many matched each dataset.",
                discussion: """
                    Reads datasets/dataset-lookups.jsonl and datasets/dataset-matches.jsonl in the data directory and \
                    prints the imports looked up, and per dataset the imports that matched, the rate and the matching \
                    records, then the same for records with a 3D model, and any index line that could not be read. \
                    Exit 0.
                    """
            )

            public init() {}

            public func run() async throws {
                try await execute(console: .standard)
            }

            func execute(console: Console) async throws {
                let data = DataDirectory.url(environment: CommandEnvironment.current.variables)
                let report: DatasetReport
                do {
                    report = try LocalDatasetLookup.report(dataDirectory: data)
                } catch {
                    console.error("The dataset logs could not be read: \(error.localizedDescription)")
                    throw ExitCode(1)
                }
                for line in report.lines { console.output(line) }
                if let index = try? DatasetMatchIndex.load(dataDirectory: data) {
                    for problem in index.problems { console.output("\(problem) could not be read and is skipped.") }
                }
            }
        }
    }
}
