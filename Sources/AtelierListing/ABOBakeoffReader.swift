#if os(macOS)
    import AtelierCore
    import AtelierEvals
    import Foundation

    /// Reads Amazon Berkeley Objects for the suggestions bake-off alone (decision 780): each `amazon.com` listing's
    /// name, brand, product type, style, material, color, keywords and bullets, its size read by Core from
    /// `item_dimensions`, and its main image joined through the images' metadata. It never reads `3dmodel_id`. The
    /// folder is `ATELIER_DATA_DIR/datasets/abo/`, which the owner downloads; nothing is downloaded here.
    public enum ABOBakeoffReader {
        /// The marketplace the bake-off keeps: its listings are in American English.
        public static let domain = "amazon.com"

        /// One listing, or nil unless it is an `amazon.com` listing with an item ID.
        public static func listing(fromLine line: Data) -> BakeoffListing? {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let itemID = object["item_id"] as? String, !itemID.isEmpty,
                (object["domain_name"] as? String) == domain
            else { return nil }
            return BakeoffListing(
                itemID: itemID,
                name: ABOMetadataIndexer.english(object["item_name"]),
                brand: ABOMetadataIndexer.english(object["brand"]),
                productTypes: values(object["product_type"], englishOnly: false),
                styles: values(object["style"]),
                materials: values(object["material"]),
                colors: values(object["color"]),
                keywords: values(object["item_keywords"]),
                bulletPoints: values(object["bullet_point"]),
                size: size(from: object["item_dimensions"]),
                mainImageID: (object["main_image_id"] as? String).flatMap { $0.isEmpty ? nil : $0 })
        }

        /// Every value of a multi-valued field, in order: those tagged in English, or with `englishOnly` false every
        /// value (`product_type` carries no language tag).
        static func values(_ value: Any?, englishOnly: Bool = true) -> [String] {
            guard let entries = value as? [[String: Any]] else { return [] }
            return entries.compactMap { entry in
                if englishOnly, !((entry["language_tag"] as? String) ?? "").hasPrefix("en") { return nil }
                let text = (entry["value"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                return text.flatMap { $0.isEmpty ? nil : $0 }
            }
        }

        /// ABO's unit words and the UN/CEFACT codes `ProductDimensions.length(value:unitCode:)` reads.
        static let unitCodes = [
            "inches": "INH", "centimeters": "CMT", "millimeters": "MMT", "feet": "FOT", "meters": "MTR",
        ]

        /// `item_dimensions` read by Core: `width` as width, `length` as depth, `height` as height. An axis with an
        /// unknown unit, or a value Core refuses (not in (0, 6] m), is nil; nil when there is no dimensions object.
        public static func size(from itemDimensions: Any?) -> BakeoffSize? {
            guard let dimensions = itemDimensions as? [String: Any] else { return nil }
            func axis(_ key: String) -> Double? {
                guard let entry = dimensions[key] as? [String: Any],
                    let unit = (entry["unit"] as? String)?.lowercased(),
                    let code = unitCodes[unit],
                    let value = (entry["value"] as? NSNumber)?.doubleValue,
                    value > 0
                else { return nil }
                return ProductDimensions.length(value: value, unitCode: code)
            }
            return BakeoffSize(width: axis("width"), depth: axis("length"), height: axis("height"))
        }

        /// `images.csv.gz`'s `image_id` to `path`, without a path that is absolute or climbs with `..`.
        public static func imagePaths(metadataCSV: URL) throws -> [String: String] {
            var paths: [String: String] = [:]
            for line in try ABOMetadataIndexer.decompressedLines(metadataCSV) {
                let fields = String(decoding: line, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .split(separator: ",", omittingEmptySubsequences: false)
                    .map(String.init)
                guard fields.count >= 4, fields[0] != "image_id" else { continue }
                let path = fields[3...].joined(separator: ",")
                guard !fields[0].isEmpty, isContained(path) else { continue }
                paths[fields[0]] = path
            }
            return paths
        }

        /// Whether `path` stays inside the folder it is relative to: not absolute, and no `..` component.
        static func isContained(_ path: String) -> Bool {
            !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
        }

        /// The images' `images.csv.gz`: the first found in a `metadata` folder anywhere under `folder/images/`, outside
        /// any `small/` folder.
        static func imageMetadata(abo folder: URL) -> URL? {
            let images = folder.appending(path: "images")
            let enumerator = FileManager.default.enumerator(at: images, includingPropertiesForKeys: nil)
            var found: [URL] = []
            while let url = enumerator?.nextObject() as? URL {
                // The photos' own folder holds hundreds of thousands of files and no metadata.
                if url.lastPathComponent == "small" {
                    enumerator?.skipDescendants()
                    continue
                }
                if url.lastPathComponent == "images.csv.gz",
                    url.deletingLastPathComponent().lastPathComponent == "metadata"
                {
                    found.append(url)
                }
            }
            return found.sorted { $0.path < $1.path }.first
        }

        /// The `small/` folder beside the images' metadata, which every `photoPath` is relative to; nil when there is
        /// none.
        public static func photoRoot(abo folder: URL) -> URL? {
            guard let metadata = imageMetadata(abo: folder) else { return nil }
            let small = metadata.deletingLastPathComponent().deletingLastPathComponent().appending(path: "small")
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: small.path, isDirectory: &isDirectory), isDirectory.boolValue
            else { return nil }
            return small
        }

        /// Every `amazon.com` listing under `folder/listings/`, the first of each item, with its photo joined when the
        /// file is on disk.
        public static func read(abo folder: URL) throws -> [BakeoffListing] {
            var listings: [BakeoffListing] = []
            var seen: Set<String> = []
            for file in ABOMetadataIndexer.listingFiles(under: folder.appending(path: "listings")) {
                for line in try ABOMetadataIndexer.decompressedLines(file) {
                    guard let listing = listing(fromLine: line), seen.insert(listing.itemID).inserted else { continue }
                    listings.append(listing)
                }
            }
            guard let metadata = imageMetadata(abo: folder), let root = photoRoot(abo: folder) else { return listings }
            let paths = try imagePaths(metadataCSV: metadata)
            for index in listings.indices {
                guard let imageID = listings[index].mainImageID, let path = paths[imageID] else { continue }
                if FileManager.default.fileExists(atPath: root.appending(path: path).path) {
                    listings[index].photoPath = path
                }
            }
            return listings
        }
    }
#endif
