import AtelierCore
import Foundation

/// What `atelier plugins check` found in one plugin folder, offline (decision 915): the manifest's findings, and for each
/// test case under `tests/<case>/feed.csv` (or `feed.tsv`) what the translator made of it.
public struct PluginCheckReport: Sendable, Equatable {
    /// One test case: a feed and, when `expected.jsonl` sits beside it, the products it should translate to.
    public struct Case: Sendable, Equatable {
        public var name: String
        public var rows: Int
        public var products: Int
        public var invalidRows: Int
        public var mappedColumns: [String]
        public var unmappedColumns: [String]
        public var problems: [String]
        /// Whether an `expected.jsonl` was compared.
        public var compared: Bool
        /// The first difference from `expected.jsonl`, naming its line; `nil` when it matches or none was compared.
        public var difference: String?
        /// Whether the case ran a program (decision 967), which has no columns to report.
        public var isProgram = false
    }

    /// Why plugin.json could not be read at all; `nil` when it was.
    public var manifestError: String?
    public var findings: [ManifestFinding]
    public var cases: [Case]

    /// No error finding, no manifest error and no difference from an expected file.
    public var isClean: Bool {
        manifestError == nil && !findings.contains { $0.severity == .error } && !cases.contains { $0.difference != nil }
    }
}

/// The offline check (decision 915): reads files only and makes no request. Offers are stamped with a fixed date, so a
/// test case's expected lines never change with the day it runs.
public enum PluginCheck {
    /// The date every check stamps offers with.
    public static let checkDate = Date(timeIntervalSince1970: 1_797_292_800)

    /// The feed extensions a test case may use.
    static let feedNames = ["feed.csv", "feed.tsv", "feed.json", "feed.xml", "page.html"]

    /// Checks the plugin in `folder`; its test cases are in `cases` when given, else `folder/tests`.
    public static func run(folder: URL, cases casesFolder: URL? = nil) -> PluginCheckReport {
        let manifest: PluginManifest
        do {
            manifest = try PluginManifest.read(try Data(contentsOf: folder.appending(path: "plugin.json")))
        } catch let error as PluginManifestError {
            return PluginCheckReport(manifestError: error.description, findings: [], cases: [])
        } catch {
            return PluginCheckReport(manifestError: "plugin.json could not be read", findings: [], cases: [])
        }
        let findings = PluginManifestValidator.validate(manifest)
        var cases: [PluginCheckReport.Case] = []
        if let feed = manifest.feed, manifest.tier == 1 {
            for name in caseNames(in: casesFolder ?? folder.appending(path: "tests")) {
                let root = (casesFolder ?? folder.appending(path: "tests")).appending(path: name)
                cases.append(check(case: name, in: root, manifest: manifest, feed: feed))
            }
        }
        return PluginCheckReport(manifestError: nil, findings: findings, cases: cases)
    }

    /// The products of a test case as expected-file lines: compact JSON with sorted keys, one product a line.
    public static func expectedLines(
        feedData: Data, manifest: PluginManifest, feed: PluginFeed, isPage: Bool = false
    ) throws -> [String] {
        let result = translate(feedData, manifest: manifest, feed: feed, isPage: isPage)
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try result.products.map { String(decoding: try encoder.encode(CatalogLine.product($0)), as: UTF8.self) }
    }

