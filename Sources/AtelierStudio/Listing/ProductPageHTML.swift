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
        let details = (sections(of: reader.lines) + dataSizes(in: reader.dataBlocks)).joined(separator: "\n")
        return ProductPage(
            finalURL: address, canonicalURL: reader.canonical, title: reader.title,
            jsonLD: JSONLDExtractor.blocks(in: html), visibleText: reader.lines.map(\.text).joined(separator: "\n"),
            detailsText: details.isEmpty ? nil : details)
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

    /// The lines under each heading or button named for dimensions, then for details, up to the next heading or
    /// button; at most six sections.
    static func sections(of lines: [Line]) -> [String] {
        let dimensions =
            #/(product |item |overall |size (and|&) )?(dimensions|measurements|specifications|specs|size)( (and|&) (specifications|care|materials|details|dimensions))?/#
            .ignoresCase()
        let details = #/(product |item )?details( (and|&) (dimensions|specifications|care|materials))?/#.ignoresCase()
        var first: [String] = []
        var second: [String] = []
        for (index, line) in lines.enumerated() where line.isToggle && line.text.count <= 60 {
            let name = line.text.trimmingCharacters(in: .alphanumerics.inverted)
            let isDimensions = name.wholeMatch(of: dimensions) != nil
            guard isDimensions || name.wholeMatch(of: details) != nil else { continue }
            let section = lines[(index + 1)...].prefix { !$0.isToggle }.map(\.text).joined(separator: "\n")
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
        private var isToggle = false
        /// Elements left out so far; each is one scan for its end, so a hostile page cannot ask for many.
        private var skips = 0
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

        init(_ html: String) { bytes = Array(html.utf8) }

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
            if Self.blocks.contains(name) {
                flush()
            } else if name == "td" || name == "th" {
                line.append(UInt8(ascii: " "))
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
                flush()
                return past
            }
            if Self.blocks.contains(name) {
                flush()
            } else if name == "td" || name == "th" {
                line.append(UInt8(ascii: " "))
            }
            if Self.toggles.contains(name) { isToggle = true }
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
            var depth = 1
            var index = start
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
            defer {
                line.removeAll(keepingCapacity: true)
                isToggle = false
            }
            guard line.contains(where: { $0 > 0x20 }) else { return }
            let text = ListingParser.clean(ProductPageHTML.decoded(String(decoding: line, as: UTF8.self)))
            if !text.isEmpty { lines.append(Line(text: text, isToggle: isToggle)) }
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

        /// The value of the attribute named exactly `name`.
        static func attribute(_ name: String, in attributes: String) -> String? {
            for match in attributes.matches(of: #/([^\s=\/"']+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"']+))/#)
            where match.1.lowercased() == name {
                return ProductPageHTML.decoded(String(match.2 ?? match.3 ?? match.4 ?? ""))
            }
            return nil
        }
    }
}
