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
    /// The text of the page's dimensions and specifications sections, read even while they are collapsed, one line
    /// per row (decision 450); `nil` in pages read before it.
    public var detailsText: String?

    public init(
        finalURL: String, canonicalURL: String? = nil, title: String = "", jsonLD: [String] = [],
        microdata: [MicrodataItem] = [], arLinks: [String] = [], modelViewers: [ModelViewerLink] = [],
        images: [PageImage] = [], openGraphImages: [String] = [], visibleText: String = "",
        detailsText: String? = nil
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
        self.detailsText = detailsText.map { String($0.prefix(ProductPage.maximumVisibleText)) }
    }

    /// Words in a page's title that mark a bot wall's or a login's page shown in place of the product (decision 450).
    public static let refusalPhrases = [
        "access denied", "attention required", "just a moment", "are you a robot", "are you a human",
        "pardon our interruption", "request blocked", "request unsuccessful", "security check", "captcha",
        "verify you are human", "bot verification", "403 forbidden",
    ]

    /// `.blocked` when the page is a refusal shown in place of the product: its title says so, or, with no title, its
    /// opening text does, or it has no title, no text and no product record at all. `nil` for any other page.
    public var refusal: PageLoadError? {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let text = visibleText.trimmingCharacters(in: .whitespacesAndNewlines)
        let opening = text.prefix(400).lowercased()
        let refused =
            Self.refusalPhrases.contains { title.contains($0) || (title.isEmpty && opening.contains($0)) }
            || (title.isEmpty && text.isEmpty && jsonLD.isEmpty && microdata.isEmpty)
        return refused ? .blocked(site: Self.site(of: finalURL), status: nil) : nil
    }

    /// The site a page is on, as a person names it: its host without `www.`, else "The site".
    public static func site(of address: String) -> String {
        guard let host = URLComponents(string: address)?.host?.lowercased(), !host.isEmpty else { return "The site" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
