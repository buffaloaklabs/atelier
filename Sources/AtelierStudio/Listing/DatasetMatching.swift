import AtelierCore
import Foundation
import Synchronization

/// One product in a dataset's metadata, as the match index keeps it (decision 452): the dataset, its item ID, the
/// maker and name in the dataset's words, and the identifiers' keys. Never a model, a photo or a link to one.
public struct DatasetRecord: Codable, Sendable, Equatable {
    public var dataset: String
    public var itemID: String
    public var maker: String?
    public var name: String?
    public var identifiers: [String]
    /// The dataset's own ID for the item's 3D model, when it has one (ABO's `3dmodel_id`): recorded so a match tells
    /// whether the dataset has a model for the product, and never used to fetch it.
    public var modelID: String?

    public init(
        dataset: String, itemID: String, maker: String?, name: String?, identifiers: [String], modelID: String? = nil
    ) {
        self.dataset = dataset
        self.itemID = itemID
        self.maker = maker
        self.name = name
        self.identifiers = identifiers
        self.modelID = modelID
    }
}

/// How a product matched a dataset's record.
public enum DatasetMatchRule: String, Codable, Sendable, Equatable {
    /// They share an identifier: a GTIN, the maker's part number, or an ASIN.
    case identifier
    /// The maker matches and every word of the product's name appears in the record's name, in order, after folding
    /// case and accents.
    case makerAndName
}

/// A dataset record that matched a product.
public struct DatasetMatch: Codable, Sendable, Equatable {
    public var dataset: String
    public var itemID: String
    public var rule: DatasetMatchRule
    /// The identifier's key they share, for `.identifier`.
    public var identifier: String?
    /// The record's model ID, when the dataset has a model for it.
    public var modelID: String?

    public init(
        dataset: String, itemID: String, rule: DatasetMatchRule, identifier: String? = nil, modelID: String? = nil
    ) {
        self.dataset = dataset
        self.itemID = itemID
        self.rule = rule
        self.identifier = identifier
        self.modelID = modelID
    }
}

/// Text as the exact rule compares it: lowercased, accents folded, split into words of letters and digits.
public enum DatasetText {
    public static func words(_ text: String) -> [String] {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .lowercased()
        .split { !$0.isLetter && !$0.isNumber }
        .map(String.init)
    }

    /// The maker as one key: its words run together, so "Harbor & Pine" and "Harbor and Pine" differ but
    /// "HARBOR-PINE" and "Harbor Pine" agree.
    public static func makerKey(_ maker: String) -> String {
        words(maker).filter { $0 != "and" }.joined()
    }

    /// Whether every word of `needle` appears in `haystack`, in order.
    public static func appearsInOrder(_ needle: [String], in haystack: [String]) -> Bool {
        guard !needle.isEmpty else { return false }
        var index = haystack.startIndex
        for word in needle {
            guard let found = haystack[index...].firstIndex(of: word) else { return false }
            index = haystack.index(after: found)
        }
        return true
    }
}

/// The datasets' records, found by identifier and by maker (decision 452). Built by `atelier catalog datasets index`
/// from metadata the owner downloads into `ATELIER_DATA_DIR/datasets/<name>/`, and kept there as `index.jsonl`.
public struct DatasetMatchIndex: Sendable {
    public static let indexFileName = "index.jsonl"

    public let datasets: [String]
    public let recordCount: Int
    /// The index lines that could not be read, each "<dataset>/index.jsonl line <n>"; those lines are skipped.
    public var problems: [String] = []
    private let byIdentifier: [String: [DatasetRecord]]
    private let byMaker: [String: [(words: [String], record: DatasetRecord)]]

    public init(records: [DatasetRecord]) {
        var byIdentifier: [String: [DatasetRecord]] = [:]
        var byMaker: [String: [(words: [String], record: DatasetRecord)]] = [:]
        var datasets: Set<String> = []
        for record in records {
            datasets.insert(record.dataset)
            for key in record.identifiers { byIdentifier[key, default: []].append(record) }
            if let maker = record.maker, let name = record.name {
                let key = DatasetText.makerKey(maker)
                if !key.isEmpty { byMaker[key, default: []].append((DatasetText.words(name), record)) }
            }
        }
        self.datasets = datasets.sorted()
        recordCount = records.count
        self.byIdentifier = byIdentifier
        self.byMaker = byMaker
    }

