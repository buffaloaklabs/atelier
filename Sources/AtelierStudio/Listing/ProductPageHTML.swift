import AtelierCore
import Foundation

/// A product page read from its HTML alone, with no scripts run and nothing else loaded (decision 2140): its JSON-LD,
/// title, canonical address and text, as `ExtractProductPage.js` reads them from a loaded page, for `ListingParser`.
/// The text keeps what the page has collapsed, one line per block, and leaves out navigation, footers, dialogs, cookie
/// banners and select lists. Photos, models, microdata and a person's choices are not read: only sizes are wanted.
enum ProductPageHTML {
    /// The most text one dimensions or details section gives, as the script has it.
    static let maximumSection = 20_000

    /// The page `body` holds, served at `address`; `contentType` is the response's header, for its character set.
    static func page(_ body: Data, contentType: String? = nil, address: String) -> ProductPage {
        let html = text(of: body, contentType: contentType)
        var reader = Reader(html)
        reader.read()
        let lines = withoutPackaging(reader.lines)
        let details = (sections(of: lines) + dataSizes(in: reader.dataBlocks)).joined(separator: "\n")
        return ProductPage(
            finalURL: address, canonicalURL: reader.canonical, title: reader.title,
            jsonLD: JSONLDExtractor.blocks(in: html), visibleText: lines.map(\.text).joined(separator: "\n"),
            detailsText: details.isEmpty ? nil : details)
    }

    /// The page as `ListingParser` reads it, without the size read from its text when the text gives several and nothing
    /// says which is the product's: HTML alone does not show which option is chosen. The sizes its variants give stay, as
    /// does the size of the variant the address names.
    static func listing(of page: ProductPage) -> ProductListing {
        var (listing, isSizeSettled) = ListingParser.read(page)
        if !isSizeSettled, givesSeveralSizes(page) { listing.dimensions = StructuredDimensions() }
        return listing
    }

    /// Whether the text gives two different widths and depths, those labeled as the product's own alone counting when
    /// there are any. One size in inches and again in rounded centimeters is one size: lengths within 1.5 cm or 1% are.
    static func givesSeveralSizes(_ page: ProductPage) -> Bool {
        let runs = [page.detailsText ?? "", ListingParser.ownText(page.visibleText)].flatMap(ListingParser.sizeRuns)
            .filter { $0.axes[0] != nil && $0.axes[1] != nil }
        let own = runs.filter(\.isOwn)
        let sizes = own.isEmpty ? runs : own
        return sizes.contains { size in
            zip(size.axes, sizes[0].axes).contains { a, b in
                guard let a, let b else { return false }
                return abs(a - b) > max(0.015, 0.01 * max(a, b))
            }
        }
    }

    /// `lines` without what the product is packed or shipped in: under a heading that opens with such a word, all up to
    /// the next heading; under a short line that says only that ("Box 1"), what follows up to a size marked as the
    /// product's own, a line that opens a section of the product's, or a line of words after a size.
    static func withoutPackaging(_ lines: [Line]) -> [Line] {
        let heading = #/(shipping|delivery|packag(e|es|ing)|packed|cartons?|box(es)?( [0-9]+| dimensions| size|$))\b.*/#
            .ignoresCase()
        let label =
            #/(shipping|package|packaging|packed|cartons?|box(es)?)( (cartons?|box(es)?|package|dimensions|size|weight|details|information|of|[0-9]+))*/#
            .ignoresCase()
        // Delivery alone, which a page's list of links or a price may follow, not a box's size.
        let delivery = #/shipping( (details|information))?/#.ignoresCase()
        let sizeName = #/(dimensions?|measurements|size|details|specifications)/#.ignoresCase()
        let ownSection = ListingParser.ownSectionHeading
        var kept: [Line] = []
        var isInSection = false
        var isUnderLabel = false
        var isDelivery = false
        var hasPackedSize = false
        for line in lines {
            let name = line.text.trimmingCharacters(in: .alphanumerics.inverted)
            if line.isToggle {
                isInSection = line.text.count <= 60 && name.wholeMatch(of: heading) != nil
                isUnderLabel = false
            } else if line.text.count <= 40, name.wholeMatch(of: label) != nil {
                isUnderLabel = true
                isDelivery = name.wholeMatch(of: delivery) != nil
                hasPackedSize = false
            } else if isUnderLabel, isDelivery {
                isUnderLabel =
                    !ListingParser.sizeRuns(line.text).isEmpty
                    && ProductDimensions.owner(of: line.text) != .product
            } else if isUnderLabel {
                if line.text.contains(where: \.isNumber) {
                    hasPackedSize = true
                    if ProductDimensions.owner(of: line.text) == .product { isUnderLabel = false }
                } else if hasPackedSize || line.text.count > 40
                    || (line.text.firstMatch(of: ownSection) != nil && name.wholeMatch(of: sizeName) == nil)
                {
                    isUnderLabel = false
                }
            }
            if !isInSection, !isUnderLabel { kept.append(line) }
        }
        return kept
    }

