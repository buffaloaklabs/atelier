import Foundation

/// Whether a web address may be fetched by the listing importer: `http` or `https` to a public host, never this Mac,
/// a `.local` name or a private, loopback or link-local address, whether a page names it or a redirect leads to it
/// (decision 459). It judges the address as written; a public name that resolves to a private address is not caught.
public enum PublicAddress {
    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        while host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal")
            || host.hasSuffix(".home.arpa") || !host.contains(where: { $0 == "." || $0 == ":" })
        {
            return false
        }
        if let octets = ipv4(host) { return isPublic(ipv4: octets) }
        if host.contains(":") { return isPublic(ipv6: host) }
        // A name whose labels are all numbers, decimal or `0x` hex, that is not a plain dotted quad (`2130706433`,
        // `127.1`, `0x7f.0.0.1`) is refused: the resolver reads it as an address (the re-review's R4).
        if host.split(separator: ".").allSatisfy(Self.isNumericLabel) { return false }
        return true
    }

    /// A label the resolver reads as a number: decimal digits, or `0x` and hex digits.
    private static func isNumericLabel(_ label: Substring) -> Bool {
        let lower = label.lowercased()
        if lower.hasPrefix("0x") { return lower.dropFirst(2).allSatisfy(\.isHexDigit) }
        return !lower.isEmpty && lower.allSatisfy(\.isNumber)
    }

    private static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.count <= 3, part.allSatisfy(\.isNumber), let value = Int(part), value <= 255
            else { return nil }
            return value
        }
        return octets.count == 4 ? octets : nil
    }

    private static func isPublic(ipv4 o: [Int]) -> Bool {
        switch (o[0], o[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return false
        case (172, 16...31), (100, 64...127): return false
        case (224...255, _): return false
        default: return true
        }
    }

    private static func isPublic(ipv6 host: String) -> Bool {
        let address = host.split(separator: "%").first.map(String.init) ?? host
        if address == "::1" || address == "::" { return false }
        if address.hasPrefix("fc") || address.hasPrefix("fd") || address.hasPrefix("fe8") || address.hasPrefix("fe9")
            || address.hasPrefix("fea") || address.hasPrefix("feb") || address.hasPrefix("ff")
        {
            return false
        }
        // An IPv4 address written as IPv6 (`::ffff:10.0.0.1`) is judged as IPv4.
        if let last = address.split(separator: ":").last, let octets = ipv4(String(last)) {
            return isPublic(ipv4: octets)
        }
        return true
    }
}