    /// The feed file of a case folder, if it has one.
    public static func feedFile(in root: URL) -> URL? {
        feedNames.map { root.appending(path: $0) }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The names of the case folders under `folder`, sorted.
    public static func caseNames(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { name in
            !name.hasPrefix(".") && feedFile(in: folder.appending(path: name)) != nil
        }.sorted()
    }

    // MARK: One case

    private static func translate(
        _ data: Data, manifest: PluginManifest, feed: PluginFeed, isPage: Bool = false
    ) -> TranslationResult {
        let gate = URLGate(hosts: manifest.network.hosts)
        if isPage {
            // A saved product page, read as the crawler reads one, at a made-up address on the first host.
            let address = URL(string: "https://\(manifest.network.hosts.first ?? "example.com")/page")!
            let html = String(decoding: data, as: UTF8.self)
            // A plugin that reads the pages the owner sends reads a saved one as a sent page is read (decision 999).
            let reading =
                feed.pages?.from == .user
                ? SentPageReader.read(
                    jsonLD: JSONLDExtractor.blocks(in: html), pageURL: address, manifest: manifest,
                    fetchedAt: checkDate)
                : PageProductReader.read(
                    html: html, pageURL: address, source: manifest.id, fetchedAt: checkDate, gate: gate)
            switch reading {
            case .product(let product): return TranslationResult(products: [product], rows: 1, reachedEnd: true)
            case .none(let why):
                return TranslationResult(problems: ["The page was skipped: \(why)."], rows: 1, invalidRows: 0)
            }
        }
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: manifest.id, fetchedAt: checkDate, gate: gate, redactor: SecretRedactor(secrets: []),
            pageMode: feed.pages != nil)
        accumulator.add(data, maxRecords: PluginCeilings.maxRecords)
        return accumulator.finish(paginationEnded: true)
    }

    private static func check(
        case name: String, in root: URL, manifest: PluginManifest, feed: PluginFeed
    ) -> PluginCheckReport.Case {
        guard let file = feedFile(in: root), let data = try? Data(contentsOf: file) else {
            return .init(
                name: name, rows: 0, products: 0, invalidRows: 0, mappedColumns: [], unmappedColumns: [],
                problems: ["the feed could not be read"], compared: false, difference: nil)
        }
        let isPage = file.lastPathComponent == "page.html"
        let result = translate(data, manifest: manifest, feed: feed, isPage: isPage)
        let header = (feed.format == .csv || feed.format == .tsv) && !isPage ? headerColumns(data, feed: feed) : []
        let unmapped = Set(result.unmappedColumns)
        var report = PluginCheckReport.Case(
            name: name, rows: result.rows, products: result.products.count, invalidRows: result.invalidRows,
            mappedColumns: header.isEmpty ? result.mappedPaths : header.filter { !unmapped.contains($0) },
            unmappedColumns: result.unmappedColumns,
            problems: result.problems, compared: false, difference: nil)
        let expectedFile = root.appending(path: "expected.jsonl")
        if let expected = try? String(contentsOf: expectedFile, encoding: .utf8) {
            report.compared = true
            let wanted = expected.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            let got = (try? expectedLines(feedData: data, manifest: manifest, feed: feed, isPage: isPage)) ?? []
            report.difference = firstDifference(expected: wanted, got: got)
        }
        return report
    }

    private static func headerColumns(_ data: Data, feed: PluginFeed) -> [String] {
        guard var text = String(data: data, encoding: .utf8) else { return [] }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let delimiter = feed.delimiter?.unicodeScalars.first ?? (feed.format == .tsv ? "\t" : ",")
        return FeedCSV.rows(text, delimiter: delimiter).rows.first?.fields.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty } ?? []
    }

    /// The first line where `got` differs from `expected`, in words, or `nil` when they are the same.
    static func firstDifference(expected: [String], got: [String]) -> String? {
        for index in 0..<max(expected.count, got.count) {
            let want = index < expected.count ? expected[index] : nil
            let have = index < got.count ? got[index] : nil
            if want == have { continue }
            switch (want, have) {
            case (let want?, let have?):
                return "line \(index + 1) of expected.jsonl differs. Expected \(brief(want)); got \(brief(have))."
            case (let want?, nil):
                return "line \(index + 1) of expected.jsonl has no product to match: \(brief(want))."
            case (nil, let have?):
                return "the feed makes a product expected.jsonl lacks at line \(index + 1): \(brief(have))."
            case (nil, nil): break
            }
        }
        return nil
    }

    private static func brief(_ line: String) -> String {
        line.count > 160 ? String(line.prefix(160)) + "…" : line
    }
}
