import Foundation
import Testing

@testable import AtelierCore

/// A canceled solve ends promptly and never returns a partial result.
struct SolverCancellationTests {
    @Test func aCanceledSolveReturnsNoLayoutAndSaysSo() async throws {
        let input = try SolverFixtures.input("office-small--video-calls", options: SolverFixtures.small)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await LayoutSolver.solve(input)
        }
        let output = await task.value
        #expect(output.layouts.isEmpty)
        #expect(output.notes == [LayoutSolver.canceledNote])
        #expect(output.unplaced.isEmpty)

        // The same input not canceled solves as before.
        let solved = await LayoutSolver.solve(input)
        #expect(!solved.layouts.isEmpty)
        #expect(!solved.notes.contains(LayoutSolver.canceledNote))
    }
}
