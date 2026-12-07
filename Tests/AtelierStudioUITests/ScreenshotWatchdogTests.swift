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

        /// Every launch ignores saved window state, as `-ApplePersistenceIgnoreState YES` would (decision 387), and opens
        /// no argument as a file (decision 388), without writing the app's preferences.
        @MainActor @Test func everyLaunchRegistersItsDefaults() throws {
            let suite = "ScreenshotWatchdogTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            StudioApp.registerLaunchDefaults(in: defaults)
            #expect(defaults.bool(forKey: StudioApp.ignoreStateKey))
            #expect(defaults.object(forKey: StudioApp.unknownArgumentsKey) as? Bool == false)
            #expect(defaults.persistentDomain(forName: suite)?[StudioApp.ignoreStateKey] == nil)
            #expect(defaults.persistentDomain(forName: suite)?[StudioApp.unknownArgumentsKey] == nil)
        }

        /// Making the app registers them, before any scene exists. Registered defaults are visible through every
        /// `UserDefaults` in the process, so the test records the call itself rather than reading a value back.
        @MainActor @Test func theAppRegistersItsDefaults() throws {
            let services = StudioLaunch.services
            defer {
                StudioLaunch.watchdog?.disarm()
                StudioLaunch.watchdog = nil
                StudioLaunch.services = services
            }
            let suite = "ScreenshotWatchdogTests-\(UUID().uuidString)"
            let defaults = try #require(RecordingDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            _ = StudioApp(
                services: StudioServices(), arguments: ["app", "--fixture-house", "/made-up/house"], defaults: defaults)
            #expect(defaults.registered[StudioApp.ignoreStateKey] as? Bool == true)
            #expect(defaults.registered[StudioApp.unknownArgumentsKey] as? Bool == false)
        }

        @Test func aDisarmedWatchdogNeverFires() async throws {
            let fired = Mutex(false)
            let watchdog = ScreenshotWatchdog(deadline: .milliseconds(100)) { _ in fired.withLock { $0 = true } }
            watchdog.disarm()
            try await Task.sleep(for: .milliseconds(400))
            #expect(!fired.withLock { $0 })
        }
    }

    /// A `UserDefaults` that records what is registered in it.
    final class RecordingDefaults: UserDefaults, @unchecked Sendable {
        private(set) var registered: [String: Any] = [:]

        override func register(defaults registrationDictionary: [String: Any]) {
            registered.merge(registrationDictionary) { _, new in new }
            super.register(defaults: registrationDictionary)
        }
    }
#endif
