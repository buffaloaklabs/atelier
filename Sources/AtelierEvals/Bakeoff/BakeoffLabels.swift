import AtelierCore
import Foundation

/// The owner's mark of whether they would buy a product.
public enum Taste: String, Codable, Sendable, CaseIterable {
    case wouldConsider
    case neutral
    case wouldNot
}

/// The owner's label of one sampled product (decision 783): the one profile it best fits, or none of them, a taste
/// mark and any style tags (decision 830); and, for the attribute spot-check, whether a judge's attributes were right.
public struct OwnerLabel: Codable, Sendable, Equatable {
    public var itemID: String
    /// The best-fit profile's ID; nil is "None of these", or no style label yet when `taste` is nil.
    public var bestFit: String?
    /// The taste mark; nil until the product's style label is given (an attribute check alone).
    public var taste: Taste?
    public var notes: String
    /// When the style label was given.
    public var labeledAt: Date
    /// Whether the judge's materials, weight, legs and ornament were right; nil until checked.
    public var attributesRight: Bool?
    /// When the attributes were checked.
    public var attributesCheckedAt: Date?
    /// The tags' storage: nil when there are none, so a label without tags is written as it was before tags existed.
    private var storedStyleTags: [String]?
    /// True when the owner's first pick was made before the page revealed the judge's best fit (decision 832); nil when
    /// the page revealed nothing.
    public var pickedBeforeReveal: Bool?
    /// That first pick, a profile ID, nil for "None of these"; read only when `pickedBeforeReveal` is true.
    public var firstPick: String?

    /// The pick the bake-off grades a judge against: the first pick when it was made before the reveal, else the best
    /// fit (decision 832).
    public var gradedPick: String? { pickedBeforeReveal == true ? firstPick : bestFit }

    /// The style tags given with the style label (`StyleTag.all`'s IDs, in its order); empty when none.
    public var styleTags: [String] {
        get { storedStyleTags ?? [] }
        set { storedStyleTags = newValue.isEmpty ? nil : StyleTag.ordered(newValue) }
    }

    private enum CodingKeys: String, CodingKey {
        case itemID, bestFit, taste, notes, labeledAt, attributesRight, attributesCheckedAt, pickedBeforeReveal
        case firstPick
        case storedStyleTags = "styleTags"
    }

    public init(
        itemID: String, bestFit: String?, taste: Taste?, notes: String = "", labeledAt: Date,
        attributesRight: Bool? = nil, attributesCheckedAt: Date? = nil, styleTags: [String] = [],
        pickedBeforeReveal: Bool? = nil, firstPick: String? = nil
    ) {
        self.pickedBeforeReveal = pickedBeforeReveal
        self.firstPick = firstPick
        self.itemID = itemID
        self.bestFit = bestFit
        self.taste = taste
        self.notes = notes
        self.labeledAt = labeledAt
        self.attributesRight = attributesRight
        self.attributesCheckedAt = attributesCheckedAt
        self.styleTags = styleTags
    }

    /// Whether the product's style label was given.
    public var hasStyleLabel: Bool { taste != nil }
}

/// One entry of the labeling page's `labels.json`: a style label (`bestFit`, `"none"` for "None of these", `taste`
/// and any `styleTags`, decision 830) or an attribute check (`attributesRight`). An export from before tags has none.
public struct LabelExport: Codable, Sendable, Equatable {
    public var itemID: String
    public var bestFit: String?
    public var taste: Taste?
    public var notes: String?
    /// The style tags' IDs; nil or missing when none were given.
    public var styleTags: [String]?
    /// True when `firstPick` was made before the page revealed the judge's best fit (decision 832).
    public var pickedBeforeReveal: Bool?
    /// The first pick, a profile ID or `"none"`, given with `pickedBeforeReveal`.
    public var firstPick: String?
    public var attributesRight: Bool?
    public var labeledAt: Date

    public init(
        itemID: String, bestFit: String, taste: Taste, notes: String, labeledAt: Date, styleTags: [String] = [],
        pickedBeforeReveal: Bool? = nil, firstPick: String? = nil
    ) {
        self.pickedBeforeReveal = pickedBeforeReveal
        self.firstPick = firstPick
        self.itemID = itemID
        self.bestFit = bestFit
        self.taste = taste
        self.notes = notes
        self.labeledAt = labeledAt
        self.styleTags = styleTags.isEmpty ? nil : styleTags
    }

    public init(itemID: String, attributesRight: Bool, labeledAt: Date) {
        self.itemID = itemID
        self.attributesRight = attributesRight
        self.labeledAt = labeledAt
    }

    /// The page's word for "None of these".
    public static let noneOfThese = "none"
}

public enum BakeoffLabelsError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case unknownProduct(itemID: String)
    case unknownProfile(id: String)
    case unknownStyleTag(id: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "The labels at \(path) cannot be read: \(reason)"
        case .unknownProduct(let itemID):
            "The labels name \(itemID), which is not in the sample; were they exported from another sample's page?"
        case .unknownProfile(let id): "The labels name the profile '\(id)', which is not loaded."
        case .unknownStyleTag(let id):
            "The labels name the style tag '\(id)', which is not in the list; was the page written by another build?"
        }
    }
}

