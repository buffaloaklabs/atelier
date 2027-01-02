#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierTestSupport
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// The Designer sheet's interview (decisions 2153 to 2157), over a made-up interviewer.
    @MainActor
    struct StudioInterviewTests {
        /// Replies in turn, and keeps what it was asked.
        final class StandInInterviewer: InterviewAsking {
            private let state: Mutex<(replies: [InterviewReply], inputs: [InterviewInput])>

            init(_ replies: [InterviewReply]) { state = Mutex((replies, [])) }

            var inputs: [InterviewInput] { state.withLock { $0.inputs } }

            func next(_ input: InterviewInput, modelName: String) async -> InterviewReply {
                state.withLock {
                    $0.inputs.append(input)
                    return $0.replies.isEmpty ? .failed("No more.") : $0.replies.removeFirst()
                }
            }
        }

        private let house: House
        private static let who = InterviewQuestion(text: "Who reads here?", form: .open)
        private static let light = InterviewQuestion(
            text: "What light?", form: .choice(options: ["Dim", "Bright"], several: false))
        private static let summary = InterviewSummary(
            brief: "I want to read.", lasting: "Two adults read here.", profileIDs: ["japandi", "gone"])

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(_ interviewer: StandInInterviewer, remaining: Int = 100) async -> StudioModel {
            let playbook = try? Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let model = StudioModel(
                house: house, playbook: playbook, designer: StandIn([:]), calls: StandInLedger(remaining: remaining))
            model.interviewer = interviewer
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            model.openDesigner()
            await model.refreshTally()
            return model
        }

        private func state(_ model: StudioModel) throws -> InterviewState {
            try #require(model.interviews["living-rect"])
        }

        private func answer(_ model: StudioModel, _ answer: InterviewAnswer) async {
            model.interviews["living-rect"]?.draft = answer
            model.answerInterview()
            await model.waitForInterview()
        }

        @Test func theAnswersBecomeTheBriefTheStylesAndTheRoomsText() async throws {
            let interviewer = StandInInterviewer([
                .step(.question(Self.who)), .step(.question(Self.light)), .step(.summary(Self.summary)),
            ])
            let model = await open(interviewer)
            model.openInterview()
            await model.waitForInterview()
            #expect(try state(model).question == Self.who)
            // An empty answer goes nowhere.
            model.answerInterview()
            #expect(try state(model).turns.isEmpty)
            await answer(model, InterviewAnswer(words: "The two of us."))
            await answer(model, InterviewAnswer(chosen: [1]))
            #expect(interviewer.inputs.map(\.turns.count) == [0, 1, 2])
            let summed = try state(model)
            #expect(summed.summary?.profileIDs == ["japandi"] && summed.summary?.addsLasting == true)

            model.interviews["living-rect"]?.summary?.brief = "I want to read by the window."
            await model.useInterview()
            let sheet = try #require(model.designerSheet)
            #expect(sheet.brief == "I want to read by the window." && !sheet.showsInterview)
            #expect(sheet.styles.filter(\.isChecked).map(\.profileID) == ["japandi"])
            #expect(model.interviews.isEmpty)
            #expect(try house.store(forRoom: "living-rect").room().about == "Two adults read here.")
            // Nothing was designed.
            #expect(model.designRun == nil)
        }

        @Test func goingBackAsksNothingUntilTheAnswerChanges() async throws {
            let interviewer = StandInInterviewer([
                .step(.question(Self.who)), .step(.question(Self.light)), .step(.question(Self.who)),
            ])
            let model = await open(interviewer)
            model.openInterview()
            await model.waitForInterview()
            await answer(model, InterviewAnswer(words: "Us."))
            model.backInInterview()
            #expect(try state(model).question == Self.who && state(model).draft.words == "Us.")
            model.answerInterview()
            #expect(try state(model).question == Self.light && interviewer.inputs.count == 2)
            model.backInInterview()
            await answer(model, InterviewAnswer(words: "Only me."))
            #expect(interviewer.inputs.count == 3 && interviewer.inputs[2].turns.first?.answer.words == "Only me.")
        }

        @Test func enoughIsSummedUpWithTheAnswerBeingGiven() async throws {
            let interviewer = StandInInterviewer([
                .step(.question(Self.who)), .failed("Too slow."), .step(.summary(Self.summary)),
            ])
            let model = await open(interviewer)
            model.openInterview()
            await model.waitForInterview()
            #expect(try !model.canFinishInterview(state(model)))
            model.interviews["living-rect"]?.draft.words = "Us."
            model.finishInterview()
            await model.waitForInterview()
            #expect(try state(model).problem == "Too slow.")
            model.retryInterview()
            await model.waitForInterview()
            #expect(interviewer.inputs.suffix(2).allSatisfy { $0.mustFinish && $0.turns.count == 1 })
            #expect(try state(model).summary?.brief == "I want to read." && state(model).problem == nil)
        }

        @Test func closingKeepsItAndStartingOverDoesNot() async throws {
            let interviewer = StandInInterviewer([
                .step(.question(Self.who)), .step(.question(Self.light)), .step(.question(Self.who)),
            ])
            let model = await open(interviewer)
            model.openInterview()
            await model.waitForInterview()
            await answer(model, InterviewAnswer(words: "Us."))
            model.closeInterview()
            #expect(model.designerSheet?.showsInterview == false)
            model.dismissDesigner()
            model.openDesigner()
            model.openInterview()
            #expect(try state(model).question == Self.light && interviewer.inputs.count == 2)
            model.restartInterview()
            await model.waitForInterview()
            #expect(try state(model).turns.isEmpty && interviewer.inputs.count == 3)
        }

        @Test func withNoCallsLeftNothingIsAsked() async throws {
            let interviewer = StandInInterviewer([.step(.question(Self.who))])
            let model = await open(interviewer, remaining: 0)
            #expect(model.interviewBlock != nil)
            model.openInterview()
            #expect(model.interviews.isEmpty && interviewer.inputs.isEmpty)
        }

        @Test func textThatWouldNotFitKeepsTheButtonOff() async throws {
            let model = await open(StandInInterviewer([]))
            var summary = InterviewState.Summary(
                brief: "Read.", lasting: String(repeating: "a", count: RoomAbout.maximumLength + 1),
                addsLasting: true, profileIDs: [])
            #expect(model.interviewProblem(summary) != nil)
            summary.addsLasting = false
            #expect(model.interviewProblem(summary) == nil)
            summary.brief = " "
            #expect(model.interviewProblem(summary) != nil)
        }
    }
#endif
