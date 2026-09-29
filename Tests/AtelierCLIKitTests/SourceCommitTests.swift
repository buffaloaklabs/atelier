import Foundation
import Testing

@testable import AtelierCLIKit

struct SourceCommitTests {
    private let built = Date(timeIntervalSince1970: 1_790_000_000)
    private let head = "0123456789abcdef0123456789abcdef01234567"

    @Test func theCheckedOutCommitIsTheBuiltOneOnlyWhenNothingChangedSinceTheBuild() {
        #expect(
            SourceCommit.resolve(
                head: head, treeClean: true, newestSourceChange: built.addingTimeInterval(-60), builtAt: built)
                == head)
        // Uncommitted changes: the build may hold them.
        #expect(
            SourceCommit.resolve(
                head: head, treeClean: false, newestSourceChange: built.addingTimeInterval(-60), builtAt: built) == nil)
        // A source changed after the build, as a revert or a checkout does: the build is of something else.
        #expect(
            SourceCommit.resolve(
                head: head, treeClean: true, newestSourceChange: built.addingTimeInterval(60), builtAt: built) == nil)
        #expect(SourceCommit.resolve(head: nil, treeClean: true, newestSourceChange: nil, builtAt: built) == nil)
        #expect(SourceCommit.resolve(head: head, treeClean: true, newestSourceChange: nil, builtAt: nil) == nil)
    }

    @Test func evalRunTakesAllowPromptChange() throws {
        let command = try EvalCommand.Run.parse(["--models", "m", "--resume", "/tmp/run", "--allow-prompt-change"])
        #expect(command.allowPromptChange)
        #expect(try !EvalCommand.Run.parse(["--models", "m"]).allowPromptChange)
    }
}
