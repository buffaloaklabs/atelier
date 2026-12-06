#if os(macOS)
    import AppKit
    import Foundation
    import Synchronization

    /// A bound on a `--screenshot` launch (decision 378): when the screenshot has not been written by the deadline, it
    /// writes whatever window the app has, says on standard error what it was still waiting for, and exits with status
    /// 3, so a launch that hangs (a window that never opens, a wait that never ends) cannot hold `just mac-app-shots`
    /// for hours. It runs on a background queue, since the main thread may be the thing that is stuck. The app starts it
    /// in `StudioApp.init(services:)`, before any scene exists (decision 380).
    final class ScreenshotWatchdog: Sendable {
        /// How long a screenshot launch may take: the slowest shot, a designer run's repair in release, takes seconds.
        static let standardDeadline: Duration = .seconds(180)

        private let armed = Mutex(true)
        private let stage = Mutex("launching")

        /// Starts the bound: `expire` runs once, on a background queue, after `deadline`, unless `disarm()` came first.
        init(deadline: Duration, expire: @escaping @Sendable (_ stage: String) -> Void) {
            let seconds = Double(deadline.components.seconds) + Double(deadline.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { [self] in
                guard
                    armed.withLock({ armed in
                        defer { armed = false }
                        return armed
                    })
                else { return }
                expire(stage.withLock { $0 })
            }
        }

        /// The bound for a launch whose `arguments` (`argv[0]` first) ask for `--screenshot <file>`, started now; `nil`
        /// without one. Read from the arguments themselves rather than `StudioLaunchOptions`, so a launch whose other
        /// options cannot be parsed, and which therefore never takes its screenshot, is bounded too.
        static func start(forArguments arguments: [String], deadline: Duration = standardDeadline)
            -> ScreenshotWatchdog?
        {
            let options = arguments.dropFirst()
            guard let index = options.firstIndex(of: "--screenshot"), options.indices.contains(index + 1) else {
                return nil
            }
            let url = URL(fileURLWithPath: options[index + 1])
            let watchdog = ScreenshotWatchdog(deadline: deadline, expire: expire(writingTo: url))
            watchdog.reached("starting the app, before SwiftUI built the window")
            return watchdog
        }

        /// What the launch is waiting for, for the message.
        func reached(_ stage: String) {
            self.stage.withLock { $0 = stage }
        }

        /// The screenshot was written, or the launch ended otherwise: the bound will not fire.
        func disarm() {
            armed.withLock { $0 = false }
        }

        /// The app's expiry: writes the first window it can find to `url` from the main queue, if the main thread
        /// answers within ten seconds, then exits with status 3 either way. The fallback calls `_exit`, which runs no
        /// `atexit` handlers, so it cannot race the main queue's `exit` through them.
        static func expire(writingTo url: URL) -> @Sendable (String) -> Void {
            { stage in
                FileHandle.standardError.write(
                    Data("The screenshot was not written within the time allowed; still \(stage).\n".utf8))
                DispatchQueue.main.async {
                    if let window = NSApp?.windows.first(where: { $0.isVisible && $0.contentView != nil }) {
                        try? WindowSnapshot.write(window, to: url)
                    }
                    exit(3)
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { _exit(3) }
            }
        }
    }
#endif
