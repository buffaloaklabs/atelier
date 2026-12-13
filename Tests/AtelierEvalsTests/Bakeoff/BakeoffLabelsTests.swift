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

    @Test func alsoFitsRoundTripThroughExportAndImport() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        // The page's export, as its script writes it: also fits only when given.
        let json = """
            [{"itemID": "\(item(0))", "bestFit": "none", "taste": "neutral", "notes": "",
              "alsoFits": ["mid-century-modern", "japandi"], "labeledAt": "2026-12-12T18:00:00.000Z"},
             {"itemID": "\(item(1))", "bestFit": "japandi", "taste": "wouldNot", "notes": "",
              "labeledAt": "2026-12-12T18:00:00.000Z"}]
            """
        let file = folder.dataDirectory.appending(path: "export.json")
        try Data(json.utf8).write(to: file)
        try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: Self.profileIDs)
        let labels = try BakeoffLabels.load(folder)
        #expect(labels[item(0)]?.alsoFits == ["mid-century-modern", "japandi"])
        #expect(labels[item(1)]?.alsoFits == [])
        // Encoded, a label with also fits carries them and one without carries no key at all.
        let stored = try String(contentsOf: folder.labels, encoding: .utf8)
        #expect(stored.components(separatedBy: "alsoFits").count - 1 == 1)
        // Exported again with the same date, nothing changes.
        let again = try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "none", taste: .neutral, notes: "",
                    labeledAt: try #require(labels[item(0)]?.labeledAt), alsoFits: ["mid-century-modern", "japandi"])
            ], folder: folder, sample: sample)
        #expect(again == .init(added: 0, replaced: 0, unchanged: 1))
    }

    @Test func labelsWithoutAlsoFitsAreWrittenAsBefore() throws {
        let label = OwnerLabel(
            itemID: "B0MADEUP01", bestFit: "japandi", taste: .neutral, labeledAt: Date(timeIntervalSince1970: 0))
        let json = try String(decoding: ContractCoding.encoder.encode(label), as: UTF8.self)
        #expect(!json.contains("alsoFits"))
        #expect(
            json == """
                {
                  "bestFit" : "japandi",
                  "itemID" : "B0MADEUP01",
                  "labeledAt" : "1970-01-01T00:00:00.000Z",
                  "notes" : "",
                  "taste" : "neutral"
                }
                """)
        var tagged = label
        tagged.alsoFits = ["eclectic-bohemian"]
        let decoded = try ContractCoding.decoder.decode(
            OwnerLabel.self, from: ContractCoding.encoder.encode(tagged))
        #expect(decoded == tagged)
        tagged.alsoFits = []
        #expect(tagged == label)
    }

    @Test func oldStyleTagsReadAsAlsoFits() throws {
        // A labels file and an export from the page's first version, whose style tags are the new profiles' IDs.
        let stored = """
            {"B0MADEUP01": {"itemID": "B0MADEUP01", "bestFit": "japandi", "taste": "neutral", "notes": "",
              "labeledAt": "2026-12-12T18:00:00.000Z", "styleTags": ["made-up-coastal", "made-up-rustic"]}}
            """
        let labels = try ContractCoding.decoder.decode([String: OwnerLabel].self, from: Data(stored.utf8))
        #expect(labels["B0MADEUP01"]?.alsoFits == ["made-up-coastal", "made-up-rustic"])
        // Written again, under the new key.
        let written = try String(decoding: ContractCoding.encoder.encode(labels), as: UTF8.self)
        #expect(written.contains("\"alsoFits\""))
        #expect(!written.contains("styleTags"))
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let export = """
            [{"itemID": "\(item(3))", "bestFit": "japandi", "taste": "neutral", "notes": "",
              "styleTags": ["made-up-coastal", "made-up-rustic"], "labeledAt": "2026-12-12T18:00:00.000Z"}]
            """
        let file = folder.dataDirectory.appending(path: "old-tags.json")
        try Data(export.utf8).write(to: file)
        // Not yet merged profiles: kept, with a warning.
        let summary = try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: Self.profileIDs)
        #expect(summary.unknownAlsoFits == ["made-up-coastal", "made-up-rustic"])
        #expect(try BakeoffLabels.load(folder)[item(3)]?.alsoFits == ["made-up-coastal", "made-up-rustic"])
    }

    @Test func anOldExportWithoutAlsoFitsImports() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        // A pilot export from before also fits existed.
        let json = """
            [{"itemID": "\(item(2))", "bestFit": "japandi", "taste": "wouldConsider", "notes": "made-up",
              "labeledAt": "2026-12-11T18:00:00.000Z"}]
            """
        let file = folder.dataDirectory.appending(path: "old.json")
        try Data(json.utf8).write(to: file)
        let summary = try BakeoffLabels.import(
            from: file, into: folder, sample: sample, profileIDs: Self.profileIDs)
        #expect(summary == .init(added: 1, replaced: 0, unchanged: 0))
        let label = try #require(try BakeoffLabels.load(folder)[item(2)])
        #expect(label.bestFit == "japandi")
        #expect(label.alsoFits.isEmpty)
    }

    @Test func theNewerLabelsAlsoFitsWin() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let early = Date(timeIntervalSince1970: 1_796_000_000)
        let late = early.addingTimeInterval(600)
        try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: late,
                    alsoFits: ["eclectic-bohemian"])
            ], folder: folder, sample: sample)
        // An older export's also fits do not replace the newer label's.
        let older = try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: early,
                    alsoFits: ["classical-symmetry"])
            ], folder: folder, sample: sample)
        #expect(older == .init(added: 0, replaced: 0, unchanged: 1))
        #expect(try BakeoffLabels.load(folder)[item(0)]?.alsoFits == ["eclectic-bohemian"])
        // A newer one's do, less its best fit, and a newer one with none clears them.
        try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "",
                    labeledAt: late.addingTimeInterval(60), alsoFits: ["mid-century-modern", "japandi"])
            ], folder: folder, sample: sample)
        #expect(try BakeoffLabels.load(folder)[item(0)]?.alsoFits == ["mid-century-modern"])
        let cleared = try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "",
                    labeledAt: late.addingTimeInterval(120))
            ], folder: folder, sample: sample)
        #expect(cleared == .init(added: 0, replaced: 1, unchanged: 0))
        #expect(try BakeoffLabels.load(folder)[item(0)]?.alsoFits == [])
    }

    @Test func importKeepsAnAlsoFitsProfileNotLoadedAndWarns() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let summary = try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: Date(),
                    alsoFits: ["eclectic-bohemian", "made-up-unmerged"])
            ], folder: folder, sample: sample)
        #expect(summary.unknownAlsoFits == ["made-up-unmerged"])
        #expect(try BakeoffLabels.load(folder)[item(0)]?.alsoFits == ["eclectic-bohemian", "made-up-unmerged"])
        // An unknown best fit still refuses.
        #expect(throws: BakeoffLabelsError.unknownProfile(id: "made-up-unmerged")) {
            try Self.importing(
                [
                    LabelExport(
                        itemID: item(1), bestFit: "made-up-unmerged", taste: .neutral, notes: "", labeledAt: Date())
                ], folder: folder, sample: sample)
        }
    }

    @Test func importKeepsTheFirstPickOnce() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let early = Date(timeIntervalSince1970: 1_796_000_000)
        try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: early,
                    pickedBeforeReveal: true, firstPick: "none")
            ], folder: folder, sample: sample)
        var label = try #require(try BakeoffLabels.load(folder)[item(0)])
        #expect(label.pickedBeforeReveal == true)
        #expect(label.firstPick == nil)
        #expect(label.gradedPick == nil)
        // A newer label replaces the pick but never the first pick, with or without one of its own.
        try Self.importing(
            [
                LabelExport(
                    itemID: item(0), bestFit: "mid-century-modern", taste: .neutral, notes: "",
                    labeledAt: early.addingTimeInterval(60), pickedBeforeReveal: true, firstPick: "japandi")
            ], folder: folder, sample: sample)
        label = try #require(try BakeoffLabels.load(folder)[item(0)])
        #expect(label.bestFit == "mid-century-modern")
        #expect(label.firstPick == nil)
        #expect(label.pickedBeforeReveal == true)
        // A first pick naming no loaded profile is refused.
        #expect(throws: BakeoffLabelsError.unknownProfile(id: "made-up-unknown")) {
            try Self.importing(
                [
                    LabelExport(
                        itemID: item(1), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: early,
                        pickedBeforeReveal: true, firstPick: "made-up-unknown")
                ], folder: folder, sample: sample)
        }
        // A label without a reveal is written without either field.
        try Self.importing(
            [LabelExport(itemID: item(2), bestFit: "japandi", taste: .neutral, notes: "", labeledAt: early)],
            folder: folder, sample: sample)
        let stored = try String(contentsOf: folder.labels, encoding: .utf8)
        #expect(stored.components(separatedBy: "pickedBeforeReveal").count - 1 == 1)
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
