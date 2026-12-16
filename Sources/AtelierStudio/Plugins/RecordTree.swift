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

    /// The tree of an XML document, rooted at an object holding the root element under its name. A document with a
    /// `<!DOCTYPE` or an `<!ENTITY` is refused before it is parsed: a feed has no use for either, and both are how a
    /// document makes a parser read a file or grow without bound.
    public static func xml(_ data: Data) throws(Problem) -> RecordTree {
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
        var fields: [String: RecordTree] = [:]
        var order: [String] = []
        var text = ""
    }

    private var stack: [Open] = []
    var root: RecordTree?
    var problem: RecordTree.Problem?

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
        for (key, value) in attributes { open.fields["@" + key] = .scalar(value) }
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
        if open.fields.isEmpty {
            node = .scalar(text)
        } else {
            var fields = open.fields
            if !text.isEmpty { fields["#text"] = .scalar(text) }
            node = .object(fields)
        }
        if stack.isEmpty {
            root = .object([open.name: node])
            return
        }
        let last = stack.count - 1
        switch stack[last].fields[open.name] {
        case nil: stack[last].fields[open.name] = node
        case .array(let items)?: stack[last].fields[open.name] = .array(items + [node])
        case let existing?: stack[last].fields[open.name] = .array([existing, node])
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {}
}
