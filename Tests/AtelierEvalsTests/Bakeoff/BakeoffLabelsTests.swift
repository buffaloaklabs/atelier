import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

/// Importing the owner's labels (decision 783), from made-up exports.
struct BakeoffLabelsTests {
    private let sample = BakeoffTestSupport.sample
    private static let profileIDs = Set(BakeoffTestSupport.profiles.map(\.id))

    /// Writes `labels` as the page exports them and imports the file.
    @discardableResult
    static func importing(
        _ labels: [LabelExport], folder: BakeoffFolder, sample: BakeoffSample
    ) throws -> BakeoffLabels.ImportSummary {
        let file = folder.dataDirectory.appending(path: "export-\(UUID().uuidString).json")
        try ContractCoding.encoder.encode(labels).write(to: file)
        return try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: profileIDs)
    }

    private func item(_ order: Int) -> String {
        sample.products.first { $0.labelOrder == order }!.listing.itemID
    }

    @Test func importKeepsTheNewerLabel() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let early = Date(timeIntervalSince1970: 1_796_000_000)
        let late = early.addingTimeInterval(600)
        let first = try Self.importing(
            [LabelExport(itemID: item(0), bestFit: "japandi", taste: .wouldConsider, notes: "", labeledAt: late)],
            folder: folder, sample: sample)
        #expect(first == .init(added: 1, replaced: 0, unchanged: 0))
        // An older export of the same product does not replace it.
        let older = try Self.importing(
            [LabelExport(itemID: item(0), bestFit: "none", taste: .wouldNot, notes: "", labeledAt: early)],
            folder: folder, sample: sample)
        #expect(older == .init(added: 0, replaced: 0, unchanged: 1))
        #expect(try BakeoffLabels.load(folder)[item(0)]?.bestFit == "japandi")
        // A newer one does.
        let newer = try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "none", taste: .neutral, notes: "changed my mind",
                    labeledAt: late.addingTimeInterval(60))
            ], folder: folder, sample: sample)
        #expect(newer == .init(added: 0, replaced: 1, unchanged: 0))
        let label = try #require(try BakeoffLabels.load(folder)[item(0)])
        #expect(label.bestFit == nil)
        #expect(label.taste == .neutral)
        #expect(label.notes == "changed my mind")
    }

    @Test func importKeepsLabelsMissingFromALaterExport() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        try Self.importing(
            [
                LabelExport(itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: now),
                LabelExport(itemID: item(1), bestFit: "mid-century-modern", taste: .neutral, notes: "", labeledAt: now),
            ], folder: folder, sample: sample)
        // The browser lost the first two; a later export holds only the third.
        try Self.importing(
            [LabelExport(itemID: item(2), bestFit: "made-up-personal", taste: .wouldNot, notes: "", labeledAt: now)],
            folder: folder, sample: sample)
        let labels = try BakeoffLabels.load(folder)
        #expect(labels.count == 3)
        #expect(labels[item(1)]?.bestFit == "mid-century-modern")
        #expect(labels[item(2)]?.bestFit == "made-up-personal")
    }

    @Test func importRefusesAnUnknownProduct() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        #expect(throws: BakeoffLabelsError.unknownProduct(itemID: "B0NOTSAMPLED")) {
            try Self.importing(
                [
                    LabelExport(itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: Date()),
                    LabelExport(
                        itemID: "B0NOTSAMPLED", bestFit: "japandi", taste: .neutral, notes: "", labeledAt: Date()),
                ], folder: folder, sample: sample)
        }
        // Nothing of a refused file is kept.
        #expect(try BakeoffLabels.load(folder).isEmpty)
    }

    @Test func importRefusesATasteMarkWithoutABestFit() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        #expect(throws: BakeoffLabelsError.self) {
            try Self.importing(
                [
                    {
                        var damaged = LabelExport(
                            itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: Date())
                        damaged.bestFit = nil
                        return damaged
                    }()
                ], folder: folder, sample: sample)
        }
        #expect(try BakeoffLabels.load(folder).isEmpty)
    }

    @Test func importRefusesAnUnknownProfile() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        #expect(throws: BakeoffLabelsError.unknownProfile(id: "made-up-unknown")) {
            try Self.importing(
                [
                    LabelExport(
                        itemID: item(0), bestFit: "made-up-unknown", taste: .neutral, notes: "", labeledAt: Date())
                ],
                folder: folder, sample: sample)
        }
    }

    @Test func importRefusesAnUnreadableFile() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let file = folder.dataDirectory.appending(path: "broken.json")
        try Data("not json".utf8).write(to: file)
        #expect {
            try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: Self.profileIDs)
        } throws: { error in
            if case .unreadable = error as? BakeoffLabelsError { return true }
            return false
        }
    }

    @Test func attributeChecksKeepTheStyleLabel() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        try Self.importing(
            [LabelExport(itemID: item(3), bestFit: "japandi", taste: .wouldConsider, notes: "", labeledAt: now)],
            folder: folder, sample: sample)
        let summary = try Self.importing(
            [LabelExport(itemID: item(3), attributesRight: false, labeledAt: now.addingTimeInterval(5))],
            folder: folder, sample: sample)
        #expect(summary == .init(added: 0, replaced: 1, unchanged: 0))
        let label = try #require(try BakeoffLabels.load(folder)[item(3)])
        #expect(label.bestFit == "japandi")
        #expect(label.taste == .wouldConsider)
        #expect(label.attributesRight == false)
    }
}
