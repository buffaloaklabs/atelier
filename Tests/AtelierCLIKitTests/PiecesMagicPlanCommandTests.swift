import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier pieces magicplan` (decision 570), on a made-up plan only.
@Suite(.serialized)
struct PiecesMagicPlanCommandTests {
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func synthesize(into folder: URL) throws {
        var command = try AtelierCommand.parseAsRoot(
            [
                "capture", "synthesize-magicplan", "--room", "living-rect", "--room", "bedroom-rect", "--traps",
                "--output", folder.path, "--fixtures", fixtures.path,
            ])
        try command.run()
    }

    private func command(_ arguments: [String]) throws -> PiecesCommand.Magicplan {
        try #require(try AtelierCommand.parseAsRoot(["pieces", "magicplan"] + arguments) as? PiecesCommand.Magicplan)
    }

    @Test func aDryRunWritesNothingAndTheRunAddsOnce() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan)
        let pieces = directory.appending(path: "pieces")
        try command([plan.path, "--pieces", pieces.path, "--dry-run"]).run()
        #expect(!FileManager.default.fileExists(atPath: pieces.path))
        try command([plan.path, "--pieces", pieces.path]).run()
        let catalog = PieceCatalog(url: pieces)
        #expect(try catalog.pieces().count == 9)
        try command([plan.path, "--pieces", pieces.path]).run()
        #expect(try catalog.pieces().count == 9)
    }

    @Test func theSummaryListsEveryOutcome() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory)
        let furniture = try MagicPlanFurniture.read(at: directory)
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [])
        let text = PiecesCommand.Magicplan.lines(plan, added: plan.additions, dryRun: true).joined(separator: "\n")
        #expect(text.contains("16 pieces of furniture in the plan."))
        #expect(text.contains("Would add 9 owned pieces, each height unconfirmed:"))
        #expect(text.contains("  Armchair 2 · Made-up Hall: armchair, 2′ 9½″ × 2′ 7½″"))
        #expect(
            text.contains(
                "No matching kind, not added:\n  furniture-0b5e7c1a-2f4d-4c8e-9a61-3d2f7e8b9c10 × 1 (named only in MagicPlan)\n  madeupwidget × 1"
            ))
        #expect(text.contains("Not furniture, not added:\n  bathtub × 1 (bathtub)"))
        #expect(text.contains("Left out:"))
    }

    @Test func theSummaryCountsWhatAnotherImportAddedMeanwhile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory)
        let plan = FurnitureImportPlan(furniture: try MagicPlanFurniture.read(at: directory), catalog: [])
        let catalog = PieceCatalog(url: directory.appending(path: "pieces"))
        try catalog.addFurniture(plan)
        let addition = try catalog.addFurniture(plan)
        let text = PiecesCommand.Magicplan.lines(
            plan, added: addition.added, skipped: addition.skipped, dryRun: false
        ).joined(separator: "\n")
        #expect(text.contains("Added 0 owned pieces, each height unconfirmed:\nAlready added by another import: 9."))
        #expect(!PiecesCommand.Magicplan.lines(plan, added: plan.additions, dryRun: true).joined().contains("another"))
    }

    @Test func aPlanThatCannotBeReadFails() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: ExitCode.failure) {
            try command([directory.path, "--pieces", directory.appending(path: "pieces").path]).run()
        }
    }
}
