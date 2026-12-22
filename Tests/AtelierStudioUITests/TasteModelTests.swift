#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Settings' Taste tab (decision 1250), over made-up ratings in memory or in a temporary folder.
    @MainActor
    struct TasteModelTests {
        private static let liked = [0.6, 0.65, 0.7, 0.7, 0.75, 0.75, 0.8, 0.8, 0.85, 0.9]
        private static let disliked = [0, 0.05, 0.1, 0.1, 0.2, 0.7]
        private nonisolated static let date = Date(timeIntervalSince1970: 1_797_800_000)

        private nonisolated static func rated(_ id: String, floated: Double, stars: Int) -> TasteEvent {
            TasteEvent(
                date: date, house: "made-up", room: "bedroom", roomType: .bedroom,
                kind: .rated(
                    TasteEvent.Rating(
                        stars: stars, note: "",
                        snapshot: TasteSnapshot(
                            digest: id, profileID: nil, readings: TendencyReadings([.floated: floated, .rugs: 1]),
                            plainScore: 0.5 + floated / 4, ruleScores: [:]))))
        }

        private func fill(_ store: any TasteRecording) throws {
            for (index, value) in Self.liked.enumerated() {
                try store.append(Self.rated("liked-\(index)", floated: value, stars: 5))
            }
            for (index, value) in Self.disliked.enumerated() {
                try store.append(Self.rated("disliked-\(index)", floated: value, stars: 1))
            }
        }

        /// The shipped test playbook with the store's targets, and with a hand-written profile when named.
        private nonisolated static func playbook(
            personal: URL? = nil, learned: URL? = nil
        ) -> Result<Playbook, PlaybookError>? {
            Result { () throws(PlaybookError) in
                try Playbook.load(
                    from: repoRoot.appending(path: "Tests/Support/Playbook/shipped"), personalProfile: personal,
                    learnedTargets: learned)
            }
        }

        private nonisolated static var handWritten: URL {
            repoRoot.appending(path: "Tests/Support/Playbook/taste/personal-floated.md")
        }

        private final class Changes {
            var playbook = 0
            var history = 0
        }

        private func model(
            _ store: (any TasteRecording)?, _ changes: Changes = Changes(), defaults: UserDefaults? = nil,
            loadPlaybook: @escaping @Sendable () -> Result<Playbook, PlaybookError>? = { TasteModelTests.playbook() }
        ) -> TasteModel {
            TasteModel(
                store: store, loadPlaybook: loadPlaybook, onChange: { changes.playbook += 1 },
                onHistoryDeleted: { changes.history += 1 }, defaults: defaults, now: { Self.date })
        }

        private func floated(_ model: TasteModel) -> TasteProposal? {
            model.result?.proposals.first { $0.measure == .floated }
        }

        @Test func acceptWritesLearnedAndReloads() async throws {
            let (log, changes) = (StandInTasteLog(), Changes())
            try fill(log)
            let model = model(log, changes)
            await model.refresh()
            #expect(model.counts == TasteCounts(rated: 16, kept: 0, discarded: 0))
            #expect(model.agreement?.count == 16 && model.agreement?.recomputed == 0)
            let proposal = try #require(floated(model))
            #expect(TasteText.range(proposal.proposed) == "0.69 to 0.81")
            #expect(try log.learned().targets.isEmpty && changes.playbook == 0)

            await model.accept(.floated)
            let target = try #require(try log.learned().target(.floated))
            #expect(target.tendency == proposal.proposed && target.acceptedAt == Self.date)
            #expect(model.accepted == [target] && floated(model) == nil)
            #expect(changes.playbook == 1 && changes.history == 0 && model.problem == nil)

            // Removed, it is proposed again at once.
            await model.remove(.floated)
            #expect(try log.learned().targets.isEmpty && model.accepted.isEmpty)
            #expect(floated(model) == proposal && changes.playbook == 2)
        }

        @Test func declineHidesUntilFiveMoreSamples() async throws {
            let (log, changes) = (StandInTasteLog(), Changes())
            try fill(log)
            let model = model(log, changes)
            await model.refresh()
            await model.decline(.floated)
            #expect(floated(model) == nil && model.result?.silent[.floated] == .declined(revisitAt: 21))
            #expect(changes.playbook == 0)
            for index in 0..<5 {
                #expect(floated(model) == nil)
                try log.append(Self.rated("more-\(index)", floated: 0.75, stars: 4))
                await model.refresh()
            }
            #expect(floated(model) != nil)
        }

        @Test func acceptingUnderAHandWrittenTargetKeepsTheHandWritten() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = TasteLog(directory: folder)
            try fill(log)
            let load: @Sendable () -> Result<Playbook, PlaybookError>? = {
                Self.playbook(personal: Self.handWritten, learned: folder.appending(path: "learned.json"))
            }
            let model = model(log, loadPlaybook: load)
            await model.refresh()
            let proposal = try #require(floated(model))
            #expect(proposal.currentIsHandWritten && proposal.current?.minimum == 0.5)
            await model.accept(.floated)
            #expect(try log.learned().target(.floated) != nil)
            let written = (try load()?.get())?.personal?.target(.floated)
            #expect(written?.minimum == 0.5 && written?.maximum == nil)
            #expect(model.accepted.count == 1 && model.handWritten[.floated] == written)
        }

        /// The owner rated something while the tab was open: nothing they did not see is accepted or declined.
        @Test func aProposalThatChangedIsShownAgainAndNotAccepted() async throws {
            let (log, changes) = (StandInTasteLog(), Changes())
            try fill(log)
            let model = model(log, changes)
            await model.refresh()
            let shown = try #require(floated(model))
            try log.append(Self.rated("later", floated: 0.95, stars: 5))
            await model.accept(.floated)
            #expect(try log.learned() == LearnedTargets() && changes.playbook == 0)
            #expect(model.problem == TasteText.proposalChanged)
            let now = try #require(floated(model))
            #expect(now != shown)
            await model.accept(.floated)
            #expect(try log.learned().target(.floated)?.tendency == now.proposed && model.problem == nil)
        }

        /// A decline written after the tab was read, by another window or process, is not lost by an accept.
        @Test func anAcceptKeepsWhatWasWrittenMeanwhile() async throws {
            let log = StandInTasteLog()
            try fill(log)
            let model = model(log)
            await model.refresh()
            var other = try log.learned()
            let plants = Tendency(measure: .plants, minimum: 1, maximum: nil)
            other.declined = [.init(proposed: plants, sampleCount: 9, declinedAt: Self.date)]
            try log.writeLearned(other)
            await model.accept(.floated)
            let learned = try log.learned()
            #expect(learned.declined.map(\.proposed) == [plants] && learned.targets.count == 1)
        }

        @Test func deleteHistoryKeepsAcceptedByDefault() async throws {
            let (log, changes) = (StandInTasteLog(), Changes())
            try fill(log)
            let model = model(log, changes)
            await model.refresh()
            await model.accept(.floated)
            model.alsoRemovesTargets = true
            model.askToDelete()
            #expect(model.asksToDelete && !model.alsoRemovesTargets)
            await model.deleteHistory(includingLearned: model.alsoRemovesTargets)
            #expect(!model.asksToDelete && log.appended.isEmpty)
            #expect(model.accepted.count == 1 && model.counts.rated == 0)
            #expect(changes.playbook == 1 && changes.history == 1)
            await model.deleteHistory(includingLearned: true)
            #expect(model.accepted.isEmpty && changes.playbook == 2 && changes.history == 2)
        }

        @Test func withoutAStoreTheTabSaysSo() async {
            let (changes, counter) = (Changes(), Counter())
            let model = model(
                nil, changes,
                loadPlaybook: {
                    counter.add()
                    return nil
                })
            #expect(model.problem == "This launch keeps no taste history.")
            await model.refresh()
            await model.accept(.floated)
            await model.decline(.floated)
            await model.remove(.floated)
            model.askToDelete()
            await model.deleteHistory(includingLearned: true)
            #expect(model.problem == "This launch keeps no taste history." && !model.asksToDelete)
            #expect(changes.playbook == 0 && changes.history == 0 && counter.count == 0)
        }

        private final class Counter: Sendable {
            private let value = Mutex(0)
            func add() { value.withLock { $0 += 1 } }
            var count: Int { value.withLock { $0 } }
        }

        @Test func aDamagedLogShowsItsSkippedLines() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = TasteLog(directory: folder)
            try fill(log)
            let file = folder.appending(path: "choices.jsonl")
            try (try Data(contentsOf: file) + Data("not a line\n".utf8)).write(to: file)
            let model = model(log)
            await model.refresh()
            #expect(model.skippedLines == 1 && model.counts.rated == 16 && floated(model) != nil)
        }

        /// A `learned.json` that cannot be read turns the answers off and names the file and the ways out. Deleting the
        /// history alone fails after the log is gone, and says so; deleting the targets too mends it.
        @Test func aDamagedTargetsFileTurnsTheAnswersOffUntilDeleted() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let (log, changes) = (TasteLog(directory: folder), Changes())
            try fill(log)
            let file = folder.appending(path: "learned.json")
            let damaged = Data("{ made up".utf8)
            try damaged.write(to: file)
            let model = model(log, changes, loadPlaybook: { Self.playbook(learned: file) })
            await model.refresh()
            let told = try #require(model.learnedProblem)
            #expect(told.contains(file.path) && told.contains("Fix the file by hand"))
            #expect(!model.canAccept && !model.canChangeTargets)
            await model.accept(.floated)
            await model.decline(.floated)
            #expect(try Data(contentsOf: file) == damaged && changes.playbook == 0)

            await model.deleteHistory(includingLearned: false)
            #expect(model.problem?.hasPrefix("Your choices and ratings were deleted") == true, "\(model.problem ?? "")")
            #expect(model.counts.rated == 0 && changes.history == 1 && model.learnedProblem != nil)
            await model.deleteHistory(includingLearned: true)
            #expect(model.problem == nil && model.learnedProblem == nil && model.canAccept)
        }

        /// An accepted target a rule marks down is left out of the profile, and its row says why.
        @Test func aSkippedTargetSaysWhy() async throws {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            let log = TasteLog(directory: folder)
            var learned = LearnedTargets()
            learned.targets = [
                .init(
                    tendency: Tendency(measure: .ceilingLightShare, minimum: nil, maximum: 0), acceptedAt: Self.date,
                    liked: 8, disliked: 0, roomTypes: [.bedroom])
            ]
            try log.writeLearned(learned)
            let file = folder.appending(path: "learned.json")
            let model = model(log, loadPlaybook: { Self.playbook(learned: file) })
            await model.refresh()
            let line = try #require(model.skippedTargets[.ceilingLightShare])
            #expect(line.contains("decision 208") && line.contains(file.path) && line.contains("Remove it here"))
            await model.remove(.ceilingLightShare)
            #expect(model.skippedTargets.isEmpty && model.accepted.isEmpty)
        }

        /// Without the playbook nothing tells whether a target is hand-written, so none can be accepted.
        @Test func withoutThePlaybookNothingIsAccepted() async throws {
            let log = StandInTasteLog()
            try fill(log)
            let model = model(log, loadPlaybook: { nil })
            await model.refresh()
            #expect(floated(model) != nil && !model.canAccept && model.problem == TasteText.noPlaybook)
            await model.accept(.floated)
            #expect(try log.learned().targets.isEmpty)
        }

        /// A profile that cannot be read is named, with what is wrong with it.
        @Test func anUnreadableProfileIsNamed() async throws {
            let log = StandInTasteLog()
            try fill(log)
            let model = model(
                log, loadPlaybook: { .failure(.frontMatter(path: "/made-up/profile.md", line: 3, message: "not YAML")) }
            )
            await model.refresh()
            let problem = try #require(model.problem)
            #expect(problem.hasPrefix("/made-up/profile.md:3: not YAML. Until it can be read"))
            #expect(floated(model) != nil && !model.canAccept)
        }

        @Test func theNoteOnPromptsShowsOnce() async throws {
            let suite = "taste-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let log = StandInTasteLog()
            let first = model(log, defaults: defaults)
            await first.refresh()
            // With nothing to accept the note waits.
            #expect(!first.showsNotice && !defaults.bool(forKey: TasteModel.noticeKey))
            try fill(log)
            await first.refresh()
            #expect(first.showsNotice && defaults.bool(forKey: TasteModel.noticeKey))
            await first.refresh()
            #expect(first.showsNotice)
            first.closed()
            await first.refresh()
            #expect(!first.showsNotice)
            let second = model(log, defaults: defaults)
            await second.refresh()
            #expect(!second.showsNotice)
        }

        // MARK: The marks

        @Test func marksAtOnePlaceAreStackedAndOpenBoundsReachTheEnd() {
            let scale = TasteMarksGeometry(span: 0...1, width: 110)
            #expect(scale.x(0) == 5 && scale.x(1) == 105 && scale.x(0.5) == 55)
            let marks = scale.marks([0.5, 0, 0.5, 0.5])
            #expect(marks.map(\.x) == [5, 55, 55, 55] && marks.map(\.lift) == [0, 0, 8, 16])
            let many = scale.marks(Array(repeating: 0.5, count: 33))
            #expect(Set(many.map(\.lift)).count == 33 && many.last?.lift == TasteMarksGeometry.highest)
            #expect(scale.range(of: Tendency(measure: .floated, minimum: 0.5, maximum: nil)) == 55...110)
            #expect(scale.range(of: Tendency(measure: .floated, minimum: nil, maximum: 0.5)) == 0...55)
            #expect(TasteMarksGeometry(span: 1...1, width: 110).x(1) == 55)
        }

        /// The filled marks are the palette's accent and the hollow ones its text color, in each appearance.
        @Test(arguments: [false, true], [false, true])
        func theMarksUseThePalette(isDark: Bool, increasedContrast: Bool) throws {
            let appearance = StudioAppearance(increasedContrast: increasedContrast, reduceTransparency: false)
            let colors = StudioColors.resolve(colorScheme: isDark ? .dark : .light, appearance: appearance)
            func pixels(of color: PlanTheme.Color, liked: [Double], disliked: [Double]) throws -> Int {
                let proposal = TasteProposal(
                    measure: .floated, proposed: Tendency(measure: .floated, minimum: 0.9, maximum: nil), current: nil,
                    currentIsHandWritten: false, strength: .supported, liked: liked, disliked: disliked, span: 0...1,
                    roomTypes: [.bedroom], handEdits: nil)
                let renderer = ImageRenderer(
                    content: TasteMarks(proposal: proposal).frame(width: 300).background(colors.card)
                        .environment(\.studioColors, colors).environment(\.studioAppearance, appearance))
                renderer.scale = 2
                let image = try #require(renderer.cgImage)
                var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
                let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
                bytes.withUnsafeMutableBytes { buffer in
                    CGContext(
                        data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                        .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                }
                return stride(from: 0, to: bytes.count, by: 4).filter { offset in
                    abs(Int(bytes[offset]) - color.red) + abs(Int(bytes[offset + 1]) - color.green)
                        + abs(Int(bytes[offset + 2]) - color.blue) <= 6
                }.count
            }
            let (accent, text) = (colors.palette.accent, colors.palette.text)
            let one = try pixels(of: accent, liked: [0.2], disliked: [])
            #expect(try pixels(of: accent, liked: [0.2, 0.4, 0.4], disliked: []) > one + 100)
            // A disliked mark adds no accent, and its middle is the card's color: only its ring is drawn.
            #expect(try pixels(of: accent, liked: [0.2], disliked: [0.5]) == one)
            let ring =
                try pixels(of: text, liked: [0.2], disliked: [0.5])
                - (try pixels(of: text, liked: [0.2], disliked: []))
            #expect(ring > 10 && ring < 150, "\(ring)")
        }

        /// The tab lays out with every section filled, in the window's sheet too.
        @Test func theTabDraws() async throws {
            let log = StandInTasteLog()
            try fill(log)
            let model = model(log)
            await model.refresh()
            let host = NSHostingView(rootView: TasteSettingsSheet(taste: model, done: {}))
            host.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width >= 560 && host.fittingSize.height >= 620)
        }
    }
#endif
