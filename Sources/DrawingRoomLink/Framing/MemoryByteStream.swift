import Foundation
import Synchronization

/// One end of a pair of streams in memory, for tests and the memory network: what one end writes the other reads,
/// at most `chunk` bytes a read, so a reader sees frames split anywhere.
public final class MemoryByteStream: ByteStream {
    private let inbound: Pipe
    private let outbound: Pipe
    private let chunk: Int

    private init(inbound: Pipe, outbound: Pipe, chunk: Int) {
        self.inbound = inbound
        self.outbound = outbound
        self.chunk = chunk
    }

    /// Two connected ends; a read returns at most `chunk` bytes.
    public static func pair(chunk: Int = 65_536) -> (MemoryByteStream, MemoryByteStream) {
        let forward = Pipe()
        let backward = Pipe()
        return (
            MemoryByteStream(inbound: backward, outbound: forward, chunk: max(1, chunk)),
            MemoryByteStream(inbound: forward, outbound: backward, chunk: max(1, chunk))
        )
    }

    public func write(_ data: Data) async throws(LinkError) {
        try outbound.append(data)
    }

    public func read(upTo maximum: Int) async throws(LinkError) -> Data {
        await inbound.take(upTo: min(max(1, maximum), chunk))
    }

    public func close() async {
        outbound.end()
        inbound.end()
    }

    /// Ends both directions abruptly, as a dropped connection does: what is already written can still be read, then
    /// each read finds the end, and each write fails.
    public func cut() async {
        outbound.end()
        inbound.end()
    }

    /// One direction: bytes written and not yet read, whether it has ended, and the readers waiting.
    private final class Pipe: Sendable {
        private struct State {
            var bytes = Data()
            var ended = false
            var waiting: [(Int, CheckedContinuation<Data, Never>)] = []
        }

        private let state = Mutex(State())

        func append(_ data: Data) throws(LinkError) {
            let ended = state.withLock { state -> Bool in
                guard !state.ended else { return true }
                state.bytes.append(data)
                Self.serve(&state)
                return false
            }
            if ended { throw .closed }
        }

        func take(upTo maximum: Int) async -> Data {
            await withCheckedContinuation { continuation in
                state.withLock { state in
                    state.waiting.append((maximum, continuation))
                    Self.serve(&state)
                }
            }
        }

        func end() {
            state.withLock { state in
                state.ended = true
                Self.serve(&state)
            }
        }

        /// Hands bytes to the readers waiting, in order, and the end to the rest once the bytes run out.
        private static func serve(_ state: inout State) {
            while let (maximum, continuation) = state.waiting.first {
                if !state.bytes.isEmpty {
                    let count = min(maximum, state.bytes.count)
                    let taken = Data(state.bytes.prefix(count))
                    state.bytes = Data(state.bytes.dropFirst(count))
                    state.waiting.removeFirst()
                    continuation.resume(returning: taken)
                } else if state.ended {
                    state.waiting.removeFirst()
                    continuation.resume(returning: Data())
                } else {
                    return
                }
            }
        }
    }
}
