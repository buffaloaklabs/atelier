import AtelierStudio
import Foundation
import Testing

/// A photo's separate objects, as Vision numbers them, and the stand-in finder.
struct PhotoSubjectsTests {
    private static func subject(
        _ number: Int, share: Double, x: Double = 0.1, y: Double = 0.1, width: Double = 0.5, height: Double = 0.5
    ) -> PhotoSubject {
        PhotoSubject(number: number, x: x, y: y, width: width, height: height, share: share)
    }

    @Test func subjectsUnderOnePercentAreLeftOut() {
        let subjects = PhotoSubjects([
            Self.subject(1, share: 0.4), Self.subject(2, share: 0.009), Self.subject(3, share: 0.01),
        ])
        #expect(subjects.numbers == [1, 3])
        #expect(PhotoSubjects.minimumShare == 0.01)
    }

    @Test func atMostNineSubjectsLargestFirst() {
        let found = (1...12).map { Self.subject($0, share: Double($0) / 100) }
        let subjects = PhotoSubjects(found)
        #expect(PhotoSubjects.maximumCount == 9)
        #expect(subjects.numbers == [12, 11, 10, 9, 8, 7, 6, 5, 4])
        #expect(subjects.largest == 12)
        #expect(PhotoSubjects([]).largest == nil)
    }

    @Test func numbersAreNeverRenumbered() {
        let subjects = PhotoSubjects([
            Self.subject(3, share: 0.2), Self.subject(7, share: 0.5), Self.subject(1, share: 0.1),
        ])
        #expect(subjects.numbers == [7, 3, 1])
        #expect(Set(subjects.numbers) == [1, 3, 7])
    }

    @Test func aClickTakesTheSmallestBoxHoldingIt() {
        let subjects = PhotoSubjects([
            Self.subject(1, share: 0.6, x: 0, y: 0, width: 1, height: 1),
            Self.subject(2, share: 0.05, x: 0.4, y: 0.4, width: 0.2, height: 0.2),
            Self.subject(3, share: 0.2, x: 0.3, y: 0.3, width: 0.5, height: 0.5),
        ])
        #expect(subjects.number(at: 0.5, 0.5) == 2)
        #expect(subjects.number(at: 0.7, 0.7) == 3)
        #expect(subjects.number(at: 0.1, 0.9) == 1)
    }

    @Test func aClickOutsideEveryBoxTakesNone() {
        let subjects = PhotoSubjects([Self.subject(4, share: 0.2, x: 0.2, y: 0.2, width: 0.3, height: 0.3)])
        #expect(subjects.number(at: 0.9, 0.9) == nil)
        #expect(subjects.number(at: 0.1, 0.3) == nil)
    }

    @Test func keptDropsNumbersThatDoNotExist() {
        let subjects = PhotoSubjects([Self.subject(2, share: 0.3), Self.subject(5, share: 0.2)])
        #expect(subjects.kept(from: [5, 9, 0, 2, 5]) == [2, 5])
        #expect(subjects.kept(from: []) == [])
    }

    @Test func theStandInFinderAnswersByFileNameAndCopiesItsCutOut() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cutOut = folder.appendingPathComponent("cut.png")
        try Data([1, 2, 3]).write(to: cutOut)
        let photo = folder.appendingPathComponent("photo-2.jpg")
        try Data([9]).write(to: photo)
        let subjects = PhotoSubjects([Self.subject(1, share: 0.5), Self.subject(2, share: 0.2)])
        let finder = StandInSubjectFinder(["-2.jpg": subjects, "empty.jpg": PhotoSubjects([])], cutOut: cutOut)

        #expect(await finder.subjects(in: photo) == subjects)
        #expect(await finder.subjects(in: folder.appendingPathComponent("other.jpg")) == nil)
        let marked = folder.appendingPathComponent("marked.jpg")
        #expect(await finder.markedPhoto(of: photo, subjects: subjects, into: marked))
        #expect(FileManager.default.fileExists(atPath: marked.path))

        let output = folder.appendingPathComponent("prepared.png")
        #expect(try await finder.cutOut(photo, keeping: [1], into: output) == 1024)
        #expect(try Data(contentsOf: output) == Data([1, 2, 3]))

        await #expect(throws: PhotoPreparationError.noSubjects) {
            try await finder.cutOut(folder.appendingPathComponent("empty.jpg"), keeping: [1], into: output)
        }
        await #expect(throws: PhotoPreparationError.unreadable) {
            try await finder.cutOut(folder.appendingPathComponent("other.jpg"), keeping: [1], into: output)
        }
        let small = StandInSubjectFinder(["-2.jpg": subjects], cutOut: cutOut, shortSide: 180)
        await #expect(throws: PhotoPreparationError.tooSmall(pixels: 180)) {
            try await small.cutOut(photo, keeping: [2], into: output)
        }
    }

    @Test func eachErrorReadsAsTheSpecsSentence() {
        #expect(PhotoPreparationError.noSubjects.description == PhotoInstructionText.nothingFoundLine)
        #expect(PhotoPreparationError.tooSmall(pixels: 180).description == PhotoInstructionText.tooSmallLine(180))
        #expect(!PhotoPreparationError.unavailable.description.isEmpty)
        #expect(!PhotoPreparationError.unreadable.description.isEmpty)
    }
}
