#if os(macOS)
    import AtelierUSD
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// A made-up Amazon Berkeley Objects folder, laid out as the owner's unpacks (`listings/metadata/listings_0.json.gz`,
    /// `images/images/metadata/images.csv.gz` and `images/images/small/`), with photos drawn when it is written: for
    /// the bake-off's tests and for trying its commands without the owner's data (decision 780). Every name, ID and
    /// photo is made up.
    public enum SyntheticABOFolder {
        /// What the images' metadata and folder hold for a listing's main image.
        public enum Photo: Sendable, Equatable {
            /// A row in `images.csv.gz` and a drawn file.
            case drawn
            /// No row for the image.
            case noRow
            /// A row whose file is not on disk.
            case missingFile
            /// A row whose path climbs out of `small/`.
            case escaping
        }

        /// One made-up listing.
        public struct Listing: Sendable {
            public var itemID: String
            public var name: String
            public var brand: String
            public var productType: String
            public var styles: [String]
            public var materials: [String]
            public var colors: [String]
            public var domain: String
            /// Width, length and height in inches; nil writes no `item_dimensions`.
            public var inches: (width: Double?, length: Double?, height: Double?)?
            public var photo: Photo
            public var modelID: String?

            public init(
                itemID: String, name: String, brand: String = "Made-Up Home", productType: String,
                styles: [String] = [], materials: [String] = [], colors: [String] = [], domain: String = "amazon.com",
                inches: (width: Double?, length: Double?, height: Double?)? = (40, 30, 30), photo: Photo = .drawn,
                modelID: String? = nil
            ) {
                self.itemID = itemID
                self.name = name
                self.brand = brand
                self.productType = productType
                self.styles = styles
                self.materials = materials
                self.colors = colors
                self.domain = domain
                self.inches = inches
                self.photo = photo
                self.modelID = modelID
            }

            /// The made-up main image's ID.
            public var imageID: String { "img-\(itemID.lowercased())" }
        }

        /// One listing as an ABO JSON line.
        public static func line(_ listing: Listing) -> String {
            func tagged(_ values: [String]) -> [[String: Any]] {
                values.map { ["language_tag": "en_US", "value": $0] }
            }
            var object: [String: Any] = [
                "item_id": listing.itemID,
                "domain_name": listing.domain,
                "item_name": tagged([listing.name]),
                "brand": tagged([listing.brand]),
                "product_type": [["value": listing.productType]],
                "main_image_id": listing.imageID,
                "bullet_point": tagged(["Made-up bullet about the \(listing.name)."]),
                "item_keywords": tagged(["made-up"]),
            ]
            if !listing.styles.isEmpty { object["style"] = tagged(listing.styles) }
            if !listing.materials.isEmpty { object["material"] = tagged(listing.materials) }
            if !listing.colors.isEmpty { object["color"] = tagged(listing.colors) }
            if let modelID = listing.modelID { object["3dmodel_id"] = modelID }
            if let inches = listing.inches {
                var dimensions: [String: Any] = [:]
                for (key, value) in [("width", inches.width), ("length", inches.length), ("height", inches.height)] {
                    guard let value else { continue }
                    dimensions[key] = [
                        "unit": "inches", "value": value,
                        "normalized_value": ["unit": "inches", "value": value],
                    ]
                }
                object["item_dimensions"] = dimensions
            }
            let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }

        /// Writes the listings, the images' metadata and the drawn photos under `root`, which it creates.
        public static func write(_ listings: [Listing], to root: URL) throws {
            let listingsFolder = root.appending(path: "listings/metadata")
            let imagesRoot = root.appending(path: "images/images")
            let metadata = imagesRoot.appending(path: "metadata")
            let small = imagesRoot.appending(path: "small")
            for folder in [listingsFolder, metadata, small] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try gzipped(
                listings.map(line).joined(separator: "\n") + "\n",
                to: listingsFolder.appending(path: "listings_0.json"))
            var rows = ["image_id,height,width,path"]
            for (index, listing) in listings.enumerated() {
                let shard = String(format: "%02x", index % 7)
                let path = "\(shard)/\(listing.imageID).jpg"
                switch listing.photo {
                case .drawn:
                    rows.append("\(listing.imageID),64,64,\(path)")
                    let file = small.appending(path: path)
                    try FileManager.default.createDirectory(
                        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try drawPhoto(index: index, to: file)
                case .noRow:
                    break
                case .missingFile:
                    rows.append("\(listing.imageID),64,64,\(path)")
                case .escaping:
                    rows.append("\(listing.imageID),64,64,../../etc/\(listing.imageID).jpg")
                }
            }
            try gzipped(rows.joined(separator: "\n") + "\n", to: metadata.appending(path: "images.csv"))
        }

        /// A small JPEG whose colors and shape follow `index`, so two photos differ.
        public static func drawPhoto(index: Int, to url: URL, side: Int = 64) throws {
            guard
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { throw CocoaError(.fileWriteUnknown) }
            context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let hue = Double((index * 37) % 100) / 100
            context.setFillColor(red: hue, green: 1 - hue, blue: Double(index % 3) / 2, alpha: 1)
            let inset = CGFloat(4 + index % 12)
            if index % 2 == 0 {
                context.fill(CGRect(x: inset, y: inset, width: CGFloat(side) - 2 * inset, height: CGFloat(side) / 2))
            } else {
                context.fillEllipse(in: CGRect(x: inset, y: inset, width: CGFloat(side) / 2, height: CGFloat(side) / 2))
            }
            guard let image = context.makeImage(),
                let destination = CGImageDestinationCreateWithURL(
                    url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        }

        /// Writes `text` to `plain`, then gzips it to `plain.gz` with the system's `gzip`.
        private static func gzipped(_ text: String, to plain: URL) throws {
            try Data(text.utf8).write(to: plain)
            let gzip = Process()
            gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
            gzip.arguments = ["--force", plain.path]
            gzip.standardError = FileHandle.nullDevice
            // USD's start writes the environment a launch reads; it is finished first (decision 651).
            USDEnvironment.prepare()
            try gzip.run()
            gzip.waitUntilExit()
            guard gzip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        }
    }
#endif
