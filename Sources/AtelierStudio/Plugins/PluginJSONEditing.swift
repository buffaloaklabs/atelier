import AtelierCore
import Foundation

extension PluginJSON {
    /// The JSON text of the value, sorted keys.
    func requestBody() throws -> Data { try ContractCoding.encoder.encode(self) }

    /// This value with `value` written at the dotted `names`, objects made on the way; a non-object on the way is
    /// replaced.
    func setting(_ names: [String], to value: PluginJSON) -> PluginJSON {
        guard let first = names.first else { return value }
        var fields: [String: PluginJSON] = [:]
        if case .object(let existing) = self { fields = existing }
        fields[first] = (fields[first] ?? .object([:])).setting(Array(names.dropFirst()), to: value)
        return .object(fields)
    }
}

/// A response's `Link` header, read for the address `rel="next"` names (RFC 8288).
enum LinkHeader {
    /// The target of the first link whose `rel` includes `next`, or `nil`. A comma inside a quoted parameter, or inside
    /// the `<…>` target, does not end a link.
    static func next(in value: String) -> String? {
        var characters = Substring(value)
        while let open = characters.firstIndex(of: "<"), let close = characters[open...].firstIndex(of: ">") {
            let target = String(characters[characters.index(after: open)..<close])
            characters = characters[characters.index(after: close)...]
            var parameters: [(name: String, value: String)] = []
            // Parameters run to the next comma outside quotes.
            var token = ""
            var quoted = false
            var ended = false
            var consumed = characters.startIndex
            for index in characters.indices where !ended {
                let character = characters[index]
                consumed = characters.index(after: index)
                if character == "\"" {
                    quoted.toggle()
                    token.append(character)
                } else if character == ",", !quoted {
                    ended = true
                } else if character == ";", !quoted {
                    parameters.append(split(token))
                    token = ""
                } else {
                    token.append(character)
                }
            }
            parameters.append(split(token))
            characters = characters[consumed...]
            for parameter in parameters where parameter.name == "rel" {
                if parameter.value.lowercased().split(separator: " ").contains("next") { return target }
            }
        }
        return nil
    }

    private static func split(_ token: String) -> (name: String, value: String) {
        let pair = token.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        let name = pair[0].trimmingCharacters(in: .whitespaces).lowercased()
        let value = pair.count > 1 ? pair[1].trimmingCharacters(in: .whitespaces) : ""
        return (name, value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
    }
}
