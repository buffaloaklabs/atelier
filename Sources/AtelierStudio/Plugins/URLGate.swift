import Foundation

/// The host's judgment of every address a plugin run touches (decision 916). It judges names as written: a public name
/// that resolves to a private address is not caught here, as decision 459 admits for the listing importer.
///
/// - Fetching and media: `https`, port 443 or none, no user name or password, no fragment, a host that is exactly one
///   of the plugin's declared hosts (any case, one trailing dot ignored), and never an IP address in any notation.
/// - A record's page link: public `https`, no address literal or credentials, any host; it is a link, never fetched.
public struct URLGate: Sendable {
    public enum Verdict: Sendable, Equatable {
        case allowed
        /// Why not; the reason names no query, user name or secret.
        case refused(String)

        public var isAllowed: Bool { self == .allowed }
    }

    private let hosts: Set<String>

    public init(hosts: [String]) {
        self.hosts = Set(hosts.map(HostNames.normalized))
    }

    /// Whether `url` may be fetched.
    public func verdict(forFetching url: URL) -> Verdict {
        if case .refused(let why) = Self.structure(of: url) { return .refused(why) }
        guard let host = Self.host(of: url) else { return .refused("the address has no host") }
        if HostNames.isIPLiteral(host) { return .refused("the host \(Self.shown(host)) is an IP address") }
        if let port = url.port, port != 443 { return .refused("port \(port) is not 443") }
        guard hosts.contains(HostNames.normalized(host)) else {
            return .refused("the host \(Self.shown(host)) is not one the plugin declared")
        }
        return .allowed
    }

    /// Whether a record's photo or model `url` may be kept: the rules of fetching, since the index pass fetches it.
    public func verdict(forMedia url: URL) -> Verdict { verdict(forFetching: url) }

    /// Whether a record's page link may be kept: public `https`, no address literal, no credentials.
    public static func verdict(forLink url: URL) -> Verdict {
        if case .refused(let why) = structure(of: url) { return .refused(why) }
        guard let host = host(of: url) else { return .refused("the address has no host") }
        if HostNames.isIPLiteral(host) { return .refused("the host \(shown(host)) is an IP address") }
        guard PublicAddress.isAllowed(url) else { return .refused("the host \(shown(host)) is not public") }
        return .allowed
    }

    // MARK: Parts

    /// `https`, no credentials, no fragment.
    private static func structure(of url: URL) -> Verdict {
        guard url.scheme?.lowercased() == "https" else { return .refused("the address is not https") }
        if url.user() != nil || url.password() != nil { return .refused("the address carries a user name or password") }
        if url.fragment() != nil { return .refused("the address carries a fragment") }
        return .allowed
    }

    private static func host(of url: URL) -> String? {
        guard let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host
    }

    /// A host for a reason: printable ASCII only and cut short, so a reason never carries something odd.
    private static func shown(_ host: String) -> String {
        let safe = host.unicodeScalars.map { $0.isASCII && $0.value > 32 && $0.value < 127 ? Character($0) : "?" }
        return String(safe.prefix(100))
    }
}
