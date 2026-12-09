import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The dataset match index and its logs over made-up records (decision 452): no dataset file, and a temporary data
/// directory, never the owner's.
struct DatasetMatchingTests {
    static let records = [
        DatasetRecord(
            dataset: "abo", itemID: "B0MADEUP01", maker: "Northwind Home",
            name: "Northwind Home Made-Up Harbor Sofa, 80\" W, Oat", identifiers: ["asin:B0MADEUP01"],
            modelID: "made-up-sofa-model"),
        DatasetRecord(
            dataset: "abo", itemID: "B0MADEUP02", maker: "Larkspur Supply", name: "Larkspur Supply Pöang-Style Chair",
            identifiers: ["asin:B0MADEUP02", "mpn:larkspursupply:LS200"]),
        DatasetRecord(
            dataset: "abo", itemID: "B0MADEUP03", maker: "Harbor & Pine", name: "Chair like the Made-Up Lounge Chair",
            identifiers: []),
    ]

    @Test func aSharedIdentifierMatches() throws {
        let index = DatasetMatchIndex(records: Self.records)
        let found = index.matches(
            maker: nil, name: nil, identifiers: [try #require(ProductIdentifier(key: "asin:B0MADEUP01"))])
        #expect(
            found == [
                DatasetMatch(
                    dataset: "abo", itemID: "B0MADEUP01", rule: .identifier, identifier: "asin:B0MADEUP01",
                    modelID: "made-up-sofa-model")
            ])
    }

    @Test func makerAndNameMatchInOrderWithAccentsFolded() {
        let index = DatasetMatchIndex(records: Self.records)
        #expect(
            index.matches(maker: "NORTHWIND HOME", name: "Made-Up Harbor Sofa", identifiers: []).map(\.itemID)
                == ["B0MADEUP01"])
        #expect(
            index.matches(maker: "Larkspur Supply", name: "Poang-Style Chair", identifiers: []).map(\.itemID)
                == ["B0MADEUP02"])
        #expect(index.matches(maker: "Northwind Home", name: "Sofa Harbor", identifiers: []).isEmpty)
    }

    @Test func aLookAlikeOrAnotherMakerNeverMatches() {
        let index = DatasetMatchIndex(records: Self.records)
        #expect(index.matches(maker: "Northwind Home", name: "Made-Up Lounge Chair", identifiers: []).isEmpty)
        #expect(index.matches(maker: "Larkspur Supply", name: "Made-Up Harbor Sofa", identifiers: []).isEmpty)
    }

    @Test func aRecordMatchesOnceThoughBothRulesHold() throws {
        let index = DatasetMatchIndex(records: Self.records)
        let found = index.matches(
            maker: "Larkspur Supply", name: "Pöang-Style Chair",
            identifiers: [try #require(ProductIdentifier(key: "asin:B0MADEUP02"))])
        #expect(found.map(\.rule) == [.identifier])
    }

    @Test func lookupsAndMatchesAreLoggedAndReported() async throws {
        let data = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: data) }
        try DatasetMatchIndex.write(Self.records, to: DatasetMatchIndex.indexURL(dataDirectory: data, dataset: "abo"))
        let lookup = LocalDatasetLookup(dataDirectory: data)
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        await lookup.lookUp(
            ProductListing(
                name: "Made-Up Harbor Sofa", maker: "Northwind Home", productURL: "https://shop.example.com/a"),
            at: date)
        await lookup.lookUp(
            ProductListing(name: "Made-Up Ottoman", maker: "Northwind Home", productURL: "https://shop.example.com/b"),
            at: date)
        let folder = LocalDatasetLookup.logFolder(dataDirectory: data)
        let matches = try String(
            contentsOf: folder.appending(path: LocalDatasetLookup.matchesFileName), encoding: .utf8)
        #expect(matches.split(separator: "\n").count == 1)
        #expect(matches.contains("\"itemID\":\"B0MADEUP01\""))
        #expect(matches.contains("\"rule\":\"makerAndName\""))
        #expect(matches.contains("\"modelID\":\"made-up-sofa-model\""))
        let report = try LocalDatasetLookup.report(dataDirectory: data)
        #expect(report.lookups == 2)
        #expect(
            report.lines == [
                "Imports looked up: 2",
                "abo: 1 of 2 imports matched (50.0%), 1 matching records; "
                    + "1 matched a record with a model (50.0%), 1 such records",
            ])
    }

    /// The logs sit beside the datasets, never in `catalog/`, and a line of the index that cannot be read is skipped
    /// and named while the rest still match (the review's M7).
    @Test func aBadIndexLineIsSkippedAndNamed() async throws {
        let data = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: data) }
        let url = DatasetMatchIndex.indexURL(dataDirectory: data, dataset: "abo")
        try DatasetMatchIndex.write(Self.records, to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{ not a record\n".utf8))
        try handle.close()
        let index = try #require(try DatasetMatchIndex.load(dataDirectory: data))
        #expect(index.recordCount == Self.records.count)
        #expect(index.problems == ["abo/index.jsonl line \(Self.records.count + 1)"])
        await LocalDatasetLookup(dataDirectory: data).lookUp(
            ProductListing(
                name: "Made-Up Harbor Sofa", maker: "Northwind Home", productURL: "https://shop.example.com/a"),
            at: Date())
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: "catalog").path))
        #expect(try LocalDatasetLookup.report(dataDirectory: data).lookups == 1)
    }

    @Test func withNoIndexNothingIsLogged() async throws {
        let data = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: data) }
        await LocalDatasetLookup(dataDirectory: data).lookUp(
            ProductListing(
                name: "Made-Up Harbor Sofa", maker: "Northwind Home", productURL: "https://shop.example.com/a"),
            at: Date())
        #expect(!FileManager.default.fileExists(atPath: LocalDatasetLookup.logFolder(dataDirectory: data).path))
        #expect(try LocalDatasetLookup.report(dataDirectory: data).lines == ["Imports looked up: 0"])
    }
}
