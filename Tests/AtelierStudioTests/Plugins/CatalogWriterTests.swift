import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("CatalogWriter")
struct CatalogWriterTests {
    static let header = CatalogHeader(
        source: "example-feed", termsVersion: "2026-12-01", complete: true,
        terms: CatalogTerms(mayStoreProducts: true, mayKeepPhotos: true, mayKeepModels: false, mayShowInApp: true),
        fetchedAt: Date(timeIntervalSince1970: 1_797_315_300))
    static let products = (1...3).map {
        CatalogProduct(
            source: "example-feed", itemID: "A\($0)", name: "Example Sofa \($0)",
            pageURL: "https://shop.example.com/p/\($0)",
            dimensions: FeedDimensionsText(width: "84 in"),
            offers: [
                CatalogOffer(amount: "1899.00", currency: "USD", seenAt: Date(timeIntervalSince1970: 1_797_315_300))
            ],
            photos: [CatalogMedia(url: "https://img.example.com/\($0).jpg")])
    }

    @Test func aFileReadsBackAndHasStableBytes() throws {
        let data = try CatalogWriter.encode(header: Self.header, products: Self.products)
        #expect(try CatalogWriter.encode(header: Self.header, products: Self.products) == data)
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        #expect(lines.count == 5 && lines.last == "")
        #expect(lines[0].hasPrefix("{\"complete\":true"))
        #expect(!text.contains("\\/"))
        let read = CatalogReader.read(data, expectedSource: "example-feed")
        #expect(read.header == Self.header && read.products == Self.products && read.problems.isEmpty)
    }

    @Test func writeReplacesAtomicallyAndLeavesNoTemporaryFile() throws {
        let folder = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "20261215-061500.catalog.jsonl")
        try CatalogWriter.write(Data("first".utf8), to: file)
        try CatalogWriter.write(Data("second".utf8), to: file)
        #expect(try Data(contentsOf: file) == Data("second".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [file.lastPathComponent])
    }

    @Test func aFailingWriteLeavesNoPartialCatalogFile() throws {
        let folder = try pluginTestFolder()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: (any Error).self) {
            try CatalogWriter.write(Data("x".utf8), to: folder.appending(path: "a.catalog.jsonl"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
