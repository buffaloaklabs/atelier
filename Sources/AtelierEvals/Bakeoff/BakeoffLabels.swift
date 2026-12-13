import AtelierCore
import Foundation

/// The owner's mark of whether they would buy a product.
public enum Taste: String, Codable, Sendable, CaseIterable {
    case wouldConsider
    case neutral
    case wouldNot
}

/// The owner's label of one sampled product (decision 783): the one profile it best fits, or none of them, any other
/// profiles it also fits (decision 830), and a taste mark; and, for the attribute spot-check, whether a judge's
/// attributes were right.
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
    /// The storage of `alsoFits`: nil when there are none, so a label without them is written as before they existed.
    private var storedAlsoFits: [String]?
    /// True when the owner's first pick was made before the page revealed the judge's best fit (decision 832); nil when
    /// the page revealed nothing.
    public var pickedBeforeReveal: Bool?
    /// That first pick, a profile ID, nil for "None of these"; read only when `pickedBeforeReveal` is true.
    public var firstPick: String?

    /// The pick the bake-off grades a judge against: the first pick when it was made before the reveal, else the best
    /// fit (decision 832).
    public var gradedPick: String? { pickedBeforeReveal == true ? firstPick : bestFit }

    /// The other profiles the product also fits, by ID, given with the style label (decision 830); empty when none.
    /// No metric reads them.
    public var alsoFits: [String] {
        get { storedAlsoFits ?? [] }
        set {
            var seen: Set<String> = []
            let unique = newValue.filter { seen.insert($0).inserted }
            storedAlsoFits = unique.isEmpty ? nil : unique
        }
    }

    private enum CodingKeys: String, CodingKey {
        case itemID, bestFit, taste, notes, labeledAt, attributesRight, attributesCheckedAt, pickedBeforeReveal
        case firstPick
        case storedAlsoFits = "alsoFits"
    }

    /// The key a label written before decision 830 was amended kept its style tags under; the tags' IDs are the
    /// profiles' IDs, so they read as `alsoFits`.
    private enum LegacyKeys: String, CodingKey {
        case styleTags
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        itemID = try container.decode(String.self, forKey: .itemID)
        bestFit = try container.decodeIfPresent(String.self, forKey: .bestFit)
        taste = try container.decodeIfPresent(Taste.self, forKey: .taste)
        notes = try container.decode(String.self, forKey: .notes)
        labeledAt = try container.decode(Date.self, forKey: .labeledAt)
        attributesRight = try container.decodeIfPresent(Bool.self, forKey: .attributesRight)
        attributesCheckedAt = try container.decodeIfPresent(Date.self, forKey: .attributesCheckedAt)
        pickedBeforeReveal = try container.decodeIfPresent(Bool.self, forKey: .pickedBeforeReveal)
        firstPick = try container.decodeIfPresent(String.self, forKey: .firstPick)
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        alsoFits =
            try container.decodeIfPresent([String].self, forKey: .storedAlsoFits)
            ?? legacy.decodeIfPresent([String].self, forKey: .styleTags) ?? []
    }

    public init(
        itemID: String, bestFit: String?, taste: Taste?, notes: String = "", labeledAt: Date,
        attributesRight: Bool? = nil, attributesCheckedAt: Date? = nil, alsoFits: [String] = [],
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
        self.alsoFits = alsoFits
    }

    /// Whether the product's style label was given.
    public var hasStyleLabel: Bool { taste != nil }
}

/// One entry of the labeling page's `labels.json`: a style label (`bestFit`, `"none"` for "None of these", `taste`
/// and any `alsoFits`, decision 830) or an attribute check (`attributesRight`). An export from before has none.
public struct LabelExport: Codable, Sendable, Equatable {
    public var itemID: String
    public var bestFit: String?
    public var taste: Taste?
    public var notes: String?
    /// The other profiles the product also fits; nil or missing when none were given.
    public var alsoFits: [String]?
    /// The style tags a page written before decision 830 was amended exported: profile IDs, read as `alsoFits`.
    public var styleTags: [String]?
    /// True when `firstPick` was made before the page revealed the judge's best fit (decision 832).
    public var pickedBeforeReveal: Bool?
    /// The first pick, a profile ID or `"none"`, given with `pickedBeforeReveal`.
    public var firstPick: String?
    public var attributesRight: Bool?
    public var labeledAt: Date

