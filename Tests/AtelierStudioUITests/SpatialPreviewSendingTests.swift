#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// The send's seam with its stand-ins, and the remembered Vision Pro's file; nothing here reaches a device
    /// (decision 393).
    @MainActor
    struct SpatialPreviewSendingTests {
        private func payload() throws -> SendPayload {
            let room = try fixtureCatalog.room("living-rect")
            return SendPayload(
                room: room, layout: try fixtureCatalog.layout(room: "living-rect", variant: "good"),
                options: USDExportOptions(includeCeiling: true), file: URL(fileURLWithPath: "/tmp/good.usdz"),
                name: "living-rect – good")
        }

        @Test func aConnectedHeadsetIsSentTo() async throws {
            let sender = StandInSpatialPreview(.connected)
            let result = try await sender.send(try payload(), to: nil)
            #expect(result == SendResult(route: .usdStage, device: "Made-up Vision Pro"))
            #expect(sender.sent.count == 1)
            #expect(sender.hasSession)
        }

        @Test func aNewSendClosesTheLastSession() async throws {
            let sender = StandInSpatialPreview(.connected)
            _ = try await sender.send(try payload(), to: nil)
            _ = try await sender.send(try payload(), to: nil)
            #expect(sender.closedSessions == 1)
            #expect(sender.hasSession)
            await sender.closeSession()
            #expect(sender.closedSessions == 2)
            #expect(!sender.hasSession)
        }

        @Test func noHeadsetThrowsNoHeadset() async throws {
            let sender = StandInSpatialPreview(.none)
            await #expect(throws: SendError.noHeadset) { try await sender.send(try payload(), to: nil) }
            #expect(!sender.hasSession)
        }

        @Test func aFailingHeadsetSaysWhy() async throws {
            let sender = StandInSpatialPreview(.failing)
            await #expect(throws: SendError.failed(StandInSpatialPreview.failureWords)) {
                try await sender.send(try payload(), to: nil)
            }
            #expect(!sender.hasSession)
        }

        @Test func aPickedDeviceIsSentTo() async throws {
            let sender = StandInSpatialPreview(.none)
            let result = try await sender.send(
                try payload(), to: PickedDevice(description: "Made-up Vision Pro", endpoint: nil))
            #expect(result.device == "Made-up Vision Pro")
            #expect(sender.hasSession)
            #expect(!sender.usesSystemPicker)
        }

        @Test func theRememberedVisionProLivesInTheDataDirectory() throws {
            let url = RememberedVisionPro.standardURL(environment: ["ATELIER_DATA_DIR": "/made-up/data"])
            #expect(url.path == "/made-up/data/vision-pro/endpoint.json")
        }

        @Test func aMissingOrUnreadableRememberedVisionProIsNone() throws {
            let directory = try temporaryDirectory()
            let remembered = RememberedVisionPro(url: directory.appending(path: "vision-pro/endpoint.json"))
            #expect(remembered.endpoint() == nil)
            try FileManager.default.createDirectory(
                at: remembered.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(#"{"not": "an endpoint"}"#.utf8).write(to: remembered.url)
            #expect(remembered.endpoint() == nil)
        }

        @Test func aRememberedVisionProIsWrittenInAFolderOfItsOwnAndReplaced() throws {
            let directory = try temporaryDirectory()
            let remembered = RememberedVisionPro(url: directory.appending(path: "data/vision-pro/endpoint.json"))
            try remembered.remember(MadeUpEndpoint(id: "first"))
            #expect(remembered.endpoint(as: MadeUpEndpoint.self) == MadeUpEndpoint(id: "first"))
            try remembered.remember(MadeUpEndpoint(id: "second"))
            #expect(remembered.endpoint(as: MadeUpEndpoint.self) == MadeUpEndpoint(id: "second"))
            let left = try FileManager.default.contentsOfDirectory(
                atPath: remembered.url.deletingLastPathComponent().path)
            #expect(left == ["endpoint.json"])
        }

        @Test func aPickedVisionProIsTriedAloneAndRememberedOnceItConnects() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", mirrored: "mirrored")
            let route = try await headsets.routing.send(try payload(), picked: "picked")
            #expect(route == .usdStage)
            #expect(headsets.tries == [Try("picked", USDVisionPreview.connectionTimeout)])
            #expect(headsets.written == ["picked"])
        }

        @Test func aPickedVisionProThatFailsIsNotRemembered() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", refusing: ["picked"])
            await #expect(throws: SendError.failed("picked refused")) {
                try await headsets.routing.send(try payload(), picked: "picked")
            }
            #expect(headsets.tries.map(\.endpoint) == ["picked"])
            #expect(headsets.written.isEmpty)
        }

        @Test func aVisionProThatCannotBeRememberedIsStillSentTo() async throws {
            let headsets = MadeUpHeadsets()
            headsets.rememberFails = true
            #expect(try await headsets.routing.send(try payload(), picked: "picked") == .usdStage)
            #expect(headsets.written.isEmpty)
        }

        @Test func macVirtualDisplaysVisionProIsTriedFirst() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", mirrored: "mirrored")
            #expect(try await headsets.routing.send(try payload(), picked: nil) == .usdStage)
            #expect(headsets.tries == [Try("mirrored", USDVisionPreview.connectionTimeout)])
            #expect(headsets.written.isEmpty)
        }

        @Test func theRememberedVisionProIsTriedWithItsShorterBoundWhenNoneIsMirrored() async throws {
            let headsets = MadeUpHeadsets(remembered: "old")
            #expect(try await headsets.routing.send(try payload(), picked: nil) == .usdStage)
            #expect(headsets.tries == [Try("old", USDVisionPreview.rememberedTimeout)])
            #expect(headsets.written.isEmpty)
        }

        @Test func aFailedMirroredVisionProFallsToTheRememberedOne() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", mirrored: "mirrored", refusing: ["mirrored"])
            #expect(try await headsets.routing.send(try payload(), picked: nil) == .usdStage)
            #expect(
                headsets.tries == [
                    Try("mirrored", USDVisionPreview.connectionTimeout), Try("old", USDVisionPreview.rememberedTimeout),
                ])
        }

        @Test func whenBothFailTheMirroredOnesFailureIsSaid() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", mirrored: "mirrored", refusing: ["old", "mirrored"])
            await #expect(throws: SendError.failed("mirrored refused")) {
                try await headsets.routing.send(try payload(), picked: nil)
            }
            #expect(headsets.tries.map(\.endpoint) == ["mirrored", "old"])
        }

        @Test func theSameVisionProIsNotTriedTwice() async throws {
            let headsets = MadeUpHeadsets(remembered: "only", mirrored: "only", refusing: ["only"])
            await #expect(throws: SendError.failed("only refused")) {
                try await headsets.routing.send(try payload(), picked: nil)
            }
            #expect(headsets.tries == [Try("only", USDVisionPreview.connectionTimeout)])
        }

        @Test func withNoOtherHeadsetTheRememberedOnesFailureIsSaid() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", refusing: ["old"])
            await #expect(throws: SendError.failed("old refused")) {
                try await headsets.routing.send(try payload(), picked: nil)
            }
        }

        @Test func aRememberedVisionProIsForgotten() throws {
            let directory = try temporaryDirectory()
            let remembered = RememberedVisionPro(url: directory.appending(path: "vision-pro/endpoint.json"))
            #expect(!remembered.remembersOne)
            try remembered.forget()
            try remembered.remember(MadeUpEndpoint(id: "first"))
            #expect(remembered.remembersOne)
            try remembered.forget()
            #expect(!remembered.remembersOne)
            #expect(remembered.endpoint(as: MadeUpEndpoint.self) == nil)
        }

        @Test func aCanceledSendTriesNoOtherVisionPro() async throws {
            let headsets = MadeUpHeadsets(remembered: "old", mirrored: "mirrored", canceling: ["mirrored"])
            await #expect(throws: SendError.canceled) { try await headsets.routing.send(try payload(), picked: nil) }
            #expect(headsets.tries.map(\.endpoint) == ["mirrored"])
        }

        @Test func aPickedVisionProThatConnectsAfterACancelIsNotRemembered() async throws {
            let headsets = MadeUpHeadsets()
            let routing = headsets.routing
            let payload = try payload()
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await routing.send(payload, picked: "picked")
            }
            await #expect(throws: SendError.canceled) { try await task.value }
            #expect(headsets.written.isEmpty)
        }

        @Test func aHangingStandInEndsOnCancel() async throws {
            let sender = StandInSpatialPreview(.hanging)
            let payload = try payload()
            let task = Task { try await sender.send(payload, to: nil) }
            try await Task.sleep(for: .milliseconds(50))
            task.cancel()
            await #expect(throws: SendError.canceled) { try await task.value }
            #expect(!sender.hasSession)
        }

        @Test func aConnectedPreviewIsHeldUntilClosed() async throws {
            let holder = PreviewHolder<MadeUpPreview> { $0.close() }
            let preview = MadeUpPreview()
            #expect(try await holder.connect(preview) { "usdStage" } == "usdStage")
            #expect(holder.hasSession && !preview.closed)
            await holder.closeAll()
            #expect(!holder.hasSession && preview.closed)
        }

        @Test func aCancelThatLandsAsARouteConnectsClosesIt() async throws {
            let holder = PreviewHolder<MadeUpPreview> { $0.close() }
            let preview = MadeUpPreview()
            let task = Task {
                try await holder.connect(preview) {
                    // The cancel arrives after the route connected, before the send resumes on the main actor.
                    withUnsafeCurrentTask { $0?.cancel() }
                    return "usdStage"
                }
            }
            await #expect(throws: SendError.canceled) { try await task.value }
            #expect(preview.closed)
            #expect(!holder.hasSession)
        }

        @Test func aCloseWhileARouteConnectsClosesIt() async throws {
            let holder = PreviewHolder<MadeUpPreview> { $0.close() }
            let preview = MadeUpPreview()
            await #expect(throws: SendError.canceled) {
                try await holder.connect(preview) {
                    await holder.closeAll()
                    return "usdStage"
                }
            }
            #expect(preview.closed)
            #expect(!holder.hasSession)
        }

        @Test func withNoVisionProAtAllNoneIsSaid() async throws {
            let headsets = MadeUpHeadsets()
            await #expect(throws: SendError.noHeadset) { try await headsets.routing.send(try payload(), picked: nil) }
            #expect(headsets.tries.isEmpty)
        }
    }

    /// A preview that records whether it was closed.
    final class MadeUpPreview: Sendable {
        private let isClosed = Mutex(false)
        var closed: Bool { isClosed.withLock { $0 } }
        func close() { isClosed.withLock { $0 = true } }
    }

    /// An endpoint for `RememberedVisionPro`'s file, which `SpatialPreviewEndpoint` cannot be made for.
    private struct MadeUpEndpoint: Codable, Equatable {
        var id: String
    }

    /// One `start` a routing asked for: the endpoint and the bound.
    struct Try: Equatable {
        var endpoint: String
        var timeout: Duration

        init(_ endpoint: String, _ timeout: Duration) {
            self.endpoint = endpoint
            self.timeout = timeout
        }
    }

    /// Made-up Vision Pros named by strings: one remembered, one on Mac Virtual Display, and those that refuse.
    @MainActor
    final class MadeUpHeadsets {
        var rememberedEndpoint: String?
        var mirroredEndpoint: String?
        var refusing: Set<String>
        var canceling: Set<String>
        var rememberFails = false
        private(set) var tries: [Try] = []
        private(set) var mirroredAsked = 0
        private(set) var written: [String] = []

        init(
            remembered: String? = nil, mirrored: String? = nil, refusing: Set<String> = [],
            canceling: Set<String> = []
        ) {
            rememberedEndpoint = remembered
            mirroredEndpoint = mirrored
            self.refusing = refusing
            self.canceling = canceling
        }

        private struct CannotWrite: Error {}

        var routing: SendRouting<String> {
            SendRouting(
                remembered: { self.rememberedEndpoint },
                remember: { endpoint in
                    if self.rememberFails { throw CannotWrite() }
                    self.written.append(endpoint)
                },
                mirrored: {
                    self.mirroredAsked += 1
                    return self.mirroredEndpoint
                },
                start: { (_, endpoint, timeout) async throws(SendError) -> USDVisionPreviewRoute in
                    self.tries.append(Try(endpoint, timeout))
                    if self.refusing.contains(endpoint) { throw .failed("\(endpoint) refused") }
                    if self.canceling.contains(endpoint) { throw .canceled }
                    return .usdStage
                })
        }
    }
#endif
