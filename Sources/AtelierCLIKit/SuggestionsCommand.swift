import ArgumentParser
import AtelierCore
import AtelierEvals
import Foundation

#if os(macOS)
    import AtelierListing
#endif

/// `atelier suggestions`: suggesting real products for a room's items. Phase 0 is the bake-off alone (decisions 780
/// to 787); `pcc` runs only through the signed CLI, `just suggestions …`.
public struct SuggestionsCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "suggestions",
        abstract: "Suggest real products for a room's items; for now, the bake-off that decides how.",
        subcommands: [Bakeoff.self]
    )

    public init() {}

    /// `atelier suggestions bakeoff`.
    public struct Bakeoff: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "bakeoff",
            abstract: "Measure whether Apple's models can judge products' style, against ABO's labels and the owner's.",
            discussion: """
                Reads Amazon Berkeley Objects from the data directory's datasets/abo/ (listings CC BY 4.0, credited to \
                Amazon.com; the owner downloads them and abo-images-small) and writes everything under \
                suggestions/bakeoff/. Nothing from ABO reaches the studio or the catalog (decision 780).
                """,
            subcommands: [Count.self, Sample.self]
        )

        public init() {}

        /// Parses `arguments` as a bake-off subcommand and runs it, writing to `console`: the tests' way in.
        static func execute(_ arguments: [String], console: Console) async throws {
            let command = try parseAsRoot(arguments)
            switch command {
            case let count as Count: try count.execute(console: console)
            case let sample as Sample: try sample.execute(console: console)
            default: throw ArgumentParser.ValidationError("Name a bake-off command.")
            }
        }

        /// The bake-off's folder in the current environment's data directory.
        static var folder: BakeoffFolder {
            BakeoffFolder(dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables))
        }

        /// Every `amazon.com` listing in the ABO folder; exit 2 when there is none to read, 1 when it does not read.
        static func listings(_ folder: BakeoffFolder, console: Console) throws -> [BakeoffListing] {
            #if os(macOS)
                guard !ABOMetadataIndexer.listingFiles(under: folder.abo.appending(path: "listings")).isEmpty else {
                    console.error(
                        "No listings_*.json.gz files are under \(folder.abo.path)/listings. Download abo-listings.tar "
                            + "and abo-images-small from Amazon Berkeley Objects and unpack them in datasets/abo.")
                    throw ExitCode(2)
                }
                do {
                    return try ABOBakeoffReader.read(abo: folder.abo)
                } catch {
                    console.error("ABO could not be read: \(error.localizedDescription)")
                    throw ExitCode(1)
                }
            #else
                console.error("The bake-off reads ABO only on macOS.")
                throw ExitCode(2)
            #endif
        }

        /// `atelier suggestions bakeoff count`.
        public struct Count: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "count",
                abstract: "Count ABO's furniture listings with a style, a size and a photo, by kind.",
                discussion: """
                    Prints counts only: per candidate kind and per furniture product type, the listings, those with a \
                    style, a parseable size and a photo, and those the sample may draw; then per kind its most common \
                    style values and the profile the style table maps each to. Writes suggestions/bakeoff/counts.json. \
                    Exit 0; 1 when ABO does not read; 2 when there is no ABO folder.
                    """
            )

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                let listings = try Bakeoff.listings(folder, console: console)
                let counts = BakeoffCounts(listings: listings)
                try folder.write(counts, to: folder.counts)
                console.output("\(counts.listings) amazon.com listings.")
                console.output("")
                console.output(
                    "Kind: listings, with a style, with a size, with a photo, eligible, eligible with a style")
                for row in counts.kinds { console.output(Self.line(row)) }
                console.output("")
                console.output("Furniture product types:")
                let furniture = Set(ABOKindTable.furnitureTypes)
                for row in counts.productTypes where furniture.contains(row.name) { console.output(Self.line(row)) }
                for row in counts.kinds {
                    console.output("")
                    console.output("Styles of \(row.name):")
                    for style in counts.styles[row.name, default: []].prefix(15) {
                        console.output("  \(style.style): \(style.count) → \(style.profileID ?? "no profile")")
                    }
                }
                console.output("")
                console.output("Wrote \(folder.counts.path).")
            }

            static func line(_ row: BakeoffCounts.Row) -> String {
                "  \(row.name): \(row.listings), \(row.withStyle), \(row.withSize), \(row.withPhoto), \(row.eligible), "
                    + "\(row.eligibleWithStyle)"
            }
        }

        /// `atelier suggestions bakeoff sample`.
        public struct Sample: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "sample",
                abstract: "Draw the labeled sample and the throughput set, and copy their photos.",
                discussion: """
                    Draws 240 products, eight kinds of thirty, from the listings with a candidate kind, a photo and a \
                    parseable size, and up to 1,000 more for the sustained run; writes suggestions/bakeoff/sample.json \
                    and throughput.json and copies each photo into photos/. Refuses to replace an existing sample \
                    without --replace, since the owner's labels key on it. Exit 0; 1 when ABO or a photo does not \
                    read; 2 when there is no ABO folder or a sample exists.
                    """
            )

            @Option(help: "The seed the sample is drawn with.")
            var seed: UInt64 = 1

            @Flag(help: "Replace an existing sample, which the owner's labels key on.")
            var replace = false

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                if !replace, FileManager.default.fileExists(atPath: folder.sample.path) {
                    console.error(
                        "\(folder.sample.path) exists, and the owner's labels key on it. Pass --replace to draw "
                            + "another.")
                    throw ExitCode(2)
                }
                let listings = try Bakeoff.listings(folder, console: console)
                let sample = BakeoffSample.draw(from: listings, seed: seed)
                let throughput = BakeoffSample.throughputSet(from: listings, excluding: sample, seed: seed)
                #if os(macOS)
                    guard let photoRoot = ABOBakeoffReader.photoRoot(abo: folder.abo) else {
                        console.error("No images are under \(folder.abo.path)/images.")
                        throw ExitCode(2)
                    }
                    do {
                        try FileManager.default.createDirectory(at: folder.photos, withIntermediateDirectories: true)
                        for listing in sample.products.map(\.listing) + throughput {
                            guard let path = listing.photoPath else { continue }
                            let target = folder.photo(of: listing)
                            try? FileManager.default.removeItem(at: target)
                            try FileManager.default.copyItem(at: photoRoot.appending(path: path), to: target)
                        }
                        try folder.write(sample, to: folder.sample)
                        try folder.write(throughput, to: folder.throughput)
                    } catch {
                        console.error("The sample could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                #endif
                console.output("Seed \(seed): \(sample.products.count) products in \(sample.kinds.count) kinds.")
                for kind in sample.kinds {
                    let products = sample.products.filter { $0.kind == kind }
                    let unstyled = products.filter { $0.listing.styles.isEmpty }.count
                    console.output("  \(kind.rawValue): \(products.count) (\(unstyled) with no style)")
                }
                console.output("Throughput set: \(throughput.count) listings.")
                console.output("Wrote \(folder.sample.path) and \(folder.throughput.path), and the photos.")
            }
        }
    }
}