    /// Every record matching the product, at most one per record: by a shared identifier first, else by maker and
    /// name.
    public func matches(maker: String?, name: String?, identifiers: [ProductIdentifier]) -> [DatasetMatch] {
        var found: [DatasetMatch] = []
        var seen: Set<String> = []
        for identifier in identifiers {
            for record in byIdentifier[identifier.key] ?? []
            where seen.insert(record.dataset + "/" + record.itemID).inserted {
                found.append(
                    DatasetMatch(
                        dataset: record.dataset, itemID: record.itemID, rule: .identifier, identifier: identifier.key,
                        modelID: record.modelID))
            }
        }
        if let maker, let name {
            let words = DatasetText.words(name)
            for entry in byMaker[DatasetText.makerKey(maker)] ?? []
            where DatasetText.appearsInOrder(words, in: entry.words)
                && seen.insert(entry.record.dataset + "/" + entry.record.itemID).inserted
            {
                found.append(
                    DatasetMatch(
                        dataset: entry.record.dataset, itemID: entry.record.itemID, rule: .makerAndName,
                        modelID: entry.record.modelID))
            }
        }
        return found
    }

    public static func folder(dataDirectory: URL) -> URL {
        dataDirectory.appending(path: "datasets", directoryHint: .isDirectory)
    }

    public static func indexURL(dataDirectory: URL, dataset: String) -> URL {
        folder(dataDirectory: dataDirectory).appending(path: dataset).appending(path: indexFileName)
    }

