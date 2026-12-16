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
    /// The target of the first link whose `rel` includes `next`, or `nil`.
    static func next(in value: String) -> String? {
        var rest = Substring(value)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">") {
            let target = String(rest[rest.index(after: open)..<close])
            let afterTarget = rest[rest.index(after: close)...]
            let end = afterTarget.firstIndex(of: "<") ?? afterTarget.endIndex
            // The parameters run to the comma before the next `<`.
            var parameters = afterTarget[..<end]
            if let comma = parameters.lastIndex(of: ",") { parameters = parameters[..<comma] }
            for parameter in parameters.split(separator: ";") {
                let pair = parameter.split(separator: "=", maxSplits: 1).map {
                    $0.trimmingCharacters(in: .whitespaces)
                }
                guard pair.count == 2, pair[0].lowercased() == "rel" else { continue }
                let relations = pair[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
                if relations.split(separator: " ").contains("next") { return target }
            }
            rest = afterTarget[end...]
        }
        return nil
    }
}
