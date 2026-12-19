import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// The published specifications, `docs/plugins/protocol.md` and `docs/plugins/format.md` (decision 998), against the
/// code: their versions, and the lists of message types, line types and product fields. A new message or field in the
/// code fails here until the document says it, and so does one the document names that the code does not have.
@Suite("PublishedProtocol")
struct PublishedProtocolTests {
    static let docs = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "docs/plugins", directoryHint: .isDirectory)

    static func text(_ name: String) throws -> String {
        try String(contentsOf: docs.appending(path: name), encoding: .utf8)
    }

    /// The number after `label` on a line of its own.
    static func version(_ label: String, in text: String) -> Int? {
        text.split(separator: "\n").first { $0.hasPrefix(label) }.flatMap {
            Int($0.dropFirst(label.count).trimmingCharacters(in: .whitespaces))
        }
    }

    /// The first backticked word of each row of the first table under `heading`.
    static func firstColumn(under heading: String, in text: String) -> [String] {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: heading) else { return [] }
        var rows: [String] = []
        var inTable = false
        for line in lines[(start + 1)...] {
            if line.hasPrefix("#") { break }
            if line.hasPrefix("|") {
                // The first row is the table's heading.
                defer { inTable = true }
                guard inTable else { continue }
                let cell = line.split(separator: "|", omittingEmptySubsequences: true).first ?? ""
                let parts = cell.split(separator: "`", omittingEmptySubsequences: false)
                if cell.trimmingCharacters(in: .whitespaces).hasPrefix("`"), parts.count > 1 {
                    rows.append(String(parts[1]))
                }
            } else if inTable {
                break
            }
        }
        return rows
    }

    /// Each host message's `type`, from encoding one of every case: a new case fails to compile here until it is
    /// added.
    static var hostTypes: Set<String> {
        let samples: [HostMessage] = [
            .hello, .read(id: 1, settings: [:], limit: nil, offline: false), .check(id: 1, settings: [:]),
            .response(id: "a", status: 200, headers: [:], body: Data()),
            .fetchError(id: "a", kind: .refused, message: ""), .cancel, .shutdown,
        ]
        for sample in samples {
            switch sample {
            case .hello, .read, .check, .response, .fetchError, .cancel, .shutdown: break
            }
        }
        return Set(
            samples.compactMap {
                (try? JSONSerialization.jsonObject(with: $0.encoded()) as? [String: Any])?["type"] as? String
            })
    }

    /// Each program message's `type`, through an exhaustive switch: a new case fails to compile here until it is named.
    static func programType(_ message: ProgramMessage) -> String {
        switch message {
        case .hello: "hello"
        case .fetch: "fetch"
        case .check: "check"
        case .header: "header"
        case .product: "product"
        case .delete: "delete"
        case .state: "state"
        case .progress: "progress"
        case .problem: "problem"
        case .error: "error"
        case .done: "done"
        }
    }

    static let programSamples: [ProgramMessage] = [
        .hello(protocol: 1, formatVersion: 1, id: "a", version: "1", capabilities: []),
        .fetch(id: "a", method: "GET", url: "https://api.example.com/", headers: [:], body: nil),
        .check(ok: true, message: nil), .header(source: nil, termsVersion: nil, terms: nil), .product(line: Data()),
        .delete(itemID: "a"), .state(cursor: ""), .progress(done: 0, estimatedTotal: nil), .problem(""),
        .error(kind: .internal, message: "", fatal: false), .done(count: 0, complete: true, fetches: 0),
    ]

    @Test func theProtocolsVersionsAreTheCodes() throws {
        let text = try Self.text("protocol.md")
        #expect(Self.version("Protocol version:", in: text) == ProgramProtocol.version)
        #expect(Self.version("Catalog format version:", in: text) == ProgramProtocol.formatVersion)
        #expect(text.contains("`\"\(ProgramProtocol.host)\"`"))
    }

    @Test func theHostsMessagesAreTheCodes() throws {
        let documented = Self.firstColumn(under: "## Messages from the host", in: try Self.text("protocol.md"))
        #expect(Set(documented) == Self.hostTypes, "\(documented)")
        #expect(documented.count == Self.hostTypes.count)
    }

    @Test func theProgramsMessagesAreTheCodes() throws {
        let documented = Self.firstColumn(under: "## Messages from the program", in: try Self.text("protocol.md"))
        let coded = Set(Self.programSamples.map(Self.programType))
        #expect(coded.count == Self.programSamples.count)
        #expect(Set(documented) == coded && documented.count == coded.count, "\(documented)")
        // The parser knows each documented type, and refuses one it does not have.
        for type in documented {
            do {
                _ = try ProgramMessage.parse(Data("{\"type\":\"\(type)\"}".utf8), requestID: 1)
            } catch {
                #expect(!error.description.contains("which the protocol does not have"), "\(type)")
            }
        }
        #expect(throws: ProgramProtocolError.self) {
            try ProgramMessage.parse(Data("{\"type\":\"made-up\"}".utf8), requestID: 1)
        }
    }

    @Test func theFormatsVersionLineTypesAndProductFieldsAreTheCodes() throws {
        let text = try Self.text("format.md")
        #expect(Self.version("Catalog format version:", in: text) == CatalogHeader.currentFormatVersion)
        let lines = Self.firstColumn(under: "## Line types", in: text)
        #expect(lines == CatalogLine.Tag.allCases.map(\.rawValue))
        let fields = Self.firstColumn(under: "### `product`", in: text)
        #expect(Set(fields) == CatalogProduct.knownKeys && fields.count == CatalogProduct.knownKeys.count, "\(fields)")
    }

    @Test func theErrorKindsAreTheCodes() throws {
        let text = try Self.text("protocol.md")
        #expect(
            Self.firstColumn(under: "### Fetch error kinds", in: text)
                == HostMessage.FetchErrorKind.allCases.map(\.rawValue))
        #expect(
            Self.firstColumn(under: "### Error kinds", in: text) == ProgramMessage.ErrorKind.allCases.map(\.rawValue))
    }

    /// The limits the document states are the code's (decision 1006): each constant, written as the document writes it.
    @Test func theLimitsAreTheCodes() throws {
        let text = try Self.text("protocol.md")
        func grouped(_ value: Int) -> String {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "en_US")
            return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
        }
        let stated = [
            "\(grouped(ProgramProtocol.maximumLine)) bytes (1 MiB)",
            "\(grouped(PluginCeilings.programResponseBytes)) bytes (8 MiB)",
            "\(grouped(ProgramProtocol.maximumHostLine)) bytes (16 MiB)",
            "at most \(grouped(PluginCeilings.programGivenAddresses)) such addresses",
            "\(grouped(ProgramProtocol.maximumCursorBytes)) bytes",
            "cut to \(ProgramProtocol.maximumMessageLength) characters",
            "at most \(ProgramProtocol.maximumResponseHeaders) headers",
            "cut to \(grouped(ProgramProtocol.maximumHeaderValue)) characters",
            "at most \(ProgramProtocol.maximumRequestHeaders) text values",
            "| \(Int(PluginCeilings.helloSeconds)) seconds |",
            "| \(Int(PluginCeilings.checkSeconds)) seconds between messages |",
            "| \(Int(PluginCeilings.silenceSeconds)) seconds between messages",
            "at most \(grouped(Int(PluginCeilings.maxRunSeconds))) seconds",
            "\(grouped(PluginCeilings.programMaxFetches)), and \(grouped(Int(PluginCeilings.programMaxResponseBytes))) bytes",
            "\(grouped(PluginCeilings.programMaxNoiseMessages)) `state`",
            "at most \(grouped(PluginCeilings.maxRecords)))",
            "\(Int(PluginCeilings.cancelGraceSeconds)) seconds for the program to exit",
            "\(PluginCeilings.programCPUSeconds) seconds of CPU",
            "\(PluginCeilings.programOpenFiles) open files",
        ]
        for phrase in stated { #expect(text.contains(phrase), "\(phrase)") }
    }
}
