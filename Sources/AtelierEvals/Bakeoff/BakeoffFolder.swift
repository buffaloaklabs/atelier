import AtelierCore
import Foundation

/// Where the suggestions bake-off keeps everything it writes: `ATELIER_DATA_DIR/suggestions/bakeoff/` (decision 782).
/// Nothing here goes in git.
public struct BakeoffFolder: Sendable {
    public let dataDirectory: URL

    public init(dataDirectory: URL) {
        self.dataDirectory = dataDirectory
    }

    /// `suggestions/bakeoff/`.
    public var root: URL { dataDirectory.appending(path: "suggestions/bakeoff") }
    /// The labeled sample, `sample.json`.
    public var sample: URL { root.appending(path: "sample.json") }
    /// The unlabeled listings of the sustained run, `throughput.json`.
    public var throughput: URL { root.appending(path: "throughput.json") }
    /// The top-up set for the styles the labeling set barely covered, `topup.json` (decision 856).
    public var topUp: URL { root.appending(path: "topup.json") }
    /// `bakeoff count`'s counts, `counts.json`.
    public var counts: URL { root.appending(path: "counts.json") }
    /// The sampled listings' photos, `photos/<itemID>.<ext>`.
    public var photos: URL { root.appending(path: "photos") }
    /// The owner's labels as imported, `labels.json`.
    public var labels: URL { root.appending(path: "labels.json") }
    /// The judging passes, `runs/<name>/`.
    public var runs: URL { root.appending(path: "runs") }
    /// The photos' feature prints, `prints.json`.
    public var prints: URL { root.appending(path: "prints.json") }

    /// The ABO folder the bake-off reads, `datasets/abo/`, which the owner downloads.
    public var abo: URL { dataDirectory.appending(path: "datasets/abo") }

    /// A listing's photo as the bake-off keeps it: `photos/<itemID>.<ext>`, the extension its ABO file has.
    public func photo(of listing: BakeoffListing) -> URL {
        photos.appending(path: Self.photoFileName(of: listing))
    }

    /// `<itemID>.<ext>`, the extension the listing's ABO file has (`jpg` when it has none).
    public static func photoFileName(of listing: BakeoffListing) -> String {
        let ext = listing.photoPath.map { URL(fileURLWithPath: $0).pathExtension } ?? ""
        return "\(listing.itemID).\(ext.isEmpty ? "jpg" : ext.lowercased())"
    }

    /// A labeling page, `label-<set>.html`.
    public func page(_ set: String) -> URL { root.appending(path: "label-\(set).html") }

    /// One run's folder, `runs/<name>/`.
    public func run(named name: String) -> URL { runs.appending(path: name) }

    /// Writes `value` as JSON to `url` through a temporary file and a rename, creating its folder.
    public func write(_ value: some Encodable, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(value).write(to: url, options: .atomic)
    }
}
