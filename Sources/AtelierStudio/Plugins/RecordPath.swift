import Foundation

/// The small path language a JSON or XML feed's mappings, `rowPath`, `tokenPath`, `totalPath`, `errorPath` and
/// `next-url-path` use (decision 940): dotted names, `[n]` indexes, `[*]` for every element and, as the last step of an
/// XML path, `@name` for an attribute. A path is data: it names a place and nothing runs.
///
/// A name step on an array applies to each element, and `[n]` or `[*]` on a value that is not an array reads the value
/// itself, so an XML element that appears once reads as one that repeats. The empty path is the value itself.
public struct RecordPath: Sendable, Equatable {
    public enum Step: Sendable, Equatable {
        case name(String)
        case index(Int)
        case all
        case attribute(String)
    }

    /// The longest a path may be, and the most steps it may take.
    public static let maximumLength = 200
    public static let maximumSteps = 12

    public let steps: [Step]

    /// Why a path was refused, as a clause that continues "the path …".
    public struct Problem: Error, Sendable, Equatable, CustomStringConvertible {
        public var reason: String
        public var description: String { reason }
    }

    init(steps: [Step]) { self.steps = steps }

    public init(_ text: String) throws(Problem) {
        guard text.count <= Self.maximumLength else {
            throw Problem(reason: "is longer than \(Self.maximumLength) characters")
        }
        var steps: [Step] = []
        if !text.isEmpty {
            let segments = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            for (position, segment) in segments.enumerated() {
                steps.append(
                    contentsOf: try Self.steps(
                        of: segment, isFirst: position == 0, isLast: position == segments.count - 1))
            }
        }
        guard steps.count <= Self.maximumSteps else {
            throw Problem(reason: "has more than \(Self.maximumSteps) steps")
        }
        self.steps = steps
    }

    private static func steps(of segment: String, isFirst: Bool, isLast: Bool) throws(Problem) -> [Step] {
        var name = segment
        var brackets = ""
        if let open = segment.firstIndex(of: "[") {
            name = String(segment[..<open])
            brackets = String(segment[open...])
        }
        var result: [Step] = []
        if name.hasPrefix("@") {
            guard isLast, brackets.isEmpty, name.count > 1, isPlainName(String(name.dropFirst())) else {
                throw Problem(reason: "uses @ other than as an attribute name that ends the path")
            }
            return [.attribute(String(name.dropFirst()))]
        }
        if name.isEmpty {
            guard isFirst, !brackets.isEmpty else { throw Problem(reason: "has an empty name") }
        } else {
            guard isPlainName(name) else { throw Problem(reason: "has a name with a character a path does not allow") }
            result.append(.name(name))
        }
        var rest = Substring(brackets)
        while !rest.isEmpty {
            guard rest.first == "[", let close = rest.firstIndex(of: "]") else {
                throw Problem(reason: "has a bracket that is not closed or text after one")
            }
            let inner = rest[rest.index(after: rest.startIndex)..<close]
            if inner == "*" {
                result.append(.all)
            } else if !inner.isEmpty, inner.count <= 6, inner.allSatisfy({ $0.isASCII && $0.isNumber }),
                let index = Int(inner)
            {
                result.append(.index(index))
            } else {
                throw Problem(reason: "has a bracket that is neither [*] nor a whole number")
            }
            rest = rest[rest.index(after: close)...]
        }
        return result
    }

    private static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty
            && name.unicodeScalars.allSatisfy { scalar in
                !"[].@\"'\\{}".unicodeScalars.contains(scalar) && !CharacterSet.whitespacesAndNewlines.contains(scalar)
                    && scalar.value >= 32
            }
    }

    /// Whether the path ends in an attribute step, which only an XML record has.
    public var readsAnAttribute: Bool {
        if case .attribute? = steps.last { return true }
        return false
    }

    // MARK: Reading

    /// The nodes the path reaches from `node`, in document order.
    func nodes(in node: RecordTree) -> [RecordTree] {
        var current = [node]
        for step in steps {
            var next: [RecordTree] = []
            for item in current {
                switch (step, item) {
                case (.name(let name), .object(let fields)):
                    if let found = fields[name] { next.append(found) }
                case (.name(let name), .array(let items)):
                    for element in items {
                        if case .object(let fields) = element, let found = fields[name] { next.append(found) }
                    }
                case (.attribute(let name), .object(let fields)):
                    if let found = fields["@" + name] { next.append(found) }
                case (.attribute(let name), .array(let items)):
                    for element in items {
                        if case .object(let fields) = element, let found = fields["@" + name] { next.append(found) }
                    }
                case (.all, .array(let items)): next.append(contentsOf: items)
                case (.all, _): next.append(item)
                case (.index(let index), .array(let items)):
                    if items.indices.contains(index) { next.append(items[index]) }
                case (.index(let index), _):
                    if index == 0 { next.append(item) }
                default: break
                }
            }
            current = next
        }
        return current
    }

    /// The text the path reaches from `node`: each scalar, an element's own text when it also has children or
    /// attributes, an array's elements in turn, and nothing for a null or a missing place.
    func strings(in node: RecordTree) -> [String] {
        nodes(in: node).flatMap(\.texts)
    }
}
