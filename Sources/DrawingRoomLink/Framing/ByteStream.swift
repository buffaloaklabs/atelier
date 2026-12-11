import Foundation

/// A two-way stream of bytes under a `LinkChannel`: a TLS connection, or a `MemoryByteStream` in tests.
public protocol ByteStream: Sendable {
    /// Writes all of `data`, or throws.
    func write(_ data: Data) async throws(LinkError)
    /// At most `maximum` bytes, waiting for at least one; empty at a clean end.
    func read(upTo maximum: Int) async throws(LinkError) -> Data
    /// Ends the stream both ways.
    func close() async
}
