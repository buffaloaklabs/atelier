#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A room's interview as the Designer sheet shows it (decision 2153): the questions answered, the one on screen with
    /// the answer being given, and at the end what the designer understood, which the owner edits.
    struct InterviewState: Identifiable {
        struct Summary: Equatable {
            var brief: String
            var lasting: String
            var addsLasting: Bool
            var profileIDs: [String]
        }

        let id = UUID()
        var roomSlug: String
        var turns: [InterviewTurn] = []
        var question: InterviewQuestion?
        var draft = InterviewAnswer()
        /// The question that followed an answer gone back to, shown again with no call when the answer stands.
        var ahead: (turn: InterviewTurn, question: InterviewQuestion?, summary: Summary?)?
        var summary: Summary?
        /// Whether the call under way, or the one that failed, asks for the summary.
        var isFinishing = false
        var isAsking = false
        var problem: String?
        var isSaving = false
        /// What questions may compare, filled in while the owner answers the first ones.
        var photos = InterviewPhotos()
        var arrangements: [InterviewArrangements] = []
        /// The photos of each side of the question on screen, when it is about looks.
        var sides: [[InterviewPhoto]] = []
        /// The products shown by now, so a later question shows others.
        var shownPhotos: Set<String> = []
        var asking: Task<Void, Never>?
        var preparing: Task<Void, Never>?
    }

    extension StudioModel {
        /// Why Interview Me… is off; `nil` when it is on.
        var interviewBlock: String? {
            guard let sheet = designerSheet else { return "Open the Designer first." }
            if sheet.modelName.isEmpty { return "Choose a model." }
            if openRoom?.slug != sheet.roomSlug { return InterviewText.gone }
            return callsSpent
        }

        /// Why no model call may be made now.
        private var callsSpent: String? {
            switch callTally {
            case nil: "Reading the ledger…"
            case .failure(let error): "The ledger cannot be read: \(error.description)"
            case .success(let tally) where tally.remaining < 1: "This launch may make no more model calls."
            case .success: nil
            }
        }

        /// Shows the room's interview, starting one when it has none.
        func openInterview() {
            guard interviewer != nil, interviewBlock == nil, let slug = designerSheet?.roomSlug else { return }
            designerSheet?.showsInterview = true
            interviewThumbnails.forgetFailures()
            interviewThumbnails.setLoader(thumbnailBinding?.makeLoader())
            guard interviews[slug] == nil else { return }
            interviews[slug] = InterviewState(roomSlug: slug)
            prepareComparisons(slug)
            askNext(slug)
        }

        /// Back to the Designer sheet's own fields, the interview kept.
        func closeInterview() {
            designerSheet?.showsInterview = false
        }

        /// Starts the interview again from its first question.
        func restartInterview() {
            guard let slug = designerSheet?.roomSlug else { return }
            forgetInterview(slug)
            openInterview()
        }

        /// Ends the room's interview and its call.
        func forgetInterview(_ slug: String) {
            interviews[slug]?.asking?.cancel()
            interviews[slug]?.preparing?.cancel()
            interviews[slug] = nil
            if designerSheet?.roomSlug == slug { designerSheet?.showsInterview = false }
        }

        // MARK: Answering

        /// Takes the draft as the answer and asks for what comes next.
        func answerInterview(skipping: Bool = false) {
            guard let slug = designerSheet?.roomSlug, var state = interviews[slug], !state.isAsking,
                let question = state.question
            else { return }
            var answer = skipping ? .skip : state.draft
            answer.words = String(answer.words.prefix(InterviewLimits.maximumAnswerLength))
            guard answer.answers(question) else { return }
            let turn = InterviewTurn(question: question, answer: answer)
            state.turns.append(turn)
            let ahead = state.ahead
            state.ahead = nil
            state.draft = InterviewAnswer()
            state.question = nil
            if let ahead, ahead.turn == turn {
                state.summary = ahead.summary
                interviews[slug] = state
                if let next = ahead.question { show(next, in: slug) }
                return
            }
            interviews[slug] = state
            askNext(slug)
        }

        /// Returns to the question before, with its answer.
        func backInInterview() {
            guard let slug = designerSheet?.roomSlug, var state = interviews[slug], !state.isAsking, !state.isSaving,
                let last = state.turns.popLast()
            else { return }
            state.ahead = (last, state.question, state.summary)
            state.summary = nil
            state.problem = nil
            state.isFinishing = false
            state.draft = last.answer.skipped ? InterviewAnswer() : last.answer
            interviews[slug] = state
            show(last.question, in: slug)
        }

        /// Asks for the summary of what was said so far, the answer being given included.
        func finishInterview() {
            guard let slug = designerSheet?.roomSlug, var state = interviews[slug], !state.isAsking else { return }
            if let question = state.question, !state.draft.skipped, state.draft.answers(question) {
                state.turns.append(InterviewTurn(question: question, answer: state.draft))
            }
            guard state.turns.contains(where: { !$0.answer.skipped }) else { return }
            state.question = nil
            state.ahead = nil
            state.draft = InterviewAnswer()
            state.isFinishing = true
            interviews[slug] = state
            askNext(slug)
        }

        func retryInterview() {
            guard let slug = designerSheet?.roomSlug, interviews[slug]?.problem != nil else { return }
            askNext(slug)
        }

        /// Whether there is anything to sum up.
        func canFinishInterview(_ state: InterviewState) -> Bool {
            guard !state.isAsking else { return false }
            if let question = state.question, state.draft.answers(question) { return true }
            return state.turns.contains { !$0.answer.skipped }
        }

        private func askNext(_ slug: String) {
            guard !isStoppingToQuit, let interviewer, var state = interviews[slug], !state.isAsking,
                let sheet = designerSheet, sheet.roomSlug == slug
            else { return }
            guard let room = openRoom, room.slug == slug else {
                interviews[slug]?.problem = InterviewText.gone
                return
            }
            if let callsSpent {
                interviews[slug]?.problem = callsSpent
                return
            }
            state.isAsking = true
            state.problem = nil
            interviews[slug] = state
            let kept = sheet.keepsLockedPieces ? sheet.lockedItems : []
            let names = itemNames
            let shown = Set(
                state.turns.compactMap { turn in
                    if case .layouts(let contrast) = turn.question.form { contrast.id } else { nil }
                })
            let input = InterviewInput(
                room: room.room.room, keptPieces: kept.map { "\(names[$0.id]) (\($0.kind.rawValue))" },
                brief: sheet.brief.trimmingCharacters(in: .whitespacesAndNewlines), profiles: designStyles,
                photoKinds: state.photos.kinds,
                contrasts: state.arrangements.map(\.contrast).filter { !shown.contains($0.id) }, turns: state.turns,
                mustFinish: state.isFinishing)
            let id = state.id
            let modelName = sheet.modelName
            interviews[slug]?.asking = Task { [weak self] in
                let reply = await interviewer.next(input, modelName: modelName)
                guard !Task.isCancelled else { return }
                self?.receive(reply, slug: slug, id: id)
            }
        }

        private func receive(_ reply: InterviewReply, slug: String, id: UUID) {
            guard let state = interviews[slug], state.id == id else { return }
            interviews[slug]?.isAsking = false
            interviews[slug]?.asking = nil
            switch reply {
            case .failed(let words): interviews[slug]?.problem = words
            case .step(.question(let question)): show(question, in: slug)
            case .step(.summary(let summary)):
                let offered = Set(designStyles.map(\.id))
                interviews[slug]?.summary = InterviewState.Summary(
                    brief: summary.brief, lasting: summary.lasting, addsLasting: !summary.lasting.isEmpty,
                    profileIDs: summary.profileIDs.filter(offered.contains))
            }
            Task { await refreshTally() }
        }

        private func show(_ question: InterviewQuestion, in slug: String) {
            guard var state = interviews[slug] else { return }
            state.question = question
            state.sides = []
            if case .looks(let looks) = question.form {
                state.sides = state.photos.sides(of: looks, shown: state.shownPhotos)
                state.shownPhotos.formUnion(state.sides.joined().map(\.id))
            }
            interviews[slug] = state
        }

        // MARK: What questions compare

        /// Reads the index's photos and places the room's pairs of layouts off the main actor, while the first
        /// questions are answered. The model is offered only what is ready.
        private func prepareComparisons(_ slug: String) {
            guard let id = interviews[slug]?.id, let room = openRoom?.room, let sheet = designerSheet else { return }
            let kept = (sheet.keepsLockedPieces ? sheet.lockedItems : []) + sheet.closetItems
            let store = suggestionStore
            let cache = productCache
            let binding = thumbnailBinding
            let profileIDs = designStyles.map(\.id)
            let scripted = binding?.scripted ?? false
            let photos = Task.detached(priority: .userInitiated) { () -> InterviewPhotos in
                guard let store, binding != nil, let indexed = try? cache.products(of: store),
                    let judgments = try? store.judgments()
                else { return InterviewPhotos() }
                let registry = SourceRegistry.loadInstalled(store: store)
                let now = Date()
                return InterviewPhotos(
                    products: SuggestionSources.showable(indexed, registry: registry, now: now), judgments: judgments,
                    profileIDs: profileIDs, registry: registry, now: now,
                    hosts: SuggestionThumbnailHostLookup(
                        plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent())
                    ).hosts(of:),
                    scripted: scripted)
            }
            let layouts = Task.detached(priority: .utility) {
                await InterviewContrasts.arrangements(room: room, kept: kept, now: Date())
            }
            interviews[slug]?.preparing = Task { [weak self] in
                await withTaskCancellationHandler {
                    let read = await photos.value
                    self?.releaseProductCache()
                    if self?.interviews[slug]?.id == id { self?.interviews[slug]?.photos = read }
                    let placed = await layouts.value
                    if self?.interviews[slug]?.id == id { self?.interviews[slug]?.arrangements = placed }
                } onCancel: {
                    photos.cancel()
                    layouts.cancel()
                }
            }
        }

        /// The layouts of each side of `contrast`, for the plans on screen.
        func interviewLayouts(_ contrast: InterviewContrast, in state: InterviewState) -> [Layout] {
            state.arrangements.first { $0.contrast.id == contrast.id }?.layouts ?? []
        }

        // MARK: Using it

        /// Fills the Designer sheet with the summary as edited, and adds the lasting facts to About This Room when
        /// asked. Nothing is designed until Start. The interview is over once both are done; when the room cannot be
        /// saved it stays, and says why.
        func useInterview() async {
            guard let slug = designerSheet?.roomSlug, let state = interviews[slug], let summary = state.summary,
                !state.isSaving, interviewProblem(summary) == nil
            else { return }
            if summary.addsLasting, let lasting = RoomAbout.tidied(summary.lasting) {
                interviews[slug]?.isSaving = true
                interviews[slug]?.problem = nil
                let save = await attemptRoomAnswer(
                    isWriting: \.isWritingRoomAbout, whenRoomChanged: RoomAboutText.changedElsewhere,
                    whenUnreadable: ProjectStoreError.roomChanged.description, whenInvalid: RoomAboutText.notSaved
                ) { stored in
                    // Added to what is on disk now, so nothing another Mac wrote is lost.
                    .answer(.about(InterviewText.about(stored.about, adding: lasting)))
                }
                guard interviews[slug]?.id == state.id else { return }
                interviews[slug]?.isSaving = false
                switch save {
                case .saved: break
                case .overtaken(let words), .refused(let words), .notStarted(let words):
                    interviews[slug]?.problem = words
                    return
                }
            }
            if designerSheet?.roomSlug == slug {
                designerSheet?.brief = summary.brief
                if !summary.profileIDs.isEmpty, let styles = designerSheet?.styles {
                    designerSheet?.styles = styles.map { style in
                        var style = style
                        style.isChecked = style.profileID.map(summary.profileIDs.contains) ?? false
                        return style
                    }
                }
            } else {
                designBriefs[slug] = summary.brief
            }
            forgetInterview(slug)
        }

        /// What keeps Use This Brief off, in words.
        func interviewProblem(_ summary: InterviewState.Summary) -> String? {
            if summary.brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "The brief is empty." }
            guard summary.addsLasting, RoomAbout.tidied(summary.lasting) != nil else { return nil }
            return RoomAboutText.tooLong(
                InterviewText.about(session?.room.room.about, adding: summary.lasting)
            ).map { "With what About This Room already says: \($0)" }
        }

        /// Waits until the step asked for has come, for tests and screenshots.
        func waitForInterview() async {
            guard let slug = designerSheet?.roomSlug else { return }
            await interviews[slug]?.asking?.value
        }

        /// Waits until the photos and layouts are ready, for tests and screenshots.
        func waitForInterviewComparisons() async {
            guard let slug = designerSheet?.roomSlug else { return }
            await interviews[slug]?.preparing?.value
        }
    }
#endif
