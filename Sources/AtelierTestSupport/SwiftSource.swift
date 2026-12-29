import Foundation

/// A Swift file read as text by the guard tests: its imports, its calls to a name, and what encloses a place in it. It
/// knows comments, string literals and brackets, and nothing else of the language.
public struct SwiftSource: Sendable {
    public let text: String
    private let bytes: [UInt8]
    /// `bytes` with every comment and string literal blanked, so a bracket in one is not counted.
    private let code: [UInt8]

    public init(_ text: String) {
        self.text = text
        bytes = Array(text.utf8)
        code = Self.blanked(bytes)
    }

    /// Every Swift file under `folder`, at any depth, by its path from there, in order.
    public static func files(under folder: URL) throws -> [(path: String, text: String)] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }.sorted()
            .map { ($0, try String(contentsOf: folder.appending(path: $0), encoding: .utf8)) }
    }

    // MARK: Imports

    /// The modules `text` imports, in order, with every form of import `importedModule(_:)` reads.
    public static func importedModules(in text: String) -> [String] {
        text.split(separator: "\n").compactMap { importedModule(String($0)) }
    }

    /// The module a line imports, whatever its attributes, access level, kind or indentation; `nil` for any other line.
    public static func importedModule(_ line: String) -> String? {
        // Few lines hold the word, and matching every line of a target takes most of a guard's time.
        guard line.contains("import") else { return nil }
        let pattern =
            /^(@\w+(\([^)]*\))?\s+)*((public|package|internal|fileprivate|private)\s+)?import\s+((struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_]\w*)/
        let trimmed = line.drop { $0.isWhitespace }
        guard let match = trimmed.prefixMatch(of: pattern) else { return nil }
        return String(match.output.7)
    }

    // MARK: Calls

    /// A place in the file where a name is called.
    public struct Call: Sendable {
        /// Where the call starts, and where it ends after its closing parenthesis.
        let start: Int
        let end: Int
        /// The text between its parentheses.
        public let arguments: String
        /// The line it starts on, from 1.
        public let line: Int
    }

    /// Every call of `name`, such as `ListingCommand.Generate.parse`, outside comments and strings.
    public func calls(to name: String) -> [Call] {
        places(of: name + "(", in: code).compactMap { start in
            // A longer name that ends in this one is another name.
            if start > 0, Self.isNamePart(code[start - 1]) { return nil }
            return call(from: start, openedAt: start + name.utf8.count)
        }
    }

    /// Every place the file holds `literal`, strings included, as a call with no arguments.
    public func mentions(of literal: String) -> [Call] {
        places(of: literal, in: bytes).map {
            Call(start: $0, end: $0 + literal.utf8.count, arguments: "", line: line(of: $0))
        }
    }

    /// The method called on what `call` returns, such as `execute` in `Generate.parse([]).execute(console:)`.
    public func chainedMethod(after call: Call) -> String? {
        var index = call.end
        while index < code.count, Self.isSpace(code[index]) { index += 1 }
        guard index < code.count, code[index] == UInt8(ascii: ".") else { return nil }
        let name = code[(index + 1)...].prefix(while: Self.isNamePart)
        return name.isEmpty ? nil : String(decoding: name, as: UTF8.self)
    }

    // MARK: Enclosing blocks

    /// The head of each block `call` is in, outermost first: `func edits() async throws`, or
    /// `try await ListingCommand.$editor.withValue(editor)`.
    public func enclosingHeads(of call: Call) -> [String] {
        openBraces(at: call.start).map(head(ofBraceAt:))
    }

    /// The name of the innermost function `call` is in.
    public func functionName(around call: Call) -> String? {
        enclosingHeads(of: call).reversed().lazy.compactMap(Self.functionName(inHead:)).first
    }

    /// The calls of `method` on a named value, such as `command.execute(`, in the innermost function `call` is in. One
    /// made on a call's result is not listed: `chainedMethod(after:)` finds it.
    public func callsOnNames(of method: String, inTheFunctionAround call: Call) -> [Call] {
        let function = openBraces(at: call.start).last { Self.functionName(inHead: head(ofBraceAt: $0)) != nil }
        guard let open = function else { return [] }
        let end = closing(from: open) ?? code.count
        return places(of: "." + method + "(", in: code).compactMap { start in
            guard start > open, start < end else { return nil }
            let before = code[..<start].last { !Self.isSpace($0) }
            guard let before, Self.isNamePart(before) else { return nil }
            return self.call(from: start, openedAt: start + method.utf8.count + 1)
        }
    }

    private static func functionName(inHead head: String) -> String? {
        head.firstMatch(of: #/\bfunc\s+(\w+)/#).map { String($0.output.1) }
            ?? (head.contains(#/\binit\s*[(<?]/#) ? "init" : nil)
    }

    // MARK: Reading bytes

    private func call(from start: Int, openedAt open: Int) -> Call? {
        guard let close = closing(from: open) else { return nil }
        return Call(
            start: start, end: close + 1, arguments: String(decoding: bytes[(open + 1)..<close], as: UTF8.self),
            line: line(of: start))
    }

    private func line(of index: Int) -> Int { bytes[..<index].count { $0 == UInt8(ascii: "\n") } + 1 }

    private func places(of word: String, in source: [UInt8]) -> [Int] {
        let word = Array(word.utf8)
        guard let first = word.first, source.count >= word.count else { return [] }
        return (0...(source.count - word.count)).filter {
            source[$0] == first && source[$0..<($0 + word.count)].elementsEqual(word)
        }
    }

    /// The bracket that closes the one at `open`.
    private func closing(from open: Int) -> Int? {
        var depth = 0
        for index in open..<code.count {
            if Self.opens(code[index]) { depth += 1 }
            if Self.closes(code[index]) { depth -= 1 }
            if depth == 0 { return index }
        }
        return nil
    }

    private func openBraces(at place: Int) -> [Int] {
        var open: [Int] = []
        for index in 0..<place {
            if code[index] == UInt8(ascii: "{") { open.append(index) }
            if code[index] == UInt8(ascii: "}") { _ = open.popLast() }
        }
        return open
    }

    /// The statement a brace opens the block of: back to the line's start, over the lines its brackets span.
    private func head(ofBraceAt brace: Int) -> String {
        var depth = 0
        var start = brace
        while start > 0 {
            let byte = code[start - 1]
            if Self.closes(byte) { depth += 1 }
            if Self.opens(byte) {
                if depth == 0 { break }
                depth -= 1
            }
            if byte == UInt8(ascii: "\n"), depth == 0 { break }
            start -= 1
        }
        return String(decoding: code[start..<brace], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func opens(_ byte: UInt8) -> Bool { "([{".utf8.contains(byte) }
    private static func closes(_ byte: UInt8) -> Bool { ")]}".utf8.contains(byte) }
    private static func isSpace(_ byte: UInt8) -> Bool { " \t\n\r".utf8.contains(byte) }
    private static func isNamePart(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "_") || byte >= 0x80 || (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A)
    }

    // MARK: Blanking

    private static func blanked(_ bytes: [UInt8]) -> [UInt8] {
        var code = bytes
        func blank(_ range: Range<Int>) {
            for index in range where bytes[index] != UInt8(ascii: "\n") { code[index] = UInt8(ascii: " ") }
        }
        var index = 0
        while index < bytes.count {
            let end: Int?
            if starts(bytes, at: index, with: "//") {
                end = bytes[index...].firstIndex(of: UInt8(ascii: "\n")) ?? bytes.count
            } else if starts(bytes, at: index, with: "/*") {
                end = endOfComment(bytes, from: index)
            } else {
                end = endOfString(bytes, from: index)
            }
            if let end {
                blank(index..<end)
                index = end
            } else {
                index += 1
            }
        }
        return code
    }

    private static func starts(_ bytes: [UInt8], at index: Int, with word: String) -> Bool {
        bytes[index...].starts(with: word.utf8)
    }

    private static func endOfComment(_ bytes: [UInt8], from start: Int) -> Int {
        var depth = 0
        var index = start
        while index < bytes.count {
            if starts(bytes, at: index, with: "/*") {
                depth += 1
                index += 2
            } else if starts(bytes, at: index, with: "*/") {
                depth -= 1
                index += 2
                if depth == 0 { return index }
            } else {
                index += 1
            }
        }
        return bytes.count
    }

    /// Where the string literal that starts at `start` ends, or nil when none starts there: plain, multi-line or raw,
    /// with what it interpolates.
    private static func endOfString(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start
        while index < bytes.count, bytes[index] == UInt8(ascii: "#") { index += 1 }
        guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return nil }
        let hashes = String(repeating: "#", count: index - start)
        let isMultiline = starts(bytes, at: index, with: "\"\"\"")
        let quotes = isMultiline ? "\"\"\"" : "\""
        index += quotes.utf8.count
        while index < bytes.count {
            if starts(bytes, at: index, with: quotes + hashes) { return index + quotes.utf8.count + hashes.utf8.count }
            if !isMultiline, bytes[index] == UInt8(ascii: "\n") { return index }
            guard starts(bytes, at: index, with: "\\" + hashes) else {
                index += 1
                continue
            }
            index += 1 + hashes.utf8.count
            guard index < bytes.count, bytes[index] == UInt8(ascii: "(") else {
                index += 1
                continue
            }
            var depth = 0
            while index < bytes.count {
                if let end = endOfString(bytes, from: index) {
                    index = end
                    continue
                }
                if bytes[index] == UInt8(ascii: "(") { depth += 1 }
                if bytes[index] == UInt8(ascii: ")") { depth -= 1 }
                index += 1
                if depth == 0 { break }
            }
        }
        return bytes.count
    }
}