    public init(
        itemID: String, bestFit: String, taste: Taste, notes: String, labeledAt: Date, alsoFits: [String] = [],
        pickedBeforeReveal: Bool? = nil, firstPick: String? = nil
    ) {
        self.pickedBeforeReveal = pickedBeforeReveal
        self.firstPick = firstPick
        self.itemID = itemID
        self.bestFit = bestFit
        self.taste = taste
        self.notes = notes
        self.labeledAt = labeledAt
        self.alsoFits = alsoFits.isEmpty ? nil : alsoFits
    }

    public init(itemID: String, attributesRight: Bool, labeledAt: Date) {
        self.itemID = itemID
        self.attributesRight = attributesRight
        self.labeledAt = labeledAt
    }

    /// The also fits, read from `styleTags` when an older page wrote them there.
    public var allAlsoFits: [String] { alsoFits ?? styleTags ?? [] }

    /// The page's word for "None of these".
    public static let noneOfThese = "none"
}

public enum BakeoffLabelsError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case unknownProduct(itemID: String)
    case unknownProfile(id: String)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "The labels at \(path) cannot be read: \(reason)"
        case .unknownProduct(let itemID):
            "The labels name \(itemID), which is not in the sample or the top-up; were they exported from another "
                + "sample's page?"
        case .unknownProfile(let id): "The labels name the profile '\(id)', which is not loaded."
        }
    }
}

/// The owner's labels, kept in `suggestions/bakeoff/labels.json` by item ID (decision 783). An import keeps the newer
/// label of each product, its also fits with it (decision 830), and never drops a label a later export lacks, since
/// the browser may have lost it. The file carries no version: a label without also fits is written as before.
public enum BakeoffLabels {
    public struct ImportSummary: Sendable, Equatable {
        public var added: Int
        public var replaced: Int
        public var unchanged: Int
        /// The also fits the file named that no loaded profile has, kept and warned of (decision 830).
        public var unknownAlsoFits: [String]

        public init(added: Int, replaced: Int, unchanged: Int, unknownAlsoFits: [String] = []) {
            self.added = added
            self.replaced = replaced
            self.unchanged = unchanged
            self.unknownAlsoFits = unknownAlsoFits
        }
    }

    /// Imports the page's export at `url` into `folder`'s labels. Refuses the whole file, writing nothing, when it does
    /// not read or names a product outside `sample` and `topUp` (decision 856), or a best fit outside `profileIDs`. An also fits outside `profileIDs` is kept and listed in the summary's
    /// `unknownAlsoFits`, since it is secondary and the profile may yet be merged.
    public static func `import`(
        from url: URL, into folder: BakeoffFolder, sample: BakeoffSample, topUp: BakeoffTopUp? = nil,
        profileIDs: Set<String>
    ) throws(BakeoffLabelsError) -> ImportSummary {
        let entries: [LabelExport]
        do {
            entries = try ContractCoding.decoder.decode([LabelExport].self, from: Data(contentsOf: url))
        } catch {
            throw .unreadable(path: url.path, reason: String(describing: error))
        }
        let sampled = Set((sample.products + (topUp?.sampleProducts ?? [])).map(\.listing.itemID))
        for entry in entries {
            guard sampled.contains(entry.itemID) else { throw .unknownProduct(itemID: entry.itemID) }
            // The page writes "none" for None of these; a taste mark without a best fit is a damaged file.
            if entry.taste != nil, entry.bestFit == nil {
                throw .unreadable(path: url.path, reason: "\(entry.itemID) has a taste mark but no best fit")
            }
            if let bestFit = entry.bestFit, bestFit != LabelExport.noneOfThese, !profileIDs.contains(bestFit) {
                throw .unknownProfile(id: bestFit)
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
        summary.unknownAlsoFits = Set(entries.flatMap(\.allAlsoFits)).subtracting(profileIDs).sorted()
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
                    // A newer label's also fits replace the older's, less its best fit; an export from before has none.
                    label.alsoFits = entry.allAlsoFits.filter { $0 != bestFit }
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
