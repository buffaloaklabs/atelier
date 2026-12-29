#if os(macOS) && canImport(SpatialPreview)
    import AtelierCore
    import AtelierTestSupport
    import Foundation
    import SpatialPreview
    import Synchronization
    import Testing
    import USDKit

    @testable import AtelierUSD

    /// `USDVisionPreview` without a device: what is decided before anything reaches the network (decision 392), and the
    /// routes, their time bound and their closing over scripted sessions (decision 396).
    ///
    /// Only a route meant to time out gets the short bound; every other route gets the long one, far
    /// longer, so a test does not flake when the machine is loaded (the fixes review's N6).
    struct USDVisionPreviewTests {
        /// The bound of a route meant to time out.
        private static let short: Duration = .milliseconds(300)
        /// The bound of every other route, and how long a hang lasts: only a broken bound waits for it.
        fileprivate static let long: Duration = .seconds(600)
        /// What a bounded wait must stay under: a loaded CI runner took over 15 s where 300 ms is asked for, so this is
        /// far above that and well below `long`.
        private static let bounded: Duration = .seconds(300)

        private func preview(room: Room, layout: Layout) -> USDVisionPreview {
            USDVisionPreview(
                room: room, layout: layout, options: USDExportOptions(includeCeiling: true),
                fileAt: URL(fileURLWithPath: "/nonexistent/living-rect.usdz"), name: "living-rect")
        }

        /// A preview of the fixture whose routes named in `timingOut` get the short bound and the rest the long one.
        private func preview(timingOut: Set<USDVisionPreviewRoute> = []) throws -> USDVisionPreview {
            USDVisionPreview(
                room: try catalog.room("living-rect"), layout: try catalog.layout(room: "living-rect", variant: "good"),
                options: USDExportOptions(includeCeiling: true),
                fileAt: URL(fileURLWithPath: "/nonexistent/living-rect.usdz"), name: "living-rect",
                timeout: Self.long,
                routeTimeouts: Dictionary(uniqueKeysWithValues: timingOut.map { ($0, Self.short) }))
        }

        /// Whether `script` fails only by running out its bound.
        private static func timesOut(_ script: ScriptedSession.Script) -> Bool {
            switch script {
            case .neverConnects, .hangsInStart: true
            default: false
            }
        }

        /// Starts `preview` over `sessions`, one per route in order, and returns the route or the error.
        private func start(_ preview: USDVisionPreview, _ sessions: [ScriptedSession]) async -> Result<
            USDVisionPreviewRoute, any Error
        > {
            let routes: [USDVisionPreviewRoute] = [.usdStage, .document]
            do {
                return .success(
                    try await preview.start(routes: Array(routes.prefix(sessions.count))) { route in
                        sessions[routes.firstIndex(of: route)!]
                    })
            } catch {
                return .failure(error)
            }
        }

        @Test func theStageRouteConnectsFirstAndIsHeld() async throws {
            let preview = try preview()
            let stage = ScriptedSession(.connects)
            let document = ScriptedSession(.connects)
            let result = await start(preview, [stage, document])
            #expect(try result.get() == .usdStage)
            #expect(stage.started && !stage.closed)
            #expect(!document.started)
            #expect(preview.state == .connected)
            await preview.close()
            #expect(stage.closed)
            #expect(preview.state == nil)
        }

        @Test(arguments: [
            ScriptedSession.Script.throwsOnStart, .reportsError, .invalidated, .neverConnects, .hangsInStart,
        ])
        func aFailedRouteIsClosedAndTheFileIsTried(_ script: ScriptedSession.Script) async throws {
            let preview = try preview(timingOut: Self.timesOut(script) ? [.usdStage] : [])
            let stage = ScriptedSession(script)
            let document = ScriptedSession(.connects)
            let clock = ContinuousClock()
            let began = clock.now
            let result = await start(preview, [stage, document])
            #expect(try result.get() == .document)
            #expect(stage.closed)
            #expect(document.started && !document.closed)
            // A start that never returns is bounded like a session that never connects: well inside the long bound.
            #expect(clock.now - began < Self.bounded)
        }

        @Test func theLastRoutesErrorIsThrown() async throws {
            let preview = try preview(timingOut: [.document])
            let stage = ScriptedSession(.throwsOnStart)
            let document = ScriptedSession(.hangsInStart)
            let result = await start(preview, [stage, document])
            #expect(throws: USDVisionPreviewError.timedOut(.document)) { try result.get() }
            #expect(stage.closed && document.closed)
            #expect(preview.state == nil)
        }

        @Test func eachFailureSaysWhy() async throws {
            let cases: [(ScriptedSession.Script, USDVisionPreviewError)] = [
                (.throwsOnStart, .refused(.usdStage, "ScriptedRefusal()")),
                (.reportsError, .sessionError("assetUnshareable")),
                (.invalidated, .invalidated(.usdStage)),
                (.neverConnects, .timedOut(.usdStage)),
            ]
            for (script, expected) in cases {
                let session = ScriptedSession(script)
                let result = await start(try preview(timingOut: Self.timesOut(script) ? [.usdStage] : []), [session])
                #expect(throws: expected) { try result.get() }
                #expect(session.closed)
            }
        }

        @Test func aCanceledSendClosesItsSessionAndTriesNoOtherRoute() async throws {
            let preview = try preview()
            let stage = ScriptedSession(.hangsInStart)
            let document = ScriptedSession(.connects)
            let task = Task { await start(preview, [stage, document]) }
            try await stage.waitUntilStarted()
            task.cancel()
            let result = await task.value
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(stage.closed)
            #expect(!document.started)
        }

        @Test func closingWhileARouteConnectsEndsIt() async throws {
            let preview = try preview()
            let stage = ScriptedSession(.hangsInStart)
            let document = ScriptedSession(.connects)
            let task = Task { await start(preview, [stage, document]) }
            try await stage.waitUntilStarted()
            await preview.close()
            let result = await task.value
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(stage.closed)
            #expect(!document.started)
            #expect(preview.state == nil)
        }

        @Test func closingWhileASessionIsMadeEndsItBeforeItStarts() async throws {
            let preview = try preview()
            let stage = ScriptedSession(.connects)
            let document = ScriptedSession(.connects)
            let result: Result<USDVisionPreviewRoute, any Error>
            do {
                result = .success(
                    try await preview.start(routes: [.usdStage, .document]) { route in
                        // A stage slow to build: the close arrives before the session is handed back.
                        await preview.close()
                        return route == .usdStage ? stage : document
                    })
            } catch {
                result = .failure(error)
            }
            #expect(throws: CancellationError.self) { try result.get() }
            #expect(stage.closed && !stage.started)
            #expect(!document.started)
            #expect(preview.state == nil)
        }

        @Test func aBoundedWaitReturnsItsValueOrGivesUp() async throws {
            #expect(try await USDVisionPreview.bounded(Self.long, onTimeout: ScriptedRefusal()) { 7 } == 7)
            let clock = ContinuousClock()
            let began = clock.now
            await #expect(throws: USDVisionPreviewError.timedOut(.usdStage)) {
                try await USDVisionPreview.bounded(
                    .milliseconds(300), onTimeout: USDVisionPreviewError.timedOut(.usdStage)
                ) { () async -> Int in
                    // Deaf to cancellation, as an endpoint that never comes would be: a detached task does not
                    // inherit the cancel, so this waits without spinning.
                    await Task.detached { try? await Task.sleep(for: Self.long) }.value
                    return 0
                }
            }
            #expect(clock.now - began < Self.bounded)
        }

        /// The studio reads Mac Virtual Display's endpoint, a main-actor getter, through `bounded`; the work must reach
        /// the main actor when it calls a main-actor function, or `SpatialPreview` stops the app.
        /// How `LiveSpatialPreview.mirroredEndpoint` reads the observer: a task made from a main-actor closure, which
        /// `bounded` waits for. The crash it prevents appeared only in an optimized build, so this test shows the
        /// pattern works, not that the release build keeps it.
        @Test func boundedWaitsForWorkStartedOnTheMainActor() async throws {
            let reading = Task { @MainActor in Self.mainActorOnly() }
            let onMain = try await USDVisionPreview.bounded(Self.long, onTimeout: ScriptedRefusal()) {
                await reading.value
            }
            #expect(onMain)
        }

        @MainActor private static func mainActorOnly() -> Bool {
            MainActor.preconditionIsolated()
            return Thread.isMainThread
        }

        @Test func aNewStartClosesTheSessionHeld() async throws {
            let preview = try preview()
            let first = ScriptedSession(.connects)
            _ = await start(preview, [first])
            let second = ScriptedSession(.connects)
            #expect(try await start(preview, [second]).get() == .usdStage)
            #expect(first.closed && !second.closed)
        }

        @Test func aCloseThatHangsIsBounded() async throws {
            let preview = try preview(timingOut: [.usdStage])
            let stage = ScriptedSession(.neverConnects, closeHangs: true)
            let clock = ContinuousClock()
            let began = clock.now
            let result = await start(preview, [stage])
            #expect(throws: USDVisionPreviewError.timedOut(.usdStage)) { try result.get() }
            // The close hangs for `long`; the send gives up on it after `closeBound`, 2 s.
            #expect(clock.now - began < Self.bounded)
        }

        @Test(.usesUSD) func aRoomThatCannotBeStagedThrowsBeforeAnyConnection() throws {
            var room = try catalog.room("living-rect")
            room.ceilingHeight = -1
            let layout = try catalog.layout(room: "living-rect", variant: "good")
            #expect {
                _ = try preview(room: room, layout: layout).makeStage()
            } throws: { error in
                guard case .notStaged(let reason)? = error as? USDVisionPreviewError else { return false }
                return reason.contains("ceilingHeight")
            }
        }

        @Test(.usesUSD) func aLayoutThatDoesNotFitTheRoomIsNotStaged() throws {
            let room = try catalog.room("living-rect")
            var layout = try catalog.layout(room: "living-rect", variant: "good")
            layout.roomID = "some-other-room"
            #expect(throws: USDVisionPreviewError.self) {
                _ = try preview(room: room, layout: layout).makeStage()
            }
        }

        @Test(.usesUSD) func aValidRoomIsStagedWithItsCeiling() throws {
            let room = try catalog.room("living-rect")
            let layout = try catalog.layout(room: "living-rect", variant: "good")
            let stage = try preview(room: room, layout: layout).makeStage()
            #expect(stage.prim(at: USDLayer.Path("/Room/Ceiling")).isValid)
            #expect(stage.prim(at: USDLayer.Path("/Room/Items/sofa_1")).isValid)
            #expect(preview(room: room, layout: layout).state == nil)
        }
    }

    private struct ScriptedRefusal: Error {}

    /// A session that does what its script says, and records whether it was started and closed.
    final class ScriptedSession: PreviewSessionDriving {
        enum Script: Sendable, CustomTestStringConvertible {
            /// `start` returns and the session connects.
            case connects
            /// `start` throws.
            case throwsOnStart
            /// `start` returns and the session reports an error.
            case reportsError
            /// `start` returns and the session is invalidated.
            case invalidated
            /// `start` returns and the session waits for ever.
            case neverConnects
            /// `start` returns only once the session is closed, whatever cancellation says.
            case hangsInStart

            var testDescription: String { String(describing: self) }
        }

        private struct Record {
            var state = SpatialPreviewSessionState.waiting
            var reportedError: String?
            var started = false
            var closed = false
        }

        private let script: Script
        private let closeHangs: Bool
        private let record = Mutex(Record())

        init(_ script: Script, closeHangs: Bool = false) {
            self.script = script
            self.closeHangs = closeHangs
        }

        var state: SpatialPreviewSessionState { record.withLock { $0.state } }
        var reportedError: String? { record.withLock { $0.reportedError } }
        var started: Bool { record.withLock { $0.started } }
        var closed: Bool { record.withLock { $0.closed } }

        func start() async throws {
            record.withLock { $0.started = true }
            switch script {
            case .connects: record.withLock { $0.state = .connected }
            case .throwsOnStart: throw ScriptedRefusal()
            case .reportsError: record.withLock { $0.reportedError = "assetUnshareable" }
            case .invalidated: record.withLock { $0.state = .invalidated }
            case .neverConnects: break
            case .hangsInStart:
                while !closed { try? await Task.sleep(for: .milliseconds(10)) }
                throw ScriptedRefusal()
            }
        }

        func close() async throws {
            record.withLock {
                $0.closed = true
                $0.state = .invalidated
            }
            if closeHangs {
                // Far longer than `closeBound`, and deaf to cancellation, as a close that hangs would be: a
                // detached task does not inherit the cancel, so this waits without spinning.
                await Task.detached { try? await Task.sleep(for: USDVisionPreviewTests.long) }.value
            }
        }

        func waitUntilStarted() async throws {
            try await Wait.until("the preview session to start") { started }
        }
    }
#endif
