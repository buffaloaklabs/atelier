import Foundation

/// The Mac's side of the link (decision 524).
public enum AnchoredLinkConnector {
    /// Pairs with `peer` under `code`: takes the headset's key, says so, and keeps it in `keys`.
    public static func pair(
        code: PairingCode, with peer: LinkPeer, macID: UUID, macName: String, via transport: any LinkConnecting,
        keys: any LinkKeyStore, workFolder: URL
    ) async throws(LinkError) -> PairingRecord {
        guard peer.offersPairing else { throw .pairingNotOffered }
        let stream = try await transport.connect(to: peer, key: code.preSharedKey)
        let channel = LinkChannel(stream: stream, workFolder: workFolder)
        do {
            guard case .message(.pairingKey(let record)) = try await channel.receive() else {
                throw LinkError.malformed("the headset did not send a key")
            }
            guard record.key.count == 32, record.peerID == peer.id else {
                throw LinkError.malformed("the headset's key is not 32 bytes for this headset")
            }
            try await channel.send(.paired(peerID: macID, peerName: macName))
            do {
                try keys.save(record)
            } catch {
                throw LinkError.transport("the key cannot be kept: \(error.localizedDescription)")
            }
            await channel.close()
            return record
        } catch let error as LinkError {
            await channel.close()
            throw error
        } catch {
            await channel.close()
            throw .transport(error.localizedDescription)
        }
    }
}
