import ArgumentParser
import AtelierStudio
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

/// `atelier listing isolate` over `StandInSubjectFinder`, so no test runs Vision (decision 1332).
struct ListingIsolateCommandTests {
    /// The stand-in, recording the numbers each cut-out keeps.
    final class RecordingFinder: PhotoSubjectFinding {
        let standIn: StandInSubjectFinder
        let kept = Mutex<[Set<Int>]>([])

        init(_ standIn: StandInSubjectFinder) { self.standIn = standIn }

        func subjects(in photo: URL) async -> PhotoSubjects? { await standIn.subjects(in: photo) }

        func markedPhoto(of photo: URL, subjects: PhotoSubjects, into file: URL) async -> Bool {
            await standIn.markedPhoto(of: photo, subjects: subjects, into: file)
        }

        func cutOut(_ photo: URL, keeping: Set<Int>, into file: URL) async throws(PhotoPreparationError) -> Int {
            kept.withLock { $0.append(keeping) }
            return try await standIn.cutOut(photo, keeping: keeping, into: file)
        }
    }

    private static let made = PhotoSubjects([
        PhotoSubject(number: 3, x: 0.1, y: 0.2, width: 0.4, height: 0.6, share: 0.18),
        PhotoSubject(number: 1, x: 0.6, y: 0.3, width: 0.2, height: 0.2, share: 0.04),
        PhotoSubject(number: 2, x: 0.55, y: 0.7, width: 0.1, height: 0.1, share: 0.012),
    ])

    private func setUp() throws -> (folder: URL, photo: URL, finder: RecordingFinder) {
        let folder = FileManager.default.temporaryDirectory.appending(path: "isolate-cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let photo = folder.appending(path: "photo.jpg")
        try Data("made-up photo".utf8).write(to: photo)
        let cutOut = folder.appending(path: "made-up-cut.png")
        try Data("made-up cut-out".utf8).write(to: cutOut)
        let finder = RecordingFinder(StandInSubjectFinder(["photo.jpg": Self.made], cutOut: cutOut, shortSide: 700))
        return (folder, photo, finder)
    }

    @Test func isolatePrintsEachObjectAndKeepsTheLargest() async throws {
        let (folder, photo, finder) = try setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        let output = folder.appending(path: "out.png")
        let marked = folder.appending(path: "marked.jpg")
        let captured = CapturedConsole()
        try await ListingCommand.$subjectFinder.withValue(finder) {
            try await ListingCommand.Isolate.parse([photo.path, "--output", output.path, "--marked", marked.path])
                .execute(console: captured.console)
        }
        #expect(finder.kept.withLock { $0 } == [[3]])
        let text = captured.outputText
        #expect(text.contains("Object 3: 18.0% of the photo, box from 10% across and 20% down, 40% wide and 60% high"))
        #expect(text.contains("Object 1: 4.0% of the photo"))
        #expect(text.contains("Object 2: 1.2% of the photo"))
        #expect(text.contains("Kept 1 of 3 objects: 3."))
        #expect(text.contains("Cut-out: 700 pixels on its short side, \(output.path)"))
        #expect(text.contains("Marked photo: \(marked.path)"))
        #expect(try Data(contentsOf: output) == Data("made-up cut-out".utf8))
        #expect(FileManager.default.fileExists(atPath: marked.path))
    }

    @Test func isolateKeepsTheNumbersNamed() async throws {
        let (folder, photo, finder) = try setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        let captured = CapturedConsole()
        try await ListingCommand.$subjectFinder.withValue(finder) {
            try await ListingCommand.Isolate.parse([
                photo.path, "--output", folder.appending(path: "out.png").path, "--keep", "1,2",
            ])
            .execute(console: captured.console)
        }
        #expect(finder.kept.withLock { $0 } == [[1, 2]])
        #expect(captured.outputText.contains("Kept 2 of 3 objects: 1, 2."))
    }

    @Test func isolateRefusesANumberThatDoesNotExist() async throws {
        let (folder, photo, finder) = try setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        await #expect(throws: ValidationError.self) {
            try await ListingCommand.$subjectFinder.withValue(finder) {
                try await ListingCommand.Isolate.parse([
                    photo.path, "--output", folder.appending(path: "out.png").path, "--keep", "3,7",
                ])
                .execute(console: CapturedConsole().console)
            }
        }
        #expect(finder.kept.withLock { $0 }.isEmpty)
        #expect(throws: (any Error).self) {
            try ListingCommand.Isolate.parse([photo.path, "--output", "out.png", "--keep", "one"])
        }
    }

    @Test func isolateExitsOneWhenNothingIsFound() async throws {
        let (folder, _, finder) = try setUp()
        defer { try? FileManager.default.removeItem(at: folder) }
        let empty = folder.appending(path: "empty.jpg")
        try Data("made-up blank".utf8).write(to: empty)
        let blank = RecordingFinder(
            StandInSubjectFinder(["empty.jpg": PhotoSubjects([])], cutOut: finder.standIn.cutOutImage))
        let captured = CapturedConsole()
        await #expect(throws: ExitCode(1)) {
            try await ListingCommand.$subjectFinder.withValue(blank) {
                try await ListingCommand.Isolate.parse([empty.path, "--output", folder.appending(path: "o.png").path])
                    .execute(console: captured.console)
            }
        }
        #expect(captured.errorText.contains(PhotoInstructionText.nothingFoundLine))
    }
}