    /// The index of every dataset with an `index.jsonl` under `ATELIER_DATA_DIR/datasets/`, or `nil` when none has one.
    public static func load(dataDirectory: URL) throws -> DatasetMatchIndex? {
        let root = folder(dataDirectory: dataDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        var records: [DatasetRecord] = []
        var problems: [String] = []
        var any = false
        for name in names.sorted() {
            let url = root.appending(path: name).appending(path: indexFileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            any = true
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            // Lines are split keeping empty ones, so a problem names the line a text editor shows.
            for (number, line) in data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
                .enumerated() where !line.isEmpty
            {
                if let record = try? decoder.decode(DatasetRecord.self, from: Data(line)) {
                    records.append(record)
                } else {
                    problems.append("\(name)/\(indexFileName) line \(number + 1)")
                }
            }
        }
        guard any else { return nil }
        var index = DatasetMatchIndex(records: records)
        index.problems = problems
        return index
    }

    /// Writes `records` as one JSON object per line, atomically.
    public static func write(_ records: [DatasetRecord], to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = Data()
        for record in records {
            data.append(try encoder.encode(record))
            data.append(UInt8(ascii: "\n"))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}

/// Looks a read product up in the datasets and records what matched (decision 452): measurement only, never shown.
public protocol DatasetLooking: Sendable {
    func lookUp(_ listing: ProductListing, at date: Date) async
}

/// One product looked up, as `dataset-lookups.jsonl` keeps it, and each match as `dataset-matches.jsonl` keeps it.
public struct DatasetLogLine: Codable, Sendable, Equatable {
    public struct Product: Codable, Sendable, Equatable {
        public var name: String?
        public var maker: String?
        public var identifiers: [String]
        public var productURL: String
    }

    /// The lookup's ID, which its matches carry too.
    public var lookup: String
    public var date: Date
    public var product: Product
    /// For a lookup: the datasets searched. For a match: its dataset alone.
    public var datasets: [String]
    /// For a match only.
    public var itemID: String?
    public var rule: DatasetMatchRule?
    public var identifier: String?
    /// For a match: the record's model ID, when the dataset has a model for it.
    public var modelID: String?
}

/// The match index under a data directory, loaded once when first needed, and the logs under its `catalog/`.
public final class LocalDatasetLookup: DatasetLooking {
    public static let lookupsFileName = "dataset-lookups.jsonl"
    public static let matchesFileName = "dataset-matches.jsonl"

    private let dataDirectory: URL
    private let index = Mutex<DatasetMatchIndex??>(nil)

    public init(dataDirectory: URL) {
        self.dataDirectory = dataDirectory
    }

    /// `ATELIER_DATA_DIR/datasets/`, beside the datasets, never inside `catalog/`, whose every item is an entry
    /// (the review's M7).
    public static func logFolder(dataDirectory: URL) -> URL {
        DatasetMatchIndex.folder(dataDirectory: dataDirectory)
    }

    /// The index, loaded once; an index file that cannot be read at all is tried again on the next lookup, and its
    /// lines that cannot be read are skipped and named by `atelier catalog datasets report`.
    private func loadedIndex() -> DatasetMatchIndex? {
        index.withLock { cached in
            if let cached { return cached }
            guard let loaded = try? DatasetMatchIndex.load(dataDirectory: dataDirectory) else { return nil }
            cached = .some(loaded)
            return loaded
        }
    }

    /// With an index, appends the lookup and one line per match; with none, does nothing. A failure to write is
    /// dropped, since this is measurement only.
    public func lookUp(_ listing: ProductListing, at date: Date) async {
        guard let index = loadedIndex() else { return }
        let product = DatasetLogLine.Product(
            name: listing.name, maker: listing.maker, identifiers: listing.identifiers.map(\.key),
            productURL: listing.productURL)
        let matches = index.matches(maker: listing.maker, name: listing.name, identifiers: listing.identifiers)
        let folder = Self.logFolder(dataDirectory: dataDirectory)
        let lookup = UUID().uuidString
        try? Self.append(
            [DatasetLogLine(lookup: lookup, date: date, product: product, datasets: index.datasets)],
            to: folder.appending(path: Self.lookupsFileName))
        guard !matches.isEmpty else { return }
        try? Self.append(
            matches.map {
                DatasetLogLine(
                    lookup: lookup, date: date, product: product, datasets: [$0.dataset], itemID: $0.itemID,
                    rule: $0.rule, identifier: $0.identifier, modelID: $0.modelID)
            }, to: folder.appending(path: Self.matchesFileName))
    }

    static var lineEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func append(_ lines: [DatasetLogLine], to url: URL) throws {
        var data = Data()
        for line in lines {
            data.append(try lineEncoder.encode(line))
            data.append(UInt8(ascii: "\n"))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /// The lookups and matches the logs hold: per dataset, the matches and the products matched.
    public static func report(dataDirectory: URL) throws -> DatasetReport {
        let folder = logFolder(dataDirectory: dataDirectory)
        func lines(_ name: String) throws -> [DatasetLogLine] {
            let url = folder.appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { return [] }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            // A line cut short by a crash is skipped.
            return Data(try Data(contentsOf: url)).split(separator: UInt8(ascii: "\n")).compactMap {
                try? decoder.decode(DatasetLogLine.self, from: Data($0))
            }
        }
        let lookups = try lines(lookupsFileName)
        let matches = try lines(matchesFileName)
        var perDataset: [String: DatasetReport.Count] = [:]
        for lookup in lookups {
            for dataset in lookup.datasets { perDataset[dataset, default: .init()].lookups += 1 }
        }
        var matchedProducts: [String: Set<String>] = [:]
        var matchedWithModel: [String: Set<String>] = [:]
        for match in matches {
            guard let dataset = match.datasets.first else { continue }
            perDataset[dataset, default: .init()].matches += 1
            matchedProducts[dataset, default: []].insert(match.lookup)
            if match.modelID != nil {
                perDataset[dataset, default: .init()].matchesWithModel += 1
                matchedWithModel[dataset, default: []].insert(match.lookup)
            }
        }
        for (dataset, products) in matchedProducts {
            perDataset[dataset, default: .init()].importsMatched = products.count
        }
        for (dataset, products) in matchedWithModel {
            perDataset[dataset, default: .init()].importsMatchedWithModel = products.count
        }
        return DatasetReport(lookups: lookups.count, perDataset: perDataset)
    }
}

/// What `atelier catalog datasets report` prints.
public struct DatasetReport: Sendable, Equatable {
    public struct Count: Sendable, Equatable {
        public var lookups = 0
        public var importsMatched = 0
        public var matches = 0
        /// Imports with a match whose record has a model, and those matching records.
        public var importsMatchedWithModel = 0
        public var matchesWithModel = 0
    }

    public var lookups: Int
    public var perDataset: [String: Count]

    /// One line per dataset: its imports looked up, those with a match, the rate and the matches.
    public var lines: [String] {
        ["Imports looked up: \(lookups)"]
            + perDataset.keys.sorted().map { dataset in
                let count = perDataset[dataset]!
                let rate = count.lookups == 0 ? 0 : Double(count.importsMatched) / Double(count.lookups) * 100
                let withModel =
                    count.lookups == 0 ? 0 : Double(count.importsMatchedWithModel) / Double(count.lookups) * 100
                return "\(dataset): \(count.importsMatched) of \(count.lookups) imports matched "
                    + "(\(String(format: "%.1f", rate))%), \(count.matches) matching records; "
                    + "\(count.importsMatchedWithModel) matched a record with a model "
                    + "(\(String(format: "%.1f", withModel))%), \(count.matchesWithModel) such records"
            }
    }
}

/// A lookup that only remembers the products it was given, for tests and the scripted services: no index is read and
/// nothing is logged.
public final class RecordingDatasetLookup: DatasetLooking {
    private let looked = Mutex<[ProductListing]>([])

    public init() {}

    /// The products looked up, in order.
    public var listings: [ProductListing] { looked.withLock { $0 } }
    /// Their names, in order.
    public var names: [String?] { listings.map(\.name) }

    public func lookUp(_ listing: ProductListing, at date: Date) async {
        looked.withLock { $0.append(listing) }
    }
}
