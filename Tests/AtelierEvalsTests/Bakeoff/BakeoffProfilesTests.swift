import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The style vocabulary the judge's prompt is built from, with and without the owner's learned targets (decision 1240).
struct BakeoffProfilesTests {
    private static let shipped = repositoryRoot.appending(path: "Playbook")

    /// Writes a made-up `learned.json` with one accepted target into `folder`.
    private func writeLearned(in folder: URL) throws -> URL {
        var learned = LearnedTargets()
        learned.targets = [
            LearnedTargets.Target(
                tendency: Tendency(measure: .lowness, minimum: 0.6, maximum: nil),
                acceptedAt: Date(timeIntervalSince1970: 1_790_000_000), liked: 8, disliked: 5, roomTypes: [.livingRoom])
        ]
        let file = folder.appending(path: "learned.json")
        try ContractCoding.encoder.encode(learned).write(to: file)
        return file
    }

    @Test func learnedTargetsAloneLeaveTheJudgesPromptAsItWas() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let before = try Playbook.load(from: Self.shipped)
        let after = try Playbook.load(from: Self.shipped, learnedTargets: try writeLearned(in: folder))
        #expect(after.personal?.id == DesignProfile.learnedOnlyID)
        #expect(
            StyleJudgePrompt.hash(profiles: BakeoffProfiles.vocabulary(after))
                == StyleJudgePrompt.hash(profiles: BakeoffProfiles.vocabulary(before)))
    }

    /// The owner's own profile stays in the vocabulary, and a target merged into it changes nothing the judge reads.
    @Test func aHandWrittenProfileStaysInTheVocabulary() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let personal = repositoryRoot.appending(path: "Tests/Support/Playbook/extra/personal.md")
        let before = try Playbook.load(from: Self.shipped, personalProfile: personal)
        let after = try Playbook.load(
            from: Self.shipped, personalProfile: personal, learnedTargets: try writeLearned(in: folder))
        #expect(BakeoffProfiles.vocabulary(after).last?.id == "owner")
        #expect(
            StyleJudgePrompt.hash(profiles: BakeoffProfiles.vocabulary(after))
                == StyleJudgePrompt.hash(profiles: BakeoffProfiles.vocabulary(before)))
    }

    /// A design profile may take the learned profile's ID, and is still a style.
    @Test func aDesignProfileWithTheLearnedIDStaysInTheVocabulary() throws {
        var playbook = try Playbook.load(from: Self.shipped)
        playbook.profiles[0].id = DesignProfile.learnedOnlyID
        #expect(BakeoffProfiles.vocabulary(playbook).count == playbook.profiles.count)
        #expect(BakeoffProfiles.vocabulary(playbook).contains { $0.id == DesignProfile.learnedOnlyID })
    }
}
