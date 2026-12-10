import Foundation
import Network
import Synchronization

/// The headsets on the network, browsing both service types over Bonjour and joining them by the TXT `id` (ruling
/// 10). No test names it (`AnchoredViewerGuardTests`).
public final class NetworkLinkBrowser: LinkBrowsing {
    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.link.browser")

    public init() {}

    public func peers() -> AsyncStream<[LinkPeer]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [LinkPeer].self, bufferingPolicy: .bufferingNewest(1))
        let found = Mutex<[LinkServiceKind: [UUID: (name: String, instance: String, version: Int?)]]>([:])
        var browsers: [NWBrowser] = []
        for kind in [LinkServiceKind.session, .pairing] {
            let browser = NWBrowser(
                for: .bonjourWithTXTRecord(type: kind.serviceType, domain: nil), using: NWParameters())
            browser.browseResultsChangedHandler = { results, _ in
                var seen: [UUID: (name: String, instance: String, version: Int?)] = [:]
                for result in results {
                    guard case .service(let instance, _, _, _) = result.endpoint,
                        case .bonjour(let txt) = result.metadata,
                        let idText = txt["id"], let id = UUID(uuidString: idText)
                    else { continue }
                    let prefix = id.uuidString + " "
                    let name = instance.hasPrefix(prefix) ? String(instance.dropFirst(prefix.count)) : instance
                    seen[id] = (name, instance, txt["v"].flatMap { Int($0) })
                }
                let peers = found.withLock { found in
                    found[kind] = seen
                    return Self.join(found)
                }
                continuation.yield(peers)
            }
            browser.start(queue: queue)
            browsers.append(browser)
        }
        let started = browsers
        continuation.onTermination = { _ in
            for browser in started {
                browser.cancel()
            }
        }
        return stream
    }

    private static func join(_ found: [LinkServiceKind: [UUID: (name: String, instance: String, version: Int?)]])
        -> [LinkPeer]
    {
        let sessions = found[.session] ?? [:]
        let pairings = found[.pairing] ?? [:]
        return Set(sessions.keys).union(pairings.keys).map { id in
            let any = sessions[id] ?? pairings[id]!
            return LinkPeer(
                id: id, name: any.name, offersPairing: pairings[id] != nil,
                service: sessions[id]?.instance ?? any.instance, pairingService: pairings[id]?.instance,
                linkVersion: any.version)
        }
        .sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
    }
}
