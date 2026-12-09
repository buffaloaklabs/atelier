import Foundation

/// What a loaded product page holds, as the loader's script reads it from the page after its scripts ran (decision
/// 434): the raw JSON-LD texts, microdata items, AR and 3D model links, images and the visible text. Nothing here is
/// interpreted; `ListingParser` does that.
public struct ProductPage: Codable, Sendable, Equatable {
    /// The longest visible text kept: 100,000 characters.
    public static let maximumVisibleText = 100_000

    /// A schema.org microdata item: its type and each property's values as text (a nested item's `name`, or its text).
    public struct MicrodataItem: Codable, Sendable, Equatable {
        public var type: String
        public var properties: [String: [String]]

        public init(type: String, properties: [String: [String]]) {
            self.type = type
            self.properties = properties
        }
    }

    /// A `<model-viewer>` element's model links.
    public struct ModelViewerLink: Codable, Sendable, Equatable {
        public var src: String?
        public var iosSrc: String?

        public init(src: String?, iosSrc: String?) {
            self.src = src
            self.iosSrc = iosSrc
        }
    }

    /// An image on the page, its URL absolute and its natural size in pixels when known.
    public struct PageImage: Codable, Sendable, Equatable {
        public var url: String
        public var width: Int
        public var height: Int
        public var alt: String

        public init(url: String, width: Int, height: Int, alt: String) {
            self.url = url
            self.width = width
            self.height = height
            self.alt = alt
        }
    }

    public var finalURL: String
    public var canonicalURL: String?
    public var title: String
    public var jsonLD: [String]
    public var microdata: [MicrodataItem]
    public var arLinks: [String]
    public var modelViewers: [ModelViewerLink]
    public var images: [PageImage]
    public var openGraphImages: [String]
    public var visibleText: String

    public init(
        finalURL: String, canonicalURL: String? = nil, title: String = "", jsonLD: [String] = [],
        microdata: [MicrodataItem] = [], arLinks: [String] = [], modelViewers: [ModelViewerLink] = [],
        images: [PageImage] = [], openGraphImages: [String] = [], visibleText: String = ""
    ) {
        self.finalURL = finalURL
        self.canonicalURL = canonicalURL
        self.title = title
        self.jsonLD = jsonLD
        self.microdata = microdata
        self.arLinks = arLinks
        self.modelViewers = modelViewers
        self.images = images
        self.openGraphImages = openGraphImages
        self.visibleText = String(visibleText.prefix(ProductPage.maximumVisibleText))
    }
}
