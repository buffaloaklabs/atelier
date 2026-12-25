import Testing

/// Runs each test case of a suite, or a test, that opens USD stages by itself, one at a time across every suite with
/// the trait (decision 1722). A test reads stages back outside `USDWork`'s turns and keeps them open while it checks
/// them, so without this a test's stage could close while another test's export sends notices. A case waits its turn
/// without holding a thread.
struct UsesUSD: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true

    /// One case at a time, in the order they asked.
    private actor Line {
        static let shared = Line()
        private var isTaken = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func enter() async {
            guard isTaken else {
                isTaken = true
                return
            }
            await withCheckedContinuation { waiting.append($0) }
        }

        /// Hands the place to the next case, which finds it taken, or frees it.
        func leave() {
            if waiting.isEmpty { isTaken = false } else { waiting.removeFirst().resume() }
        }
    }

    func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void
    ) async throws {
        guard testCase != nil else { return try await function() }
        await Line.shared.enter()
        do {
            try await function()
        } catch {
            await Line.shared.leave()
            throw error
        }
        await Line.shared.leave()
    }
}

extension Trait where Self == UsesUSD {
    /// The suite's or test's cases open USD stages, so none runs beside another that does.
    static var usesUSD: Self { Self() }
}
