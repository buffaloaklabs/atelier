#if os(macOS)
    import AtelierEvals
    import Foundation
    import Testing

    @testable import AtelierListing

    /// ABO read for the suggestions bake-off (decision 780), over made-up listings gzipped in a temporary folder and
    /// photos drawn at test time; no dataset file is in the repository.
    struct ABOBakeoffReaderTests {
        private static func listing(_ json: String) -> BakeoffListing? {
            ABOBakeoffReader.listing(fromLine: Data(json.utf8))
        }

        private static func folder(_ listings: [SyntheticABOFolder.Listing]) throws -> URL {
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try SyntheticABOFolder.write(listings, to: root)
            return root
        }

        @Test func keepsAmazonComListingsOnly() {
            #expect(Self.listing(#"{"item_id": "B0MADEUP01", "domain_name": "amazon.com"}"#)?.itemID == "B0MADEUP01")
            #expect(Self.listing(#"{"item_id": "B0MADEUP02", "domain_name": "amazon.de"}"#) == nil)
            #expect(Self.listing(#"{"item_id": "B0MADEUP03"}"#) == nil)
            #expect(Self.listing("not json") == nil)
        }

        @Test func readsTheExtraFields() throws {
            let made = SyntheticABOFolder.Listing(
                itemID: "B0MADEUP10", name: "Made-Up Harbor Sofa", brand: "Northwind Home", productType: "SOFA",
                styles: ["Mid-Century Modern"], materials: ["Linen", "Oak"], colors: ["Oatmeal"])
            var json = SyntheticABOFolder.line(made)
            // A second language is left out of a multi-valued field.
            json = json.replacingOccurrences(
                of: #""style":[{"language_tag":"en_US","value":"Mid-Century Modern"}]"#,
                with: #""style":[{"language_tag":"en_US","value":"Mid-Century Modern"},"#
                    + #"{"language_tag":"de_DE","value":"Moderne"},{"language_tag":"en_GB","value":"Retro"}]"#)
            let listing = try #require(Self.listing(json))
            #expect(listing.name == "Made-Up Harbor Sofa")
            #expect(listing.brand == "Northwind Home")
            #expect(listing.productTypes == ["SOFA"])
            #expect(listing.styles == ["Mid-Century Modern", "Retro"])
            #expect(listing.materials == ["Linen", "Oak"])
            #expect(listing.colors == ["Oatmeal"])
            #expect(listing.keywords == ["made-up"])
            #expect(listing.bulletPoints == ["Made-up bullet about the Made-Up Harbor Sofa."])
            #expect(listing.mainImageID == made.imageID)
            #expect(listing.photoPath == nil)
        }

        @Test func sizeFromInches() throws {
            let size = try #require(
                ABOBakeoffReader.size(from: [
                    "width": ["unit": "inches", "value": 84],
                    "length": ["unit": "inches", "value": 38],
                    "height": ["unit": "inches", "value": 30],
                ]))
            #expect(abs((size.width ?? 0) - 2.1336) < 1e-9)
            #expect(abs((size.depth ?? 0) - 0.9652) < 1e-9)
            #expect(abs((size.height ?? 0) - 0.762) < 1e-9)
            #expect(size.isParseable)
        }

        @Test func sizeInCentimeters() throws {
            let size = try #require(
                ABOBakeoffReader.size(from: [
                    "width": ["unit": "centimeters", "value": 200.0],
                    "length": ["unit": "Centimeters", "value": 90],
                    "height": ["unit": "millimeters", "value": 750],
                ]))
            #expect(size == BakeoffSize(width: 2.0, depth: 0.9, height: 0.75))
        }

        @Test func unknownUnitLeavesTheAxisUnknown() throws {
            let size = try #require(
                ABOBakeoffReader.size(from: [
                    "width": ["unit": "cubits", "value": 4],
                    "length": ["unit": "feet", "value": 3],
                    "height": ["value": 30],
                ]))
            #expect(size.width == nil)
            #expect(abs((size.depth ?? 0) - 0.9144) < 1e-9)
            #expect(size.height == nil)
            #expect(!size.isParseable)
        }

        @Test func zeroOrHugeValueIsUnknown() throws {
            let size = try #require(
                ABOBakeoffReader.size(from: [
                    "width": ["unit": "inches", "value": 0],
                    "length": ["unit": "inches", "value": 300],
                    "height": ["unit": "inches", "value": -2],
                ]))
            #expect(size == BakeoffSize(width: nil, depth: nil, height: nil))
            #expect(ABOBakeoffReader.size(from: nil) == nil)
            #expect(ABOBakeoffReader.size(from: "84 x 38") == nil)
        }

        @Test func twoAxesAreNotParseable() throws {
            let size = try #require(
                ABOBakeoffReader.size(from: [
                    "width": ["unit": "inches", "value": 84],
                    "height": ["unit": "inches", "value": 30],
                ]))
            #expect(size.width != nil)
            #expect(size.depth == nil)
            #expect(!size.isParseable)
        }

        @Test func joinsTheMainImage() throws {
            let root = try Self.folder([
                .init(itemID: "B0MADEUP20", name: "Made-Up Chair", productType: "CHAIR")
            ])
            defer { try? FileManager.default.removeItem(at: root) }
            let listings = try ABOBakeoffReader.read(abo: root)
            #expect(listings.count == 1)
            let path = try #require(listings.first?.photoPath)
            let photoRoot = try #require(ABOBakeoffReader.photoRoot(abo: root))
            #expect(photoRoot.lastPathComponent == "small")
            #expect(FileManager.default.fileExists(atPath: photoRoot.appending(path: path).path))
            #expect(listings.first?.hasPhotoAndSize == true)
        }

        @Test func missingImageRowLeavesNoPhoto() throws {
            let root = try Self.folder([
                .init(itemID: "B0MADEUP21", name: "Made-Up Chair", productType: "CHAIR", photo: .noRow)
            ])
            defer { try? FileManager.default.removeItem(at: root) }
            let listing = try #require(try ABOBakeoffReader.read(abo: root).first)
            #expect(listing.mainImageID != nil)
            #expect(listing.photoPath == nil)
            #expect(!listing.hasPhotoAndSize)
        }

        @Test func pathThatEscapesIsDropped() throws {
            let root = try Self.folder([
                .init(itemID: "B0MADEUP22", name: "Made-Up Chair", productType: "CHAIR", photo: .escaping)
            ])
            defer { try? FileManager.default.removeItem(at: root) }
            let metadata = root.appending(path: "images/images/metadata/images.csv.gz")
            #expect(try ABOBakeoffReader.imagePaths(metadataCSV: metadata).isEmpty)
            #expect(try ABOBakeoffReader.read(abo: root).first?.photoPath == nil)
        }

        @Test func absolutePathIsDropped() throws {
            #expect(ABOBakeoffReader.isContained("/etc/x.jpg") == false)
            #expect(ABOBakeoffReader.isContained("14/../../x.jpg") == false)
            #expect(ABOBakeoffReader.isContained("14/abc.jpg"))
        }

        @Test func missingFileLeavesNoPhoto() throws {
            let root = try Self.folder([
                .init(itemID: "B0MADEUP23", name: "Made-Up Chair", productType: "CHAIR", photo: .missingFile)
            ])
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(try ABOBakeoffReader.read(abo: root).first?.photoPath == nil)
        }

        @Test func noImagesFolderLeavesNoPhotos() throws {
            let root = try Self.folder([.init(itemID: "B0MADEUP24", name: "Made-Up Sofa", productType: "SOFA")])
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.removeItem(at: root.appending(path: "images"))
            #expect(ABOBakeoffReader.photoRoot(abo: root) == nil)
            #expect(try ABOBakeoffReader.read(abo: root).first?.photoPath == nil)
        }

        @Test func neverReadsTheModelID() throws {
            let made = SyntheticABOFolder.Listing(
                itemID: "B0MADEUP30", name: "Made-Up Lamp", productType: "LAMP", modelID: "made-up-model-id")
            let listing = try #require(Self.listing(SyntheticABOFolder.line(made)))
            let encoded = String(decoding: try JSONEncoder().encode(listing), as: UTF8.self)
            #expect(!encoded.contains("made-up-model-id"))
            #expect(!encoded.contains("3dmodel"))
        }

        @Test func repeatedItemIsReadOnce() throws {
            let root = try Self.folder([
                .init(itemID: "B0MADEUP40", name: "Made-Up Sofa", productType: "SOFA"),
                .init(itemID: "B0MADEUP40", name: "Made-Up Sofa Again", productType: "SOFA"),
            ])
            defer { try? FileManager.default.removeItem(at: root) }
            #expect(try ABOBakeoffReader.read(abo: root).map(\.name) == ["Made-Up Sofa"])
        }
    }
#endif
