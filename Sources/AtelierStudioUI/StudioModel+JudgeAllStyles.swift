#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Judge Styles of All Pieces… (decision 1396): what the question names before any call.
    struct JudgeAllStylesQuestion: Equatable {
        /// The pieces to judge, in the catalog's order: no owner's choice, and no reading current for their source.
        var pieceIDs: [String]
        /// Pieces with neither a photo on this Mac nor a model, and no reading: skipped.
        var noSource: [String]
        /// Pieces with a reading left alone: current for their source, or made on another Mac whose source this one
        /// lacks.
        var alreadyJudged: Int
        /// Pieces whose style the owner chose, left alone.
        var ownersChoice: Int
        /// The judge's chosen model; `nil` asks for one in the question.
        var modelName: String?
    }

    /// A run of Judge Styles of All Pieces…, one piece at a time, which the line under PIECES shows (decision 1396).
    struct JudgeAllStylesRun: Equatable {
        /// A piece the judge gave no reading for, and the piece sheet's words for why.
        struct Failure: Equatable {
            var pieceID: String
            var words: String
        }

        /// Why a run ended.
        enum End: Equatable {
            /// Every piece was tried.
            case complete
            /// The owner pressed Stop; the call in flight finished first.
            case stopped
            /// The judge's model reached its usage limit.
            case usageLimit
            /// The launch's budget or the ledger refused a call, in its words.
            case refused(String)
            /// The catalog could not be read or written.
            case catalogUnreadable
        }

        /// The pieces asked about.
        var total: Int
        /// The 1-based position of the piece being judged, or the last judged once the run ends; 0 before the first.
        var position = 0
        var judged: [String] = []
        var failures: [Failure] = []
        /// Pieces skipped for having no photo or model, the question's and any found while running.
        var skipped: [String] = []
        /// Pieces judged elsewhere while the run went (from their sheet, or already current when reached): passed over.
        var passedOver: [String] = []
        /// Whether Stop was pressed: the run ends after the call in flight.
        var stopRequested = false
        /// `nil` while running.
        var end: End?

        var isFinished: Bool { end != nil }
    }

    extension StudioModel {
        /// Whether Judge Styles of All Pieces… can be asked: a judge in this launch, pieces in the catalog, and no such
        /// run or question already up.
        var canJudgeAllStyles: Bool {
            pieceStyleJudge != nil && !pieces.isEmpty && judgeAllStylesQuestion == nil
                && judgeAllStyles?.isFinished != false && !isMovingHouse
        }

        /// Each piece's name, by ID, for the summary's words.
        var pieceNames: [String: String] {
            Dictionary(pieces.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        }

        /// Works out which pieces would be judged, with no call, and asks (decision 1396). A dry run of the pass the
        /// run makes, so the count is the run's: the owner's choices and current readings are left alone.
        func requestJudgeAllStyles() async {
            guard canJudgeAllStyles, let judge = pieceStyleJudge else { return }
            let pass = PieceStyleJudgingPass(
                pieces: pieceCatalog, catalog: listingServices?.catalog, judge: judge, modelName: "",
                profiles: pieceStyleProfiles)
            let renderer = styleRenderer
            // Hashing the photos and models reads files, so the dry run runs off the main actor.
            guard let summary = try? await pass.run(dryRun: true, render: renderer) else {
                notice = Notice(message: "The catalog could not be read, so no style was judged.")
                return
            }
            guard canJudgeAllStyles else { return }
            refreshStyleJudgeModel()
            let read = Set(pieces.filter { $0.style?.judged != nil }.map(\.id))
            judgeAllStylesQuestion = JudgeAllStylesQuestion(
                pieceIDs: summary.wouldJudge, noSource: summary.noSource.filter { !read.contains($0) },
                alreadyJudged: summary.current.count + summary.noSource.filter(read.contains).count,
                ownersChoice: summary.ownersChoice.count, modelName: chosenModelForJudging)
            judgeAllStyles = nil
        }

        /// The question's Cancel.
        func cancelJudgeAllStyles() {
            judgeAllStylesQuestion = nil
        }

        /// The question's Judge: judges its pieces one at a time with `modelName`, saved as the setting when it is not
        /// already, as Judge Style's menu does (decision 1069). Each call goes through the judge, which counts it
        /// against the launch's budget and in the ledger.
        func startJudgeAllStyles(modelName: String) {
            guard !refusesWhileHouseMoves() else { return }
            guard !isStoppingToQuit, let question = judgeAllStylesQuestion, let judge = pieceStyleJudge,
                judge.modelNames.contains(modelName)
            else { return }
            judgeAllStylesQuestion = nil
            if chosenModelForJudging != modelName { chooseStyleJudgeModel(modelName) }
            judgeAllStyles = JudgeAllStylesRun(total: question.pieceIDs.count, skipped: question.noSource)
            let pass = PieceStyleJudgingPass(
                pieces: pieceCatalog, catalog: listingServices?.catalog, judge: judge, modelName: modelName,
                profiles: pieceStyleProfiles)
            let renderer = styleRenderer
            judgeAllStylesTask = Task { [weak self] in
                await self?.judgeAll(question.pieceIDs, pass: pass, render: renderer)
            }
        }

        /// Stop: the run ends after the call in flight, whose reading is kept.
        func stopJudgeAllStyles() {
            guard judgeAllStyles?.isFinished == false else { return }
            judgeAllStyles?.stopRequested = true
        }

        /// Closes a finished run's summary.
        func dismissJudgeAllStyles() {
            guard judgeAllStyles?.isFinished == true else { return }
            judgeAllStyles = nil
        }

        /// Whether piece styles are being judged: the run, or a piece from its sheet or on add; quitting asks first.
        var isJudgingStyles: Bool {
            judgeAllStyles?.isFinished == false || !judgingPieceIDs.isEmpty
        }

        /// Stops every judging for a quit or a closed window: the run after its call in flight, and the tasks canceled.
        /// Returns the tasks to wait for.
        func stopStyleJudging() -> [Task<Void, Never>] {
            stopJudgeAllStyles()
            let tasks = styleJudgingTasks + [judgeAllStylesTask].compactMap { $0 }
            for task in tasks { task.cancel() }
            return tasks
        }

        /// Waits for the run, for tests and screenshots.
        func waitForJudgeAllStyles() async {
            await judgeAllStylesTask?.value
        }

        private func judgeAll(
            _ ids: [String], pass: PieceStyleJudgingPass, render: @escaping PieceStyleJudgingPass.Renderer
        ) async {
            for (offset, id) in ids.enumerated() {
                if judgeAllStyles?.stopRequested == true { return endJudgeAll(.stopped) }
                // Judge Style on the same piece, started from its sheet, is already judging it.
                if judgingPieceIDs.contains(id) {
                    judgeAllStyles?.passedOver.append(id)
                    continue
                }
                judgeAllStyles?.position = offset + 1
                judgingPieceIDs.insert(id)
                pieceStyleNotes[id] = nil
                // One piece a pass: never the owner's choice, never a current reading (decision 1062).
                let summary = try? await pass.run(pieceIDs: [id], render: render)
                judgingPieceIDs.remove(id)
                guard let summary else { return endJudgeAll(.catalogUnreadable) }
                if let refusal = summary.refusal { return endJudgeAll(.refused(refusal)) }
                if summary.judged.contains(id) {
                    judgeAllStyles?.judged.append(id)
                } else if summary.noSource.contains(id) {
                    judgeAllStyles?.skipped.append(id)
                } else if summary.current.contains(id) || summary.ownersChoice.contains(id) {
                    // Judged, or chosen, elsewhere since the question was asked.
                    judgeAllStyles?.passedOver.append(id)
                } else if let words = styleJudgingNote(for: id, summary: summary) {
                    judgeAllStyles?.failures.append(.init(pieceID: id, words: words))
                    pieceStyleNotes[id] = words
                }
                reloadPieces(readingPlacements: false)
                if summary.failed[id]?.isUsageLimit == true { return endJudgeAll(.usageLimit) }
            }
            // Every piece tried; a Stop pressed during the last call still says Stopped.
            endJudgeAll(judgeAllStyles?.stopRequested == true ? .stopped : .complete)
        }

        /// `--judge-all-styles` (decision 1396), after `--piece-model` has given a piece the made-up chair: a stand-in judge
        /// whose every call waits until the launch quits, its model `stand-in` chosen in memory alone, then the question
        /// (`ask`) or the run with its first call in flight (`judging`). No model is called and no defaults are written.
        func stageJudgeAllStyles(_ shot: StudioLaunchOptions.JudgeAllStylesShot) async {
            let defaults = UserDefaults(suiteName: "atelier-screenshot-judge-all-styles")
            // The registration domain is never written to disk.
            defaults?.register(defaults: [PieceStyleJudgeSetting.key: "stand-in"])
            pieceStyleJudgeSetting = PieceStyleJudgeSetting(defaults: defaults)
            pieceStyleJudge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, _ in
                while !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
                return nil
            }
            reloadPieces(readingPlacements: false)
            await requestJudgeAllStyles()
            guard shot == .judging else { return }
            startJudgeAllStyles(modelName: "stand-in")
            for _ in 0..<200 where judgeAllStyles?.position ?? 0 == 0 {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        private func endJudgeAll(_ end: JudgeAllStylesRun.End) {
            judgeAllStyles?.end = end
            reloadPieces(readingPlacements: false)
        }
    }
#endif
