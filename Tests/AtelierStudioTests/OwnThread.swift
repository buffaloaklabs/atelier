import Foundation

/// Runs `body`, which blocks its thread until something else happens, on a thread outside the shared pool. On a pooled
/// thread it could hold the last one, which the work it waits for needs, and the whole test run would stop.
func onItsOwnThread(_ body: @escaping @Sendable () throws -> Void) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        Thread { continuation.resume(with: Result { try body() }) }.start()
    }
}
