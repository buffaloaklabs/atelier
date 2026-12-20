import AtelierCore
import Foundation

/// The constants of the host and program protocol, version 1 (decision 961).
public enum ProgramProtocol {
    public static let version = 1
    public static let formatVersion = 1
    /// The longest line a program may write, in bytes.
    public static let maximumLine = 1_048_576
    /// The longest line the host writes, in bytes: room for a response body of `PluginCeilings.programResponseBytes`
    /// as base64 with its headers (decision 1150). A response whose line would be longer is a `tooLarge` fetch error.
    public static let maximumHostLine = 16 * 1_048_576
    /// The longest `state` cursor, in bytes.
    public static let maximumCursorBytes = 4_096
    /// The longest `problem` or `error` message kept, in characters.
    public static let maximumMessageLength = 500
    /// The most headers a response carries to the program, and the longest a header's value.
    public static let maximumResponseHeaders = 64
    public static let maximumHeaderValue = 2_000
    /// The most headers and the largest body a `fetch` may ask the host to send.
    public static let maximumRequestHeaders = 32
    public static let host = "drawing-room/1"
}

/// Why a line from a program is not a message of the protocol. The text never carries the line.
public struct ProgramProtocolError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String
    public init(_ description: String) { self.description = description }
}

/// What a program says (decision 961), parsed and bounded. A `product` keeps its line's JSON apart from `id`, for the
/// catalog reader's own checks.
public enum ProgramMessage: Sendable, Equatable {
    public enum ErrorKind: String, Sendable, Equatable, CaseIterable {
        case auth, rateLimited, unavailable, badRequest, `internal`
    }

    case hello(protocol: Int, formatVersion: Int, id: String, version: String, capabilities: [String])
    case fetch(id: String, method: String, url: String, headers: [String: String], body: String?)
    case check(ok: Bool, message: String?)
    case header(source: String?, termsVersion: String?, terms: CatalogTerms?)
    case product(line: Data)
    case delete(itemID: String)
    case state(cursor: String)
    case progress(done: Int, estimatedTotal: Int?)
    case problem(String)
    case error(kind: ErrorKind, message: String, fatal: Bool)
    case done(count: Int, complete: Bool, fetches: Int)

    /// The message in `line` (without its line feed), or why it is refused. `requestID` is the host's current request:
    /// a message that carries another `id` is refused.
    public static func parse(_ line: Data, requestID: Int?) throws(ProgramProtocolError) -> ProgramMessage {
        guard line.count <= ProgramProtocol.maximumLine else { throw ProgramProtocolError("a line is too long") }
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            throw ProgramProtocolError("a line is not a JSON object")
        }
        guard let type = object["type"] as? String else { throw ProgramProtocolError("a message has no type") }
        if let id = object["id"], type != "fetch", type != "hello" {
            guard let number = Self.strictInteger(id), number == requestID else {
                throw ProgramProtocolError("a \(shown(type)) message carries an id that is not the request's")
            }
        }
        func text(_ key: String) throws(ProgramProtocolError) -> String {
            guard let value = object[key] as? String else {
                throw ProgramProtocolError("a \(shown(type)) message has no text \(key)")
            }
            return value
        }
        func integer(_ key: String) throws(ProgramProtocolError) -> Int {
            guard let value = Self.strictInteger(object[key]) else {
                throw ProgramProtocolError("a \(shown(type)) message has no whole number \(key)")
            }
            return value
        }
        switch type {
        case "hello":
            guard let capabilities = object["capabilities"] as? [String] else {
                throw ProgramProtocolError("the hello names no capabilities")
            }
            return .hello(
                protocol: try integer("protocol"), formatVersion: try integer("formatVersion"), id: try text("id"),
                version: try text("version"), capabilities: capabilities)
        case "fetch":
            let id = try text("id")
            guard !id.isEmpty, id.utf8.count <= 64 else { throw ProgramProtocolError("a fetch id is empty or long") }
            var headers: [String: String] = [:]
            if let given = object["headers"] {
                guard let map = given as? [String: String], map.count <= ProgramProtocol.maximumRequestHeaders else {
                    throw ProgramProtocolError("a fetch's headers are not a short map of text")
                }
                headers = map
            }
            var body: String?
            if let given = object["body"] {
                guard let value = given as? String else { throw ProgramProtocolError("a fetch's body is not text") }
                body = value
            }
            return .fetch(id: id, method: try text("method"), url: try text("url"), headers: headers, body: body)
        case "check":
            guard let ok = Self.strictBoolean(object["ok"]) else {
                throw ProgramProtocolError("a check reply has no ok")
            }
            return .check(
                ok: ok,
                message: (object["message"] as? String).map { String($0.prefix(ProgramProtocol.maximumMessageLength)) })
        case "header":
            var terms: CatalogTerms?
            if let raw = object["terms"] {
                guard JSONSerialization.isValidJSONObject(raw),
                    let data = try? JSONSerialization.data(withJSONObject: raw),
                    let decoded = try? ContractCoding.decoder.decode(CatalogTerms.self, from: data)
                else { throw ProgramProtocolError("the header's terms do not read") }
                terms = decoded
            }
            if let version = object["formatVersion"] {
                guard Self.strictInteger(version) == CatalogHeader.currentFormatVersion else {
                    throw ProgramProtocolError("the header names a format version this build does not read")
                }
            }
            return .header(
                source: object["source"] as? String, termsVersion: object["termsVersion"] as? String, terms: terms)
        case "product":
            var copy = object
            copy["id"] = nil
            guard let data = try? JSONSerialization.data(withJSONObject: copy, options: [.sortedKeys]) else {
                throw ProgramProtocolError("a product does not write")
            }
            return .product(line: data)
        case "delete":
            let itemID = try text("itemID")
            guard !itemID.isEmpty else { throw ProgramProtocolError("a delete has an empty itemID") }
            return .delete(itemID: itemID)
        case "state":
            let cursor = try text("cursor")
            guard cursor.utf8.count <= ProgramProtocol.maximumCursorBytes else {
                throw ProgramProtocolError("a state cursor is longer than \(ProgramProtocol.maximumCursorBytes) bytes")
            }
            return .state(cursor: cursor)
        case "progress":
            return .progress(done: try integer("done"), estimatedTotal: Self.strictInteger(object["estimatedTotal"]))
        case "problem":
            return .problem(String(try text("message").prefix(ProgramProtocol.maximumMessageLength)))
        case "error":
            guard let kind = ErrorKind(rawValue: try text("kind")) else {
                throw ProgramProtocolError("an error names a kind the protocol does not have")
            }
            return .error(
                kind: kind, message: String(try text("message").prefix(ProgramProtocol.maximumMessageLength)),
                fatal: Self.strictBoolean(object["fatal"]) ?? false)
        case "done":
            guard let complete = Self.strictBoolean(object["complete"]) else {
                throw ProgramProtocolError("the done message does not say whether it is complete")
            }
            return .done(count: try integer("count"), complete: complete, fetches: try integer("fetches"))
        default:
            throw ProgramProtocolError("a message has the type \(shown(type)), which the protocol does not have")
        }
    }

    /// A JSON integer: not a boolean (which Foundation reads as the numbers 0 and 1) and not a fraction.
    private static func strictInteger(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        guard double == double.rounded(), abs(double) < 9e15 else { return nil }
        return number.intValue
    }

    /// A JSON `true` or `false`, and not the number 1 or 0.
    private static func strictBoolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    /// A type name cut short and made printable, so an error never carries a program's text whole.
    private static func shown(_ text: String) -> String {
        "\""
            + String(
                text.unicodeScalars.filter { $0.isASCII && $0.value > 32 && $0.value < 127 }.prefix(30).map(
                    Character.init)) + "\""
    }
}

