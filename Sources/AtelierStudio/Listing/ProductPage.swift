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
        /// Its figure's caption, else its `title`, when it has one (decision 542).
        public var caption: String?
        /// The largest width its `srcset` declares, for a lazy image not yet loaded, whose size reads 0 by 0,
        /// and one shown 300 to 599 pixels on its short side (decision 1857).
        public var declaredWidth: Int?
        /// Whether it sits inside a button, a label or an option: a swatch a person picks, not a product photo.
        public var inControl: Bool?

        public init(
            url: String, width: Int, height: Int, alt: String, caption: String? = nil, declaredWidth: Int? = nil,
            inControl: Bool? = nil
        ) {
            self.url = url
            self.width = width
            self.height = height
            self.alt = alt
            self.caption = caption
            self.declaredWidth = declaredWidth
            self.inControl = inControl
        }
    }

    /// A Cylindo viewer on the page (`<cylindo-viewer>`): its customer, its product's code and the features it shows,
    /// as the element's `configuration` writes them (`UPHOLSTERY:A1,LEG%20FINISH:B2`). The page names no model file;
    /// `CylindoViewerModel` makes the addresses of its AR model (decision 857).
    public struct CylindoViewer: Codable, Sendable, Equatable {
        public var customerID: String
        public var code: String
        public var configuration: String

        public init(customerID: String, code: String, configuration: String = "") {
            self.customerID = customerID
            self.code = code
            self.configuration = configuration
        }
    }

    /// A checked control on the page: its group's name (a fieldset's legend, a radio group's label, a select's label)
    /// and the value chosen, as the page labels it (decision 542).
    public struct SelectedControl: Codable, Sendable, Equatable {
        public var group: String
        public var value: String

        public init(group: String, value: String) {
            self.group = group
            self.value = value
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
    /// The page's checked controls, at most 40; `nil` in pages read before decision 542.
    public var selectedControls: [SelectedControl]?
    /// The text around the product's name, one line per block, at most 2,000 characters: where a page spells out the
    /// selection under the title (decision 542). `nil` in pages read before it, or when the page has no `h1`.
    public var titleBlockText: String?
    /// The model files (GLB, glTF, USDZ, Reality) the page downloaded itself, from its network log, at most 20: where a
    /// viewer that fetches its model only when opened leaves it (decision 800). `nil` when there are none.
    public var loadedModels: [String]?
    /// The page's Cylindo viewers, at most 4 (decision 857); `nil` when there are none.
    public var cylindoViewers: [CylindoViewer]?
    /// The page of the product's own 3D viewer, on the same site, which the page frames or names in its data
    /// (decision 1858); `nil` when there is none, or when several are named and none by the product's code.
    public var viewerPage: String?
    /// The words of the 3D or AR control the hidden view clicked to open the page's viewer, when the page showed no
    /// model until opened (decision 800); `nil` when nothing was clicked, as in every page the extension sends.
    public var viewerControl: String?
    /// The site's own name, from `og:site_name` or `application-name`, at most 200 characters (decision 801).
    public var siteName: String?
    /// The page's own summary, from `<meta name="description">`, else `og:description`, at most 1,000 characters: where
    /// a paint color's page may give its hex or L*a*b* (decision 838). `nil` in pages read before it.
    public var metaDescription: String?

    public init(
        finalURL: String, canonicalURL: String? = nil, title: String = "", jsonLD: [String] = [],
        microdata: [MicrodataItem] = [], arLinks: [String] = [], modelViewers: [ModelViewerLink] = [],
        images: [PageImage] = [], openGraphImages: [String] = [], visibleText: String = "",
        detailsText: String? = nil, selectedControls: [SelectedControl]? = nil, titleBlockText: String? = nil,
        loadedModels: [String]? = nil, viewerControl: String? = nil, siteName: String? = nil,
        metaDescription: String? = nil, cylindoViewers: [CylindoViewer]? = nil, viewerPage: String? = nil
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
        self.selectedControls = selectedControls.map { Array($0.prefix(40)) }
        self.titleBlockText = titleBlockText.map { String($0.prefix(2000)) }
        self.loadedModels = loadedModels.map { Array($0.prefix(20)) }
        self.cylindoViewers = cylindoViewers.map { Array($0.prefix(4)) }
        self.viewerPage = viewerPage.map { String($0.prefix(2000)) }
        self.viewerControl = viewerControl.map { String($0.prefix(200)) }
        self.siteName = siteName.map { String($0.prefix(200)) }
        self.metaDescription = metaDescription.map { String($0.prefix(1000)) }
    }

    /// A reading decoded from the reading script's JSON. A lone surrogate escape (`\ud83d` with no partner), which an
    /// older script wrote when it cut a string inside an emoji, is read as U+FFFD, since Foundation refuses the whole
    /// document over one (decision 803).
    public static func decoded(from data: Data) throws -> ProductPage {
        do {
            return try JSONDecoder().decode(ProductPage.self, from: data)
        } catch {
            let repaired = repairingLoneSurrogates(data)
            guard repaired != data else { throw error }
            return try JSONDecoder().decode(ProductPage.self, from: repaired)
        }
    }

    /// `data` with each `\u` escape of a surrogate that has no partner replaced by `\ufffd`; every other byte kept.
    static func repairingLoneSurrogates(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        let replacement = Array(#"\ufffd"#.utf8)
        func unit(at index: Int) -> Int? {
            guard index + 6 <= bytes.count, bytes[index] == UInt8(ascii: "\\"), bytes[index + 1] == UInt8(ascii: "u")
            else { return nil }
            return Int(String(decoding: bytes[(index + 2)..<(index + 6)], as: UTF8.self), radix: 16)
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: "\\"), index + 1 < bytes.count else {
                out.append(bytes[index])
                index += 1
                continue
            }
            guard let value = unit(at: index) else {
                // Any other escape, its two bytes together, so an escaped backslash never starts one.
                out.append(contentsOf: bytes[index...(index + 1)])
                index += 2
                continue
            }
            if (0xD800...0xDBFF).contains(value), let low = unit(at: index + 6), (0xDC00...0xDFFF).contains(low) {
                out.append(contentsOf: bytes[index..<(index + 12)])
                index += 12
            } else if (0xD800...0xDFFF).contains(value) {
                out.append(contentsOf: replacement)
                index += 6
            } else {
                out.append(contentsOf: bytes[index..<(index + 6)])
                index += 6
            }
        }
        return Data(out)
    }

    /// Words in a page's title that mark a bot wall's or a login's page shown in place of the product (decision 450).
    public static let refusalPhrases = [
        "access denied", "attention required", "just a moment", "are you a robot", "are you a human",
        "pardon our interruption", "request blocked", "request unsuccessful", "security check", "captcha",
        "verify you are human", "bot verification", "403 forbidden", "robot check", "robot or human",
        "access to this page has been denied",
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
