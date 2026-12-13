import Foundation
import Network

/// The link's TLS over Network.framework (decision 519): TLS 1.2 with pre-shared keys, only
/// TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256 asked for, and every connection judged by `LinkHandshake.verdict`,
/// the same judge the memory network uses.
public enum LinkTLS {
    public static let serviceType = LinkServiceKind.session.serviceType
    public static let pairingServiceType = LinkServiceKind.pairing.serviceType
    /// The TXT record's `v`: the link's frame version.
    public static let linkVersion = String(FrameHeader.version)
    /// How long a client waits for a route before giving up (ruling 10).
    public static let discoveryBound: TimeInterval = 3
    /// `LinkHandshake.suites` as Network.framework names them.
    public static let suites: [tls_ciphersuite_t] = LinkHandshake.suites.compactMap(tls_ciphersuite_t.init(rawValue:))

    /// TCP with TLS 1.2 at both bounds, the allowed suites, and every key added. The stack also offers the plain
    /// pre-shared-key suites whatever is asked, so each end checks the suite it got before using a connection.
    static func parameters(keys: [PreSharedKey]) -> NWParameters {
        let options = NWProtocolTLS.Options()
        let security = options.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(security, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(security, .TLSv12)
        for key in keys {
            sec_protocol_options_add_pre_shared_key(
                security, dispatchData(key.key) as __DispatchData,
                dispatchData(Data(key.identity.utf8)) as __DispatchData)
        }
        for suite in suites {
            sec_protocol_options_append_tls_ciphersuite(security, suite)
        }
        let parameters = NWParameters(tls: options, tcp: NWProtocolTCP.Options())
        parameters.includePeerToPeer = false
        return parameters
    }

    /// What a connection's state says, as `LinkHandshake` reads it; setting up and preparing are a wait without a
    /// TLS status.
    static func report(_ state: NWConnection.State, metadata: NWProtocolMetadata?) -> LinkHandshake.Report {
        switch state {
        case .ready: .ready(suite: negotiatedSuite(metadata) ?? 0)
        case .waiting(let error): .waiting(tlsStatus: tlsStatus(error))
        case .failed(let error): .failed(tlsStatus: tlsStatus(error))
        case .cancelled: .cancelled
        default: .waiting(tlsStatus: nil)
        }
    }

    /// What a listener's state says, as `ListenerStateJudge` reads it (decision 861).
    static func listenerReport(_ state: NWListener.State) -> ListenerStateJudge.Report {
        switch state {
        case .ready: .ready
        case .waiting(let error): .waiting(dnsStatus: dnsStatus(error), words: error.localizedDescription)
        case .failed(let error): .failed(dnsStatus: dnsStatus(error), words: error.localizedDescription)
        case .cancelled: .cancelled
        default: .other
        }
    }

    /// The DNS-SD error code of a Bonjour error; nil for an error of another domain.
    static func dnsStatus(_ error: NWError) -> Int32? {
        if case .dns(let status) = error { return Int32(status) }
        return nil
    }

    static func negotiatedSuite(_ metadata: NWProtocolMetadata?) -> UInt16? {
        guard let tls = metadata as? NWProtocolTLS.Metadata else { return nil }
        return sec_protocol_metadata_get_negotiated_tls_ciphersuite(tls.securityProtocolMetadata).rawValue
    }

    static func tlsStatus(_ error: NWError) -> Int32? {
        if case .tls(let status) = error { return Int32(status) }
        return nil
    }

    static func dispatchData(_ data: Data) -> DispatchData {
        data.withUnsafeBytes { DispatchData(bytes: $0) }
    }
}
