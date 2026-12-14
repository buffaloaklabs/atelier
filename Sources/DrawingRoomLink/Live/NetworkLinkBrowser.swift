import Foundation
import Network
import Synchronization

/// The headsets on the network, browsing both service types over Bonjour and joining them by the TXT `id` (ruling 10).
/// A browser that fails, or whose Bonjour connection dies, is replaced (decision 861). No test names it
/// (`AnchoredViewerGuardTests`).
public final class NetworkLinkBrowser: LinkBrowsing {
    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.link.browser")

    public init() {}

    public func peers() -> AsyncStream<[LinkPeer]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [LinkPeer].self, bufferingPolicy: .bufferingNewest(1))
        let found = Mutex<[LinkServiceKind: [UUID: (name: String, instance: String, version: Int?)]]>([:])
        // The browser running for each kind, nil once the stream ends.
        let running = Mutex<[LinkServiceKind: NWBrowser]?>([:])
        let queue = self.queue
        @Sendable func browse(_ kind: LinkServiceKind) {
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
            browser.stateUpdateHandler = { state in
                // A browser that failed, or whose Bonjour connection died (decision 861), never comes back by itself:
                // it is replaced with a new one a second later, while the stream lasts.
                let dead: Bool =
                    switch state {
                    case .failed: true
                    case .waiting(let error): LinkTLS.dnsStatus(error) != nil
                    default: false
                    }
                guard dead else { return }
                browser.cancel()
                queue.asyncAfter(deadline: .now() + 1) {
                    let current = running.withLock { $0?[kind] === browser }
                    if current { browse(kind) }
                }
            }
            let started = running.withLock { running -> Bool in
                guard running != nil else { return false }
                running?[kind] = browser
                return true
            }
            if started { browser.start(queue: queue) }
        }
        for kind in [LinkServiceKind.session, .pairing] {
            browse(kind)
        }
        continuation.onTermination = { _ in
            let browsers = running.withLock { running in
                defer { running = nil }
                return Array((running ?? [:]).values)
            }
            for browser in browsers {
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
