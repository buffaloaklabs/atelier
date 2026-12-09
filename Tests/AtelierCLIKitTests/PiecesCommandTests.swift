import ArgumentParser
import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier pieces` over made-up captures. Every run that could process photos binds `PiecesCommand.processor` to the
/// stand-in, so no test runs photogrammetry (`noTestRunsPhotogrammetry`, decision 428).
final class PiecesCommandTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "pieces-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func path(_ name: String) -> String { directory.appending(path: name).path }

    private func run(_ arguments: [String], processor: StandInCaptureProcessor = .init(.done)) async throws {
        try await PiecesCommand.$processor.withValue(processor) {
            var command = try AtelierCommand.parseAsRoot(arguments)
            if var asyncCommand = command as? AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        }
    }

    @Test func aSynthesizedCaptureHoldsPlaceholdersAndAModel() async throws {
        try await run(["pieces", "synthesize-capture", "--output", path("Made-up Chair.objcap")])
        let source = try PieceCapture.read(directory.appending(path: "Made-up Chair.objcap"))
        #expect(source.photoCount == 12)
        let model = try #require(source.phoneModel)
        // Turned 90 in its file, so the chair's 0.6 m width lies along z.
        let measured = try PieceModelCheck.measurement(modelAt: model).bounds
        #expect(abs(measured.width - 0.65) < 0.002 && abs(measured.depth - 0.6) < 0.002)
    }

    @Test func aCaptureIsProcessedTurnedAndStoodOnTheFloor() async throws {
        try await run(["pieces", "synthesize-capture", "--output", path("chair.objcap"), "--turn", "90"])
        let processor = StandInCaptureProcessor(.done)
        try await run(
            [
                "pieces", "capture", path("chair.objcap"), "--output", path("medium.usdz"), "--full-output",
                path("full.usdz"), "--turn", "270",
            ], processor: processor)
        #expect(processor.callCount == 1)
        for name in ["medium.usdz", "full.usdz"] {
            let measured = try PieceModelCheck.measurement(modelAt: directory.appending(path: name)).bounds
            #expect(abs(measured.width - 0.6) < 0.002, "\(name)")
            #expect(abs(measured.depth - 0.65) < 0.002, "\(name)")
            #expect(abs(measured.height - 0.8) < 0.002, "\(name)")
        }
    }

    @Test func aModelIsTakenAsItIsWithoutProcessing() async throws {
        try await run(["pieces", "synthesize-capture", "--output", path("chair.objcap"), "--turn", "0"])
        let processor = StandInCaptureProcessor(.done)
        try await run(
            ["pieces", "capture", path("chair.objcap/models/chair.usdz"), "--output", path("out.usdz")],
            processor: processor)
        #expect(processor.callCount == 0)
        #expect(FileManager.default.fileExists(atPath: path("out.usdz")))
    }

    @Test func aFailedRunExitsOne() async throws {
        try await run(["pieces", "synthesize-capture", "--output", path("chair.objcap")])
        await #expect(throws: ExitCode.failure) {
            try await self.run(
                ["pieces", "capture", self.path("chair.objcap"), "--output", self.path("out.usdz")],
                processor: StandInCaptureProcessor(.failing))
        }
        #expect(!FileManager.default.fileExists(atPath: path("out.usdz")))
    }

    @Test func usageErrorsAreRefused() async throws {
        await #expect(throws: (any Error).self) {
            try await self.run(["pieces", "capture", self.path("missing.objcap"), "--output", self.path("out.usdz")])
        }
        try await run(["pieces", "synthesize-capture", "--output", path("chair.objcap")])
        await #expect(throws: (any Error).self) {
            try await self.run(["pieces", "capture", self.path("chair.objcap"), "--output", self.path("out.obj")])
        }
        await #expect(throws: (any Error).self) {
            try await self.run(["pieces", "synthesize-capture", "--output", self.path("chair.folder")])
        }
        await #expect(throws: (any Error).self) {
            try await self.run([
                "pieces", "capture", self.path("chair.objcap"), "--output", self.path("same.usdz"), "--full-output",
                self.path("./same.usdz"),
            ])
        }
    }
}
