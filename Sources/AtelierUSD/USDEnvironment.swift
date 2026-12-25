import Foundation
import Synchronization
import USDKit

/// USD's start, finished before a child process is started (decision 651).
///
/// The first use of USDKit in a process starts USD, which writes about 120 environment variables with `setenv` (each
/// `TfEnvSetting` it registers). `setenv` may move the process's environment array and free the old one, and starting a
/// child process hands the kernel that array: a launch on another thread at that moment reads freed memory, and
/// `posix_spawn` fails with `EFAULT` ("Bad address"). Every launch in a process that may use USD calls `prepare()`
/// first, which starts USD once and waits for a start under way on another thread, so no launch overlaps it.
public enum USDEnvironment {
    private static let started: Void = { _ = USDStage() }()
    private static let isReady = Atomic(false)

    /// Starts USD if it has not started, waiting for it to finish; afterwards it returns at once.
    public static func prepare() {
        guard !isReady.load(ordering: .acquiring) else { return }
        // The turn before the lazy static, never the other way, so no two threads wait for each other (decision 1720).
        USDWork.exclusively { started }
        isReady.store(true, ordering: .releasing)
    }
}