    private static func text(of body: Data, contentType: String?) -> String {
        let type = contentType?.lowercased() ?? ""
        if type.contains("iso-8859-1") || type.contains("windows-1252"),
            let text = String(data: body, encoding: .windowsCP1252)
        {
            return text
        }
        return String(decoding: body, as: UTF8.self)
    }

    /// One block's words; `isToggle` when they are a heading's or a button's, which may name the section after them.
    struct Line: Equatable {
        var text: String
        var isToggle: Bool
    }

    // MARK: Sections

    /// The lines under each heading or button named for dimensions, then for details, up to the next heading, button or
    /// line that opens a section of other products; at most six sections.
    static func sections(of lines: [Line]) -> [String] {
        let dimensions =
            #/(product |item |overall |size (and|&) )?(dimensions|measurements|specifications|specs|size)( (and|&) (specifications|care|materials|details|dimensions))?/#
            .ignoresCase()
        let details = #/(product |item )?details( (and|&) (dimensions|specifications|care|materials))?/#.ignoresCase()
        let others = ListingParser.otherProductsHeading
        var first: [String] = []
        var second: [String] = []
        for (index, line) in lines.enumerated() where line.isToggle && line.text.count <= 60 {
            let name = line.text.trimmingCharacters(in: .alphanumerics.inverted)
            let isDimensions = name.wholeMatch(of: dimensions) != nil
            guard isDimensions || name.wholeMatch(of: details) != nil else { continue }
            let section = lines[(index + 1)...].prefix { !$0.isToggle && $0.text.firstMatch(of: others) == nil }
                .map(\.text).joined(separator: "\n")
            guard !section.isEmpty, section.count <= maximumSection else { continue }
            if isDimensions { first.append(section) } else { second.append(section) }
        }
        return Array((first + second).prefix(6))
    }

