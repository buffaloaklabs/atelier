import Foundation
import Testing

@testable import AtelierStudio

@Suite("CatalogFileName")
struct CatalogFileNameTests {
    static let base = Date(timeIntervalSince1970: 1_797_315_300)  // 2026-12-15 06:15:00 UTC

    @Test func aNameIsUTCAndReadsBack() throws {
        let name = CatalogFileName.name(for: Self.base)
        #expect(name == "20261215-061500.catalog.jsonl")
        #expect(CatalogFileName.date(of: name) == Self.base)
    }

    @Test func namesSortInTimeOrder() {
        let dates = [0.0, 1, 59, 3_600, 86_400, 40_000_000].map { Self.base.addingTimeInterval($0) }
        let names = dates.map(CatalogFileName.name(for:))
        #expect(names == names.sorted())
    }

    @Test func aNameThisSchemeDidNotWriteHasNoDate() {
        for name in [
            "2026-12-01.catalog.jsonl", "x.catalog.jsonl", "20261215-061500.csv", "20261215-06150.catalog.jsonl",
            "20261345-250000.catalog.jsonl", "20261215-061500-1.catalog.jsonl",
        ] {
            #expect(CatalogFileName.date(of: name) == nil, "\(name)")
        }
    }

    @Test func pruneKeepsTheNewestAndOnlyOurFiles() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let dated = (0..<5).map { CatalogFileName.name(for: Self.base.addingTimeInterval(Double($0) * 60)) }
        for name in dated + ["old.csv", "x.catalog.jsonl"] {
            try Data("x".utf8).write(to: folder.appending(path: name))
        }
        #expect(try CatalogFileName.prune(in: folder, keeping: 3) == 2)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == (["old.csv", "x.catalog.jsonl"] + dated.suffix(3)).sorted())
        #expect(try CatalogFileName.prune(in: folder, keeping: 3) == 0)
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "catalog-file-name-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
