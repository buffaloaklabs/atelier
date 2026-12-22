import AtelierStudio
import Foundation
import Testing

/// `StandInPhotoInstructor`, the made-up reader tests and screenshots bind (decision 1333).
struct StandInPhotoInstructorTests {
    static func request(_ file: String, instruction: String? = nil) -> PhotoInstructionRequest {
        PhotoInstructionRequest(
            productName: "Made-Up Chair", kind: "armchair", selectionLines: [],
            photo: URL(fileURLWithPath: "/made-up/\(file)"), markedPhoto: URL(fileURLWithPath: "/made-up/marked.jpg"),
            numbers: [1, 2, 3], instruction: instruction)
    }

    /// A fresh instructor for each test, so one test's calls never count in another's.
    static func instructor() -> StandInPhotoInstructor {
        StandInPhotoInstructor([
            "chair.jpg": PhotoReading(
                instruction: "Isolate the chair.", keep: [1, 7], needsEdit: false, model: "stand-in")
        ])
    }

    @Test func readsBySuffixAndCountsItsCalls() async {
        let instructor = Self.instructor()
        let outcome = await instructor.read(Self.request("photo-1-chair.jpg"), modelName: "stand-in")
        #expect(outcome.reading?.instruction == "Isolate the chair.")
        #expect(outcome.reading?.keep == [1])
        #expect(outcome.reading?.model == "stand-in")
        let unknown = await instructor.read(Self.request("other.jpg"), modelName: "stand-in")
        #expect(unknown.reading == nil)
        #expect(instructor.calls == 2)
    }

    @Test func anOwnersInstructionIsKept() async {
        let outcome = await Self.instructor().read(
            Self.request("chair.jpg", instruction: " Keep the chair\n"), modelName: "stand-in")
        #expect(outcome.reading?.instruction == "Keep the chair")
    }

    @Test func aRefusalMakesNoCall() async {
        let instructor = StandInPhotoInstructor([:], refusal: "No further call was made.")
        let outcome = await instructor.read(Self.request("chair.jpg"), modelName: "stand-in")
        #expect(outcome.reading == nil)
        #expect(outcome.refusal == "No further call was made.")
        #expect(instructor.calls == 0)
    }
}
