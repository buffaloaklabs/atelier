#if os(macOS)
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierListing

    /// ABO's listing metadata read into the match index's records, over made-up listings written and gzipped in a
    /// temporary folder (decision 452); no dataset file is in the repository.
    struct ABOMetadataIndexerTests {
        static let lines = [
            #"{"item_id": "B0MADEUP01", "brand": [{"language_tag": "de_DE", "value": "Nordwind"}, {"language_tag": "en_US", "value": "Northwind Home"}], "item_name": [{"language_tag": "en_US", "value": "Northwind Home Made-Up Harbor Sofa"}], "model_number": [{"value": "NH-100"}], "3dmodel_id": "made-up-model", "main_image_id": "made-up-image"}"#,
            #"{"item_id": "B0MADEUP02", "item_name": [{"language_tag": "en_GB", "value": "Made-Up Lamp"}]}"#,
            #"{"item_id": "B0MADEUP02", "3dmodel_id": "made-up-lamp-model"}"#,
            #"{"item_id": "not-an-asin"}"#,
            #"{"item_id": "B0MADEUP01", "brand": [{"language_tag": "en_US", "value": "Northwind Home"}]}"#,
        ]

        static func folder() throws -> URL {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            let nested = root.appending(path: "abo-listings/listings/metadata")
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let plain = nested.appending(path: "listings_0.json")
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: plain)
            let gzip = Process()
            gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gzip.arguments = ["--force", plain.path]
            // Other tests in this process may be starting USD, which writes the environment a launch reads (decision
            // 651).
            USDEnvironment.prepare()
            try gzip.run()
            gzip.waitUntilExit()
            return root
        }

        @Test func readsTheIdentifyingFieldsOnly() throws {
            let root = try Self.folder()
            defer { try? FileManager.default.removeItem(at: root) }
            let result = try ABOMetadataIndexer.read(folder: root)
            #expect(result.files == 1)
            #expect(result.listings == 5)
            #expect(
                result.records == [
                    DatasetRecord(
                        dataset: "abo", itemID: "B0MADEUP01", maker: "Northwind Home",
                        name: "Northwind Home Made-Up Harbor Sofa",
                        identifiers: ["asin:B0MADEUP01", "mpn:northwindhome:NH100"], modelID: "made-up-model"),
                    DatasetRecord(
                        dataset: "abo", itemID: "B0MADEUP02", maker: nil, name: "Made-Up Lamp",
                        identifiers: ["asin:B0MADEUP02"], modelID: "made-up-lamp-model"),
                ])
        }

        @Test func findsListingFilesWhereverTheyUnpack() throws {
            let root = try Self.folder()
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(ABOMetadataIndexer.listingFiles(under: root).map(\.lastPathComponent) == ["listings_0.json.gz"])
        }
    }
#endif
