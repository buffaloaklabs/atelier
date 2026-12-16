import AtelierCore
import Foundation

/// A JSON or XML document as one tree (decision 942), so a mapping reads both with the same paths.
///
/// An XML element is an object of its child elements and its `@attribute`s; children that repeat are an array; an
/// element with only text is that text; text beside children or attributes is under `#text`. Nothing is ever
/// resolved: no entity, no DTD, no external file.
public indirect enum RecordTree: Sendable, Equatable {
    case object([String: RecordTree])
    case array([RecordTree])
    case scalar(String)
    case null

    /// The deepest a document may nest.
    public static let maximumDepth = 64

    public struct Problem: Error, Sendable, Equatable, CustomStringConvertible {
        public var description: String
    }

    /// The text this node stands for: a scalar's, an element's `#text`, an array's elements in turn.
    var texts: [String] {
        switch self {
        case .scalar(let text): [text]
        case .array(let items): items.flatMap(\.texts)
        case .object(let fields): fields["#text"]?.texts ?? []
        case .null: []
        }
    }

    // MARK: JSON

    public static func json(_ data: Data) throws(Problem) -> RecordTree {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw Problem(description: "the response is not JSON")
        }
        return try convert(object, depth: 0)
    }

    private static func convert(_ value: Any, depth: Int) throws(Problem) -> RecordTree {
        guard depth <= maximumDepth else {
            throw Problem(description: "the document nests deeper than \(maximumDepth)")
        }
        switch value {
        case let dictionary as [String: Any]:
            var fields: [String: RecordTree] = [:]
            for (key, inner) in dictionary { fields[key] = try convert(inner, depth: depth + 1) }
            return .object(fields)
        case let array as [Any]:
            var items: [RecordTree] = []
            for element in array { items.append(try convert(element, depth: depth + 1)) }
            return .array(items)
        case let string as String: return .scalar(string)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .scalar(number.boolValue ? "true" : "false") }
            return .scalar(number.stringValue)
        default: return .null
        }
    }

    // MARK: XML

    /// The tree of an XML document, rooted at an object holding the root element under its name. A feed has no use for
    /// a DTD or an entity, and both are how a document makes a parser read a file or grow without bound, so a document
    /// is refused, unparsed, when it is not UTF-8 or ASCII (a UTF-16 or UTF-32 byte order mark, a NUL among its first
    /// bytes, or a declared `encoding` of anything else), or when it holds `<!DOCTYPE` or `<!ENTITY`; and the parser
    /// is stopped at any declaration it reports, whatever the encoding tricks hid from the scan.
    public static func xml(_ data: Data) throws(Problem) -> RecordTree {
        if let why = encodingProblem(in: data) { throw Problem(description: why) }
        let lowered = String(decoding: data, as: UTF8.self).lowercased()
        if lowered.contains("<!doctype") || lowered.contains("<!entity") {
            throw Problem(description: "the document has a DTD or an entity declaration, which a feed may not")
        }
        let reader = XMLTreeReader()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        let parsed = parser.parse()
        if let problem = reader.problem { throw problem }
        guard parsed, let root = reader.root else { throw Problem(description: "the response is not well-formed XML") }
        return root
    }

    /// Why `data` may not be read as XML, or `nil`: only UTF-8 (a BOM allowed) and ASCII are.
    static func encodingProblem(in data: Data) -> String? {
        let head = [UInt8](data.prefix(256))
        let notUTF8 = "the document is not UTF-8 text, which a feed's XML must be"
        if head.starts(with: [0xFE, 0xFF]) || head.starts(with: [0xFF, 0xFE]) { return notUTF8 }
        if head.starts(with: [0x00, 0x00, 0xFE, 0xFF]) { return notUTF8 }
        if head.prefix(64).contains(0) { return notUTF8 }
        let text = String(decoding: head, as: UTF8.self).lowercased()
        if text.hasPrefix("<?xml") || text.hasPrefix("\u{FEFF}<?xml"),
            let end = text.range(of: "?>"), let encoding = text[..<end.lowerBound].range(of: "encoding")
        {
            let rest = text[encoding.upperBound..<end.lowerBound].drop { $0 == " " || $0 == "=" }
            let quote = rest.first
            let name = rest.dropFirst().prefix { $0 != quote }
            if quote == "\"" || quote == "'", !["utf-8", "utf8", "us-ascii", "ascii"].contains(String(name)) {
                return notUTF8
            }
        }
        return nil
    }

    public static func document(_ data: Data, format: PluginFeed.Format) throws(Problem) -> RecordTree {
        switch format {
        case .json: try json(data)
        case .xml: try xml(data)
        case .csv, .tsv: throw Problem(description: "a CSV or TSV feed is not a document")
        }
    }
}

private final class XMLTreeReader: NSObject, XMLParserDelegate {
    private struct Open {
        var name: String
        var attributes: [String: RecordTree] = [:]
        /// Child elements by name, in the order met; a name met once is the node, more than once an array.
        var children: [String: [RecordTree]] = [:]
        var text = ""
    }

    private var stack: [Open] = []
    var root: RecordTree?
    var problem: RecordTree.Problem?

    private func refuseDeclaration(_ parser: XMLParser) {
        problem = .init(description: "the document has a DTD or an entity declaration, which a feed may not")
        parser.abortParsing()
    }

    func parser(
        _ parser: XMLParser, foundNotationDeclarationWithName name: String, publicID: String?, systemID: String?
    ) {
        refuseDeclaration(parser)
    }

    func parser(
        _ parser: XMLParser, foundUnparsedEntityDeclarationWithName name: String, publicID: String?,
        systemID: String?, notationName: String?
    ) { refuseDeclaration(parser) }

    func parser(
        _ parser: XMLParser, foundAttributeDeclarationWithName attributeName: String, forElement elementName: String,
        type: String?, defaultValue: String?
    ) { refuseDeclaration(parser) }

    func parser(_ parser: XMLParser, foundElementDeclarationWithName elementName: String, model: String) {
        refuseDeclaration(parser)
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        refuseDeclaration(parser)
    }

    func parser(
        _ parser: XMLParser, foundExternalEntityDeclarationWithName name: String, publicID: String?, systemID: String?
    ) { refuseDeclaration(parser) }

    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        guard stack.count < RecordTree.maximumDepth else {
            problem = .init(description: "the document nests deeper than \(RecordTree.maximumDepth)")
            parser.abortParsing()
            return
        }
        var open = Open(name: name)
        for (key, value) in attributes { open.attributes["@" + key] = .scalar(value) }
        stack.append(open)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !stack.isEmpty { stack[stack.count - 1].text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        if !stack.isEmpty { stack[stack.count - 1].text += String(decoding: block, as: UTF8.self) }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        guard let open = stack.popLast() else { return }
        let text = open.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let node: RecordTree
        if open.attributes.isEmpty && open.children.isEmpty {
            node = .scalar(text)
        } else {
            var fields = open.attributes
            for (childName, nodes) in open.children { fields[childName] = nodes.count == 1 ? nodes[0] : .array(nodes) }
            if !text.isEmpty { fields["#text"] = .scalar(text) }
            node = .object(fields)
        }
        if stack.isEmpty {
            root = .object([open.name: node])
            return
        }
        stack[stack.count - 1].children[open.name, default: []].append(node)
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {}
}