/// The owner's labels, kept in `suggestions/bakeoff/labels.json` by item ID (decision 783). An import keeps the newer
/// label of each product, its style tags with it (decision 830), and never drops a label a later export lacks, since
/// the browser may have lost it. The file carries no version: a label without tags is written as before tags existed.
public enum BakeoffLabels {
    public struct ImportSummary: Sendable, Equatable {
        public var added: Int
        public var replaced: Int
        public var unchanged: Int

        public init(added: Int, replaced: Int, unchanged: Int) {
            self.added = added
            self.replaced = replaced
            self.unchanged = unchanged
        }
    }

    /// Imports the page's export at `url` into `folder`'s labels. Refuses the whole file, writing nothing, when it does
    /// not read or names a product outside `sample`, a profile outside `profileIDs` or a tag outside `StyleTag.all`.
    public static func `import`(
        from url: URL, into folder: BakeoffFolder, sample: BakeoffSample, profileIDs: Set<String>
    ) throws(BakeoffLabelsError) -> ImportSummary {
        let entries: [LabelExport]
        do {
            entries = try ContractCoding.decoder.decode([LabelExport].self, from: Data(contentsOf: url))
        } catch {
            throw .unreadable(path: url.path, reason: String(describing: error))
        }
        let sampled = Set(sample.products.map(\.listing.itemID))
        for entry in entries {
            guard sampled.contains(entry.itemID) else { throw .unknownProduct(itemID: entry.itemID) }
            // The page writes "none" for None of these; a taste mark without a best fit is a damaged file.
            if entry.taste != nil, entry.bestFit == nil {
                throw .unreadable(path: url.path, reason: "\(entry.itemID) has a taste mark but no best fit")
            }
            if let bestFit = entry.bestFit, bestFit != LabelExport.noneOfThese, !profileIDs.contains(bestFit) {
                throw .unknownProfile(id: bestFit)
            }
            if let unknown = entry.styleTags?.first(where: { !StyleTag.ids.contains($0) }) {
                throw .unknownStyleTag(id: unknown)
            }
            if let first = entry.firstPick, first != LabelExport.noneOfThese, !profileIDs.contains(first) {
                throw .unknownProfile(id: first)
            }
            if entry.pickedBeforeReveal == true, entry.firstPick == nil {
                throw .unreadable(
                    path: url.path, reason: "\(entry.itemID) was picked before the reveal but has no first pick")
            }
        }
        var labels: [String: OwnerLabel]
        do {
            labels = try load(folder)
        } catch {
            throw .unreadable(path: folder.labels.path, reason: String(describing: error))
        }
        var summary = ImportSummary(added: 0, replaced: 0, unchanged: 0)
        for entry in entries {
            let existing = labels[entry.itemID]
            var label =
                existing ?? OwnerLabel(itemID: entry.itemID, bestFit: nil, taste: nil, labeledAt: entry.labeledAt)
            if let taste = entry.taste {
                let bestFit = entry.bestFit == LabelExport.noneOfThese ? nil : entry.bestFit
                let notes = entry.notes ?? ""
                if existing?.hasStyleLabel != true || label.labeledAt < entry.labeledAt {
                    label.bestFit = bestFit
                    label.taste = taste
                    label.notes = notes
                    // A newer label's tags replace the older's; an export from before tags has none.
                    label.styleTags = entry.styleTags ?? []
                    label.labeledAt = entry.labeledAt
                }
                // The first pick is made once: kept from the first import that brings it, whatever comes later.
                if label.pickedBeforeReveal != true, entry.pickedBeforeReveal == true, let first = entry.firstPick {
                    label.pickedBeforeReveal = true
                    label.firstPick = first == LabelExport.noneOfThese ? nil : first
                }
            }
            if let right = entry.attributesRight,
                label.attributesCheckedAt.map({ $0 < entry.labeledAt }) ?? true
            {
                label.attributesRight = right
                label.attributesCheckedAt = entry.labeledAt
            }
            if existing == nil {
                summary.added += 1
            } else if existing == label {
                summary.unchanged += 1
            } else {
                summary.replaced += 1
            }
            labels[entry.itemID] = label
        }
        do {
            try folder.write(labels, to: folder.labels)
        } catch {
            throw .unreadable(path: folder.labels.path, reason: String(describing: error))
        }
        return summary
    }

    /// The labels in `folder`, by item ID; empty before the first import.
    public static func load(_ folder: BakeoffFolder) throws -> [String: OwnerLabel] {
        guard FileManager.default.fileExists(atPath: folder.labels.path) else { return [:] }
        return try ContractCoding.decoder.decode([String: OwnerLabel].self, from: Data(contentsOf: folder.labels))
    }
}
