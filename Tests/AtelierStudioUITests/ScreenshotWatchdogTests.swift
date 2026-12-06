#if os(macOS)
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// `ScreenshotWatchdog`: a screenshot launch that does not finish in time ends, saying where it was (decision 378).
    struct ScreenshotWatchdogTests {
        @Test func itFiresWithTheLastStageWhenNotDisarmed() async throws {
            let fired = Mutex<[String]>([])
            let watchdog = ScreenshotWatchdog(deadline: .milliseconds(100)) { stage in
                fired.withLock { $0.append(stage) }
            }
            watchdog.reached("waiting for the layouts' evaluations")
            for _ in 0..<200 where fired.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(10)) }
            #expect(fired.withLock { $0 } == ["waiting for the layouts' evaluations"])
        }

        @Test func onlyAScreenshotLaunchIsBounded() throws {
            #expect(ScreenshotWatchdog.start(forArguments: ["app", "--house", "/made-up/house"]) == nil)
            #expect(ScreenshotWatchdog.start(forArguments: ["app", "--screenshot"]) == nil)
            let watchdog = try #require(
                ScreenshotWatchdog.start(
                    forArguments: ["app", "--screenshot", "/made-up/shot.png"], deadline: .seconds(600)))
            watchdog.disarm()
        }

        /// The bound starts as the app is made, before any scene or `StudioLaunch.shared` exists.
        @MainActor @Test func theAppStartsTheBoundBeforeAnyScene() throws {
            let services = StudioLaunch.services
            StudioLaunch.watchdog = nil
            defer {
                StudioLaunch.watchdog?.disarm()
                StudioLaunch.watchdog = nil
                StudioLaunch.services = services
            }
            _ = StudioApp(services: StudioServices(), arguments: ["app", "--screenshot", "/made-up/shot.png"])
            #expect(StudioLaunch.watchdog != nil)
        }

        @Test func aDisarmedWatchdogNeverFires() async throws {
            let fired = Mutex(false)
            let watchdog = ScreenshotWatchdog(deadline: .milliseconds(100)) { _ in fired.withLock { $0 = true } }
            watchdog.disarm()
            try await Task.sleep(for: .milliseconds(400))
            #expect(!fired.withLock { $0 })
        }
    }
#endif
