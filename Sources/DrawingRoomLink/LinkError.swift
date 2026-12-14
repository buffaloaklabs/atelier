import Foundation

/// Everything that can go wrong on the link between the Mac and the headset (decision 523).
public enum LinkError: Error, Sendable, Equatable {
    /// A frame does not start with `DRLK`.
    case badMagic
    /// A frame of another link version.
    case unsupportedVersion(UInt8)
    /// A frame, or a part of one, larger than its cap; checked before anything is read or allocated.
    case tooLarge(bytes: Int, limit: Int)
    /// A frame or message that does not decode, or decodes to something the link refuses.
    case malformed(String)
    /// The other end closed the link cleanly, between frames.
    case closed
    /// The headset closed the link while a send waited for its first answer to the scene, as a headset whose
    /// Drawing Room is too old to read the scene, and does not refuse it in words, does (decision 861).
    case closedBeforeAnswer
    /// The link ended in the middle of a frame.
    case closedMidMessage
    /// The TLS handshake failed: a wrong code or key, or an unknown identity.
    case handshakeFailed
    /// The headset is not offering pairing.
    case pairingNotOffered
    /// No headset was found on the network.
    case noHeadset
    /// A model's bytes do not hash to the digest it was sent under.
    case modelDigestMismatch(expected: String)
    /// The other end refused, with its words.
    case refused(String)
    /// A failure of the transport underneath, with its words.
    case transport(String)
    /// The task waiting was canceled.
    case canceled
    /// The other end did not answer within the deadline.
    case timedOut
    /// A listener could not start, and why (decision 861).
    case listenerUnavailable(ListenerTrouble)
}
