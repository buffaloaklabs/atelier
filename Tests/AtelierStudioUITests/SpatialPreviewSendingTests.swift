#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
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
    }
#endif
