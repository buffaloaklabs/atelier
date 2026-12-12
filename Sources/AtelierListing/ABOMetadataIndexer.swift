#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Reads Amazon Berkeley Objects' listing metadata into the match index's records (decision 452). ABO publishes
    /// its listings under CC BY 4.0, credited to Amazon.com; the owner downloads `abo-listings.tar` and unpacks it
    /// under `ATELIER_DATA_DIR/datasets/abo/`, and this reads every `listings_*.json.gz` found there, one JSON record
    /// per line. Only the item ID (an ASIN), the brand, the item name and the model number are kept; no model, image
    /// or link to one is read.
    public enum ABOMetadataIndexer {
        public static let dataset = "abo"

        public struct Result: Sendable, Equatable {
            public var files: Int
            public var listings: Int
            public var records: [DatasetRecord]
        }

        /// The `listings_*.json.gz` files anywhere under `folder`, sorted by path.
        public static func listingFiles(under folder: URL) -> [URL] {
            let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            var files: [URL] = []
            while let url = enumerator?.nextObject() as? URL {
                let name = url.lastPathComponent
                if name.hasPrefix("listings_") && name.hasSuffix(".json.gz") { files.append(url) }
            }
            return files.sorted { $0.path < $1.path }
        }

        public static func read(folder: URL) throws -> Result {
            var result = Result(files: 0, listings: 0, records: [])
            var seen: [String: Int] = [:]
            for file in listingFiles(under: folder) {
                result.files += 1
                for line in try decompressedLines(file) {
                    result.listings += 1
                    guard let record = record(fromLine: line) else { continue }
                    if let earlier = seen[record.itemID] {
                        // A later listing of the same item may carry the model ID the first lacked.
                        if result.records[earlier].modelID == nil { result.records[earlier].modelID = record.modelID }
                        continue
                    }
                    seen[record.itemID] = result.records.count
                    result.records.append(record)
                }
            }
            return result
        }

        /// One listing's record, or `nil` when it has neither an ASIN nor a brand and a name.
        public static func record(fromLine line: Data) -> DatasetRecord? {
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                let itemID = object["item_id"] as? String
            else { return nil }
            let maker = english(object["brand"])
            let name = english(object["item_name"])
            var identifiers: [String] = []
            if let asin = ProductIdentifier(key: "asin:\(itemID)") { identifiers.append(asin.key) }
            if let maker, let number = english(object["model_number"]),
                let part = ProductIdentifier.makerPart(maker: maker, mpn: number)
            {
                identifiers.append(part.key)
            }
            guard !identifiers.isEmpty || (maker != nil && name != nil) else { return nil }
            let modelID = (object["3dmodel_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return DatasetRecord(
                dataset: dataset, itemID: itemID, maker: maker, name: name, identifiers: identifiers, modelID: modelID)
        }

        /// A language-tagged field's value: `en_US` first, then any English, then the first; ABO gives each as an
        /// array of `{language_tag, value}`.
        package static func english(_ value: Any?) -> String? {
            guard let entries = value as? [[String: Any]] else { return nil }
            func tagged(_ test: (String) -> Bool) -> String? {
                entries.first { test(($0["language_tag"] as? String) ?? "") }.flatMap { $0["value"] as? String }
            }
            let found = tagged { $0 == "en_US" } ?? tagged { $0.hasPrefix("en") } ?? entries.first?["value"] as? String
            return found.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }

        /// The file's lines, decompressed by the system's `gzip`.
        package static func decompressedLines(_ file: URL) throws -> [Data] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            process.arguments = ["--decompress", "--stdout", file.path]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // USD's start writes the environment a launch reads; it is finished first (decision 651).
            USDEnvironment.prepare()
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file.path])
            }
            return data.split(separator: UInt8(ascii: "\n")).filter { !$0.isEmpty }.map { Data($0) }
        }
    }
#endif
