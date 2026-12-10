import Foundation

/// The Mac's side of the link (decisions 524 and 530).
public enum AnchoredLinkConnector {
    /// Pairs with `peer` under `code`: takes the headset's key, keeps it in `keys`, and says so, within
    /// `LinkHandshake.pairingDeadline`. When the headset cannot be told, the key is forgotten again.
    public static func pair(
        code: PairingCode, with peer: LinkPeer, macID: UUID, macName: String, via transport: any LinkConnecting,
        keys: any LinkKeyStore, workFolder: URL
    ) async throws(LinkError) -> PairingRecord {
        guard peer.offersPairing else { throw .pairingNotOffered }
        try checkVersion(of: peer)
        guard PairingRecord.isAcceptableName(macName) else { throw .malformed("the Mac's name is empty or too long") }
        let stream = try await transport.connect(to: peer, key: code.preSharedKey)
        let channel = LinkChannel(stream: stream, limits: .pairing, workFolder: workFolder)
        let deadline = Task {
            try? await Task.sleep(for: LinkHandshake.pairingDeadline)
            await channel.close()
        }
        defer { deadline.cancel() }
        do {
            let incoming = try await channel.receive()
            if case .model(_, let file) = incoming { try? FileManager.default.removeItem(at: file) }
            guard case .message(.pairingKey(let record)) = incoming else {
                throw LinkError.malformed("the headset did not send a key")
            }
            guard record.key.count == 32, record.peerID == peer.id, PairingRecord.isAcceptableName(record.peerName)
            else { throw LinkError.malformed("the headset's key is not 32 bytes for this headset under a fit name") }
            do {
                try keys.save(record)
            } catch {
                throw LinkError.transport("the key cannot be kept: \(error.localizedDescription)")
            }
            do {
                try await channel.send(.paired(peerID: macID, peerName: macName))
            } catch {
                try? keys.forget()
                throw error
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

    /// Refuses a headset that advertises another link version, before connecting.
    static func checkVersion(of peer: LinkPeer) throws(LinkError) {
        if let version = peer.linkVersion, version != Int(FrameHeader.version) {
            throw .unsupportedVersion(UInt8(clamping: version))
        }
    }
}
