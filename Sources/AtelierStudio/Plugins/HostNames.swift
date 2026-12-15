import Foundation

/// What a host name may be in a plugin's declaration or a fetched address (decision 916): a DNS name, never an address
/// written in any notation the resolver would read as one.
enum HostNames {
    /// `host` lowercased with at most one trailing dot removed.
    static func normalized(_ host: String) -> String {
        var text = host.lowercased()
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Whether `host` reads as an IP address in any notation: colons (IPv6, brackets), a name whose labels are all
    /// numbers in decimal, hexadecimal (`0x7f`) or octal (`017700000001`), or whose last label is a number, which the
    /// resolver also reads as an address (`127.1`, `1.2.3.4.5`).
    static func isIPLiteral(_ host: String) -> Bool {
        let text = normalized(host)
        if text.isEmpty || text.contains(":") || text.contains("[") || text.contains("]") { return true }
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        if labels.allSatisfy(isNumericLabel) { return true }
        return labels.last.map(isNumericLabel) ?? true
    }

    /// A label the resolver reads as a number: decimal digits, or `0x` and hex digits.
    private static func isNumericLabel(_ label: Substring) -> Bool {
        let lower = label.lowercased()
        if lower.hasPrefix("0x") { return lower.dropFirst(2).allSatisfy(\.isHexDigit) }
        return !lower.isEmpty && lower.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Why `host` cannot be declared by a plugin, or `nil` when it can: a lowercase DNS name with at least one dot, no
    /// wildcard, port, credentials or address, and not a local or internal name.
    static func declarationProblem(_ host: String) -> String? {
        if host.isEmpty { return "is empty" }
        if host != host.lowercased() { return "must be lowercase" }
        if host.contains("*") { return "may not be a wildcard" }
        if host.contains(":") && !host.contains("[") { return "may not carry a port" }
        if isIPLiteral(host) { return "may not be an IP address" }
        if host.utf8.count > 253 { return "is too long" }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return "must be a DNS name with at least one dot" }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
                label.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 })
            else { return "is not a DNS name (letters, digits and hyphens, in labels)" }
        }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal") || host.hasSuffix(".home.arpa")
        {
            return "may not be a local or internal name"
        }
        return nil
    }
}
