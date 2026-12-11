import AtelierStudio
import Foundation
import Testing

/// `SendCoalescer` (decision 526): one send in flight, the latest waiting payload next.
@MainActor
struct SendCoalescerTests {
    /// A send that records each payload and, while held, waits until the test releases it.
    @MainActor
    final class Recorder {
        var sent: [Int] = []
        var held = false
        private var gates: [CheckedContinuation<Void, Never>] = []

        func send(_ payload: Int) async {
            sent.append(payload)
            if held { await withCheckedContinuation { gates.append($0) } }
        }

        func release() {
            held = false
            let waiting = gates
            gates = []
            for gate in waiting { gate.resume() }
        }
    }

    static func coalescer(_ recorder: Recorder) -> SendCoalescer<Int> {
        SendCoalescer { await recorder.send($0) }
    }

    @Test func anIdleCoalescerSendsAtOnce() async {
        let recorder = Recorder()
        let coalescer = Self.coalescer(recorder)
        coalescer.submit(1)
        #expect(coalescer.isSending)
        await coalescer.waitUntilIdle()
        #expect(recorder.sent == [1])
        #expect(!coalescer.isSending)
    }

    @Test func onlyTheLatestWaitingPayloadIsSent() async {
        let recorder = Recorder()
        recorder.held = true
        let coalescer = Self.coalescer(recorder)
        coalescer.submit(1)
        await Task.yield()
        for payload in 2...4 { coalescer.submit(payload) }
        recorder.release()
        await coalescer.waitUntilIdle()
        #expect(recorder.sent == [1, 4])
    }

    @Test func cancelDropsTheWaitingPayload() async {
        let recorder = Recorder()
        recorder.held = true
        let coalescer = Self.coalescer(recorder)
        coalescer.submit(1)
        coalescer.submit(2)
        coalescer.cancel()
        recorder.release()
        await coalescer.waitUntilIdle()
        #expect(recorder.sent == [1])
    }

    @Test func aSubmitAfterCancelSendsAgain() async {
        let recorder = Recorder()
        let coalescer = Self.coalescer(recorder)
        coalescer.submit(1)
        coalescer.cancel()
        await coalescer.waitUntilIdle()
        coalescer.submit(2)
        await coalescer.waitUntilIdle()
        #expect(recorder.sent == [1, 2])
    }
}
