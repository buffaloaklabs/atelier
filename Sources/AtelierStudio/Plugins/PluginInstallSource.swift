import Foundation

/// Where a plugin is installed from (decision 915): a folder on this Mac, or an `https` git address. Nothing else: no
/// `http`, `git`, `ssh` or `file` address, no `user@host:path` form, and nothing that starts with a dash and is not an
/// existing folder, so no text can reach a command as an option.
public enum PluginInstallSource: Sendable, Equatable {
    case folder(URL)
    case git(URL)

    /// `text` as a source: an `https://` address, or a path that is an existing folder (relative to `baseDirectory`,
    /// else the current folder). Anything else is refused, with a reason that names no secret.
    public static func parse(
        _ text: String, baseDirectory: URL? = nil
    ) throws(PluginInstallError) -> PluginInstallSource {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .refusedSource("nothing was named") }
        guard !trimmed.contains(where: { $0.isNewline || $0.unicodeScalars.contains { $0.value < 32 } }) else {
            throw .refusedSource("it holds a control character")
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("https://") { return .git(try httpsURL(trimmed)) }
        if let scheme = lower.range(of: "://") {
            let name = lower[..<scheme.lowerBound]
            throw .refusedSource("\(name):// is not allowed; use an https:// address or a folder")
        }
        if lower.hasPrefix("file:") { throw .refusedSource("file: is not allowed; name the folder by its path") }
        if looksLikeSCPAddress(trimmed) {
            throw .refusedSource("an ssh-style address is not allowed; use an https:// address")
        }
        let base = baseDirectory ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let expanded = (trimmed as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, relativeTo: base).standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw .refusedSource("\(shown(trimmed)) is not an https:// address and no such folder exists")
        }
        guard isDirectory.boolValue else { throw .notADirectory(url.path) }
        return .folder(url)
    }

    /// `https://host/path`: a public DNS host, no user name or password, no query and no fragment.
    private static func httpsURL(_ text: String) throws(PluginInstallError) -> URL {
        let afterScheme = text.dropFirst("https://".count)
        let authority = afterScheme.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if authority.isEmpty { throw .refusedSource("the address has no host") }
        if authority.contains("@") { throw .refusedSource("an address with a user name or password is not allowed") }
        if text.contains("#") { throw .refusedSource("an address with a fragment is not allowed") }
        if text.contains("?") { throw .refusedSource("an address with a query is not allowed") }
        guard let url = URL(string: text), let host = url.host(percentEncoded: false), !host.isEmpty else {
            throw .refusedSource("the address does not read")
        }
        if let port = url.port, port != 443 { throw .refusedSource("only port 443 is allowed") }
        if HostNames.isIPLiteral(host) { throw .refusedSource("an address that names an IP address is not allowed") }
        guard PublicAddress.isAllowed(url) else { throw .refusedSource("the host \(shown(host)) is not a public host") }
        return url
    }

    /// `git@host:owner/repo`: a colon before any slash, with no scheme.
    private static func looksLikeSCPAddress(_ text: String) -> Bool {
        guard let colon = text.firstIndex(of: ":") else { return false }
        if let slash = text.firstIndex(of: "/"), slash < colon { return false }
        return text.contains("@") || text.distance(from: text.startIndex, to: colon) > 1
    }

    private static func shown(_ text: String) -> String {
        String(text.prefix(80))
    }
}