/// What the host says, each as one line of compact JSON with sorted keys (decision 961).
public enum HostMessage: Sendable, Equatable {
    case hello
    /// `settings` holds each declared setting's value, and for a secret `{"secret": true, "set": <bool>}`. `state` is the
    /// cursor the program's last `state` message gave in an earlier run of the pass under way, sent as
    /// `{"cursor": <text>}`, or `null` at the start of a pass (decision 1151).
    case read(id: Int, settings: [String: SettingValue], state: String? = nil, limit: Int?, offline: Bool)
    case check(id: Int, settings: [String: SettingValue])
    case response(id: String, status: Int, headers: [String: String], body: Data)
    case fetchError(id: String, kind: FetchErrorKind, message: String)
    case cancel
    case shutdown

    public enum SettingValue: Sendable, Equatable {
        case text(String)
        /// A secret: only whether it is set, never its value (decision 962).
        case secret(isSet: Bool)
    }

    public enum FetchErrorKind: String, Sendable, Equatable, CaseIterable {
        case refused, tooLarge, timedOut, unreachable, canceled
    }

    /// The line, with its line feed.
    public func encoded() -> Data {
        var object: [String: Any]
        switch self {
        case .hello:
            object = [
                "type": "hello", "protocols": [ProgramProtocol.version],
                "formatVersions": [ProgramProtocol.formatVersion], "host": ProgramProtocol.host,
            ]
        case .read(let id, let settings, let state, let limit, let offline):
            object = [
                "type": "read", "id": id, "settings": Self.settingsObject(settings),
                "state": state.map { ["cursor": $0] as Any } ?? NSNull(),
                "limit": limit as Any? ?? NSNull(), "offline": offline,
            ]
        case .check(let id, let settings):
            object = ["type": "check", "id": id, "settings": Self.settingsObject(settings)]
        case .response(let id, let status, let headers, let body):
            object = ["type": "response", "id": id, "status": status, "headers": Self.trimmed(headers)]
            if let text = String(data: body, encoding: .utf8), !text.unicodeScalars.contains(where: { $0.value == 0 }) {
                object["body"] = text
            } else {
                object["bodyBase64"] = body.base64EncodedString()
            }
        case .fetchError(let id, let kind, let message):
            object = ["type": "fetchError", "id": id, "kind": kind.rawValue, "message": message]
        case .cancel: object = ["type": "cancel"]
        case .shutdown: object = ["type": "shutdown"]
        }
        var data =
            (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data()
        data.append(0x0A)
        return data
    }

    private static func settingsObject(_ settings: [String: SettingValue]) -> [String: Any] {
        settings.mapValues { value -> Any in
            switch value {
            case .text(let text): text
            case .secret(let isSet): ["secret": true, "set": isSet]
            }
        }
    }

    private static func trimmed(_ headers: [String: String]) -> [String: String] {
        var kept: [String: String] = [:]
        for key in headers.keys.sorted().prefix(ProgramProtocol.maximumResponseHeaders) {
            kept[key] = String(headers[key]!.prefix(ProgramProtocol.maximumHeaderValue))
        }
        return kept
    }
}