    /// Sizes the page's own data names with their axes, "Dimensions (WxHxD)" beside "56.7 x 32.5 x 1.0 in", one line
    /// each; a label given two values is some other product's as well, and is left out (decision 1859).
    static func dataSizes(in blocks: [String]) -> [String] {
        let label = #/dimension.*\(\s*[WDHL]\s*[x×*]\s*[WDHL]\s*[x×*]\s*[WDHL]\s*\)/#.ignoresCase()
        let size = #/\s*[0-9][^:]{3,60}/#
        var order: [String] = []
        var found: [String: String?] = [:]
        func visit(_ value: Any, depth: Int) {
            guard depth < 40 else { return }
            let children: [Any]
            if let object = value as? [String: Any] {
                children = object.keys.sorted().compactMap { object[$0] }
            } else if let list = value as? [Any] {
                children = list
            } else {
                return
            }
            // The script's rule: a small object names its size, never a list.
            let isSmallObject = value is [String: Any] && children.count <= 8
            let words = isSmallObject ? children.compactMap { $0 as? String }.filter { $0.count <= 200 } : []
            if let name = words.first(where: { $0.firstMatch(of: label) != nil }),
                let given = words.first(where: { $0.wholeMatch(of: size) != nil && $0.contains(#/[xX×]/#) })
            {
                if let known = found[name] {
                    if known != given { found[name] = .some(nil) }
                } else {
                    order.append(name)
                    found[name] = given
                }
            }
            for child in children { visit(child, depth: depth + 1) }
        }
        for block in blocks {
            guard let object = try? JSONSerialization.jsonObject(with: Data(block.utf8)) else { continue }
            visit(object, depth: 0)
        }
        return order.compactMap { name in
            (found[name] ?? nil).map { "\(ListingParser.clean(name)): \(ListingParser.clean($0))" }
        }.prefix(10).map { $0 }
    }

    // MARK: Entities

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ensp": " ", "emsp": " ",
        "thinsp": " ", "times": "×", "prime": "′", "Prime": "″", "lsquo": "‘", "rsquo": "’", "ldquo": "“",
        "rdquo": "”", "ndash": "–", "mdash": "—", "frac12": "½", "frac14": "¼", "frac34": "¾", "frac18": "⅛",
        "frac38": "⅜", "frac58": "⅝", "frac78": "⅞", "deg": "°", "bull": "•", "middot": "·", "hellip": "…",
        "eacute": "é", "egrave": "è", "uuml": "ü", "ouml": "ö", "auml": "ä", "reg": "®", "trade": "™", "copy": "©",
    ]

    /// `text` with its character references read; one that is not known stays as written.
    static func decoded(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(#/&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[A-Za-z][A-Za-z0-9]{1,10});/#) { match in
            let name = match.1
            guard name.first == "#" else { return entities[String(name)] ?? String(match.0) }
            let digits = name.dropFirst()
            let isHex = digits.first == "x" || digits.first == "X"
            let code = isHex ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }

    // MARK: Reader

    /// One pass over the page's bytes, tag by tag; no tree is built.
    struct Reader {
        private(set) var title = ""
        private(set) var canonical: String?
        private(set) var lines: [Line] = []
        /// The page's `application/json` scripts.
        private(set) var dataBlocks: [String] = []

        private let bytes: [UInt8]
        private var line: [UInt8] = []
        /// The heading or button being read; its words are one line, whatever blocks it holds.
        private var toggle: String?
        /// Elements left out so far; each is one scan for its end, so a hostile page cannot ask for many.
        private var skips = 0
        /// Bytes those scans may still read.
        private var skipBudget: Int
        /// Elements such as `script` that are not closed in the rest of the page, so it is not searched again.
        private var unclosed: Set<String> = []

        private static let raw: Set<String> = [
            "script", "style", "noscript", "svg", "template", "textarea", "select", "iframe", "title",
        ]
        private static let toggles: Set<String> = ["h2", "h3", "h4", "h5", "summary", "button"]
        private static let blocks: Set<String> = [
            "p", "div", "li", "tr", "dt", "dd", "h1", "h2", "h3", "h4", "h5", "h6", "section", "article", "main",
            "header", "aside", "ul", "ol", "dl", "table", "thead", "tbody", "br", "hr", "details", "summary", "button",
            "form", "fieldset", "blockquote", "figure", "figcaption", "pre", "body",
        ]

        init(_ html: String) {
            bytes = Array(html.utf8)
            skipBudget = bytes.count * 4
        }

        mutating func read() {
            var index = 0
            while index < bytes.count {
                guard bytes[index] == UInt8(ascii: "<"), index + 1 < bytes.count else {
                    line.append(bytes[index])
                    index += 1
                    continue
                }
                if has("<!--", at: index) {
                    index = find("-->", from: index + 4).map { $0 + 3 } ?? bytes.count
                } else if bytes[index + 1] == UInt8(ascii: "!") || bytes[index + 1] == UInt8(ascii: "?") {
                    index = tagEnd(from: index) + 1
                } else if bytes[index + 1] == UInt8(ascii: "/") {
                    close(name(at: index + 2))
                    index = tagEnd(from: index) + 1
                } else if isLetter(bytes[index + 1]) {
                    index = open(at: index)
                } else {
                    line.append(bytes[index])
                    index += 1
                }
            }
            flush()
        }

        private mutating func close(_ name: String) {
            if name == toggle {
                flush()
                toggle = nil
            } else if Self.blocks.contains(name) {
                breakLine()
            } else if name == "td" || name == "th" {
                line.append(UInt8(ascii: " "))
            }
        }

        /// Ends the line at a block's edge. Inside a heading or button the line goes on, unless it is so long that its
        /// end tag must be missing.
        private mutating func breakLine() {
            if toggle != nil, line.count <= 300 {
                line.append(UInt8(ascii: " "))
            } else {
                toggle = nil
                flush()
            }
        }

        /// Reads the tag at `index` and returns where the text after it, or after an element left out, goes on.
        private mutating func open(at index: Int) -> Int {
            let name = name(at: index + 1)
            let end = tagEnd(from: index)
            let after = min(end + 1, bytes.count)
            let attributes = String(
                decoding: bytes[min(index + 1 + name.utf8.count, end)..<end], as: UTF8.self)
            if Self.raw.contains(name) {
                guard !unclosed.contains(name), let closing = find("</" + name, from: after) else {
                    unclosed.insert(name)
                    return after
                }
                let content = bytes[after..<closing]
                if name == "title", title.isEmpty {
                    title = ListingParser.clean(ProductPageHTML.decoded(String(decoding: content, as: UTF8.self)))
                } else if name == "script", content.count <= JSONLDExtractor.maximumBlockLength,
                    dataBlocks.count < JSONLDExtractor.maximumBlocks,
                    Self.attribute("type", in: attributes)?.lowercased() == "application/json"
                {
                    dataBlocks.append(String(decoding: content, as: UTF8.self))
                }
                return min(tagEnd(from: closing) + 1, bytes.count)
            }
            if name == "link", canonical == nil, Self.attribute("rel", in: attributes)?.lowercased() == "canonical" {
                canonical = Self.attribute("href", in: attributes)
            }
            if isChrome(name, attributes: attributes), skips < 200, let past = elementEnd(name, from: after) {
                breakLine()
                return past
            }
            if Self.toggles.contains(name), toggle == nil || toggle == name {
                flush()
                toggle = name
            } else if Self.blocks.contains(name) {
                breakLine()
            } else if name == "td" || name == "th" {
                line.append(UInt8(ascii: " "))
            }
            return after
        }

        /// Whether the element is the site's own furniture rather than the product's.
        private func isChrome(_ name: String, attributes: String) -> Bool {
            if ["nav", "footer", "dialog"].contains(name) { return true }
            guard !attributes.isEmpty, !["body", "html", "main", "input", "img", "link", "meta", "br"].contains(name)
            else { return false }
            // Few tags have any of these words, so few have their attributes read one by one.
            let words = attributes.lowercased()
            guard ["role", "cookie", "consent"].contains(where: words.contains) else { return false }
            if let role = Self.attribute("role", in: attributes)?.lowercased(),
                ["navigation", "menu", "menubar", "dialog"].contains(role)
            {
                return true
            }
            return ["id", "class"].contains { key in
                let value = Self.attribute(key, in: attributes)?.lowercased() ?? ""
                return value.contains("cookie") || value.contains("consent")
            }
        }

        /// Where the element of `name` whose content starts at `start` ends. `nil` when it is never closed, or holds
        /// half the page or more, which site furniture does not.
        private mutating func elementEnd(_ name: String, from start: Int) -> Int? {
            skips += 1
            guard skipBudget > 0 else { return nil }
            var depth = 1
            var index = start
            defer { skipBudget -= index - start }
            while index < bytes.count {
                guard bytes[index] == UInt8(ascii: "<") else {
                    index += 1
                    continue
                }
                if has("</" + name, at: index), !isNamePart(index + 2 + name.utf8.count) {
                    depth -= 1
                    if depth == 0 {
                        let end = min(tagEnd(from: index) + 1, bytes.count)
                        return (end - start) * 2 < bytes.count ? end : nil
                    }
                } else if has("<" + name, at: index), !isNamePart(index + 1 + name.utf8.count) {
                    depth += 1
                }
                index += 1
            }
            return nil
        }

        private mutating func flush() {
            defer { line.removeAll(keepingCapacity: true) }
            guard line.contains(where: { $0 > 0x20 }) else { return }
            let text = ListingParser.clean(ProductPageHTML.decoded(String(decoding: line, as: UTF8.self)))
            if !text.isEmpty { lines.append(Line(text: text, isToggle: toggle != nil)) }
        }

        // MARK: Bytes

        private func isLetter(_ byte: UInt8) -> Bool { (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A }

        private func isNamePart(_ index: Int) -> Bool {
            guard index < bytes.count else { return false }
            let byte = bytes[index]
            return isLetter(byte) || (byte >= 0x30 && byte <= 0x39) || byte == UInt8(ascii: "-")
        }

        private func name(at start: Int) -> String {
            var end = start
            while isNamePart(end) { end += 1 }
            return String(decoding: bytes[min(start, bytes.count)..<end], as: UTF8.self).lowercased()
        }

        /// Whether `word`, in lowercase, is at `index`, in any case.
        private func has(_ word: String, at index: Int) -> Bool {
            let word = word.utf8
            guard index + word.count <= bytes.count else { return false }
            var place = index
            for wanted in word {
                let byte = bytes[place]
                guard (byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte) == wanted else { return false }
                place += 1
            }
            return true
        }

        private func find(_ word: String, from start: Int) -> Int? {
            guard let first = word.utf8.first else { return nil }
            var index = start
            while index < bytes.count {
                if bytes[index] == first, has(word, at: index) { return index }
                index += 1
            }
            return nil
        }

        /// The `>` that ends the tag at `start`, one inside quotes passed over; the page's end when there is none.
        private func tagEnd(from start: Int) -> Int {
            var quote: UInt8?
            var afterEquals = false
            var index = start
            while index < bytes.count {
                let byte = bytes[index]
                if let open = quote {
                    if byte == open { quote = nil }
                } else if afterEquals, byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                    quote = byte
                } else if byte == UInt8(ascii: ">") {
                    return index
                }
                if byte > 0x20 { afterEquals = byte == UInt8(ascii: "=") }
                index += 1
            }
            return bytes.count
        }

        /// The value of the first attribute named exactly `name`, in one pass.
        static func attribute(_ name: String, in attributes: String) -> String? {
            let bytes = Array(attributes.utf8)
            let quotes = [UInt8(ascii: "\""), UInt8(ascii: "'")]
            let equals = UInt8(ascii: "=")
            var index = 0
            func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
            func skipSpace() { while index < bytes.count, bytes[index] <= 0x20 { index += 1 } }
            while index < bytes.count {
                let start = index
                while index < bytes.count, bytes[index] > 0x20, bytes[index] != equals,
                    bytes[index] != UInt8(ascii: "/"),
                    !quotes.contains(bytes[index])
                {
                    index += 1
                }
                guard index > start else {
                    index += 1
                    continue
                }
                let found = start..<index
                skipSpace()
                guard index < bytes.count, bytes[index] == equals else { continue }
                index += 1
                skipSpace()
                guard index < bytes.count else { return nil }
                let value: Range<Int>
                if quotes.contains(bytes[index]) {
                    let quote = bytes[index]
                    let first = index + 1
                    index = bytes[first...].firstIndex(of: quote) ?? bytes.count
                    value = first..<index
                    index += 1
                } else {
                    let first = index
                    while index < bytes.count, bytes[index] > 0x20, !quotes.contains(bytes[index]) { index += 1 }
                    value = first..<index
                }
                if found.count == name.utf8.count, text(found).lowercased() == name {
                    return ProductPageHTML.decoded(text(value))
                }
            }
            return nil
        }
    }
}
