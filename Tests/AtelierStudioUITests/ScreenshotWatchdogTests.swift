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

        /// Every launch ignores saved window state, as `-ApplePersistenceIgnoreState YES` would, without writing the
        /// app's preferences (decision 387).
        @MainActor @Test func everyLaunchIgnoresSavedWindowState() throws {
            let suite = "ScreenshotWatchdogTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            StudioApp.ignoreSavedWindowState(in: defaults)
            #expect(defaults.bool(forKey: StudioApp.ignoreStateKey))
            #expect(defaults.persistentDomain(forName: suite)?[StudioApp.ignoreStateKey] == nil)
        }

        /// Making the app registers it, before any scene exists.
        @MainActor @Test func theAppIgnoresSavedWindowState() throws {
            let services = StudioLaunch.services
            defer {
                StudioLaunch.watchdog?.disarm()
                StudioLaunch.watchdog = nil
                StudioLaunch.services = services
            }
            _ = StudioApp(services: StudioServices(), arguments: ["app", "--fixture-house", "/made-up/house"])
            #expect(UserDefaults.standard.bool(forKey: StudioApp.ignoreStateKey))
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
