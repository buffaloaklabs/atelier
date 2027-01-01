import Foundation

/// The hosts one pass has asked for photos, and those that have refused, which are asked for nothing more in that pass
/// (decision 2150).
///
/// 401 and 429 refuse the host at once, and so does a 403 from a host that has sent no photo. After a photo has come, a
/// single 403 is read as that file's own, since some file stores answer 403 for a file they lack; the third in a row
/// refuses the host.
struct PhotoHosts {
    /// The 403s in a row that refuse a host that has sent a photo.
    static let mostForbiddenInARow = 3

    private var served: Set<String> = []
    private var forbiddenInARow: [String: Int] = [:]
    private var refused: Set<String> = []

    func hasRefused(_ url: URL) -> Bool { refused.contains(Self.key(url)) }

    /// Notes what the host answered: `nil` for a download that succeeded, else the status that failed it.
    mutating func answered(_ url: URL, status: Int?) {
        let host = Self.key(url)
        switch status {
        case nil:
            served.insert(host)
            forbiddenInARow[host] = nil
        case 401, 429:
            refused.insert(host)
        case 403:
            let count = forbiddenInARow[host, default: 0] + 1
            forbiddenInARow[host] = count
            if !served.contains(host) || count >= Self.mostForbiddenInARow { refused.insert(host) }
        default:
            forbiddenInARow[host] = nil
        }
    }

    private static func key(_ url: URL) -> String { url.host()?.lowercased() ?? "" }
}
