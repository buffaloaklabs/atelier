#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The words the pane and the inspector's Proposal section show beside Core's own.
    enum ConversationPaneText {
        /// Under a proposal that adds a plain item (decision 1890).
        static func findProducts(isKept: Bool) -> String { isKept ? "Find Products…" : "Keep and Find Products…" }
        static let findProductsHelp = "List real products from your stores' catalogs that fit in its place"

        /// The first hard failure of a proposal that fails one, "Invalid: …"; `nil` for a valid one and for an import,
        /// which changes nothing.
        static func invalid(_ proposal: EditProposal) -> String? {
            isImport(proposal) ? nil : InspectorText.invalidBanner(proposal.report)
        }

        static func isImport(_ proposal: EditProposal) -> Bool {
            if case .importSuggestion = proposal.action { true } else { false }
        }

        /// "0.81 → 0.85", or what an import changes.
        static func score(_ proposal: EditProposal) -> String {
            isImport(proposal)
                ? "Changes nothing until the piece is saved and used."
                : InspectorText.score(proposal.delta, current: proposal.report)
        }

        /// Where a proposal stands, when there is something to say.
        static func state(_ state: StudioModel.ProposalState) -> String? {
            switch state {
            case .open: nil
            case .stale: ConversationText.outOfDate
            case .elsewhere(let layout): "For \(layout). Open it to show or keep this."
            case .kept: "Kept."
            case .undone: "Kept, then undone."
            case .discarded: "Discarded."
            case .importing(let words): words
            case .layoutDeleted: ConversationText.layoutDeleted
            }
        }

        /// The findings a proposal changes, for the inspector.
        static func changedFindings(_ proposal: EditProposal) -> [InspectorText.FindingLine] {
            InspectorText.grouped(proposal.delta.findings.filter { $0.change != .unchanged })
        }
    }

    /// The designer conversation under the canvas (decision 1214): the transcript, scrolling, over a one-line field.
    /// Words a model wrote are drawn as plain text, never as Markdown.
    struct ConversationPane: View {
        @Bindable var model: StudioModel
        let maximumTranscriptHeight: CGFloat
        @Environment(\.studioColors) private var colors
        @FocusState private var fieldHasFocus: Bool
        @State private var transcriptHeight: CGFloat = 0

        var body: some View {
            VStack(spacing: 0) {
                if hasTranscript, model.showsTranscript {
                    ScrollView {
                        transcript
                            .padding(10)
                            .onGeometryChange(for: CGFloat.self) {
                                $0.size.height
                            } action: {
                                transcriptHeight = $0
                            }
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: min(transcriptHeight, maximumTranscriptHeight))
                    Rectangle().fill(colors.border).frame(height: 1)
                }
                field
            }
            .background(colors.inspector)
        }

        private var hasTranscript: Bool { !model.conversation.turns.isEmpty || model.askingWords != nil }

        private var transcript: some View {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(model.conversation.turns) { turn in
                    TurnView(model: model, turn: turn)
                }
                if let words = model.askingWords {
                    VStack(alignment: .leading, spacing: 6) {
                        RequestWords(words: words)
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Reading the request…")
                                .font(.callout)
                                .foregroundStyle(colors.secondaryText)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var field: some View {
            VStack(alignment: .leading, spacing: 4) {
                fieldRow
                if let problem = model.requestProblem {
                    Text(verbatim: problem)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            // While the field has focus, Undo, Redo and Delete go to its text (decision 670).
            .onChange(of: fieldHasFocus) { model.requestFieldHasFocus = fieldHasFocus }
            // A field turned off gives up the focus, so the keys reach the plan.
            .onChange(of: model.canAsk) { if !model.canAsk { fieldHasFocus = false } }
            .onChange(of: model.requestFocusCount) { fieldHasFocus = true }
            .onDisappear { model.requestFieldHasFocus = false }
        }

        private var transcriptToggle: some View {
            let label = model.showsTranscript ? "Hide Conversation" : "Show Conversation"
            return Button {
                model.showsTranscript.toggle()
            } label: {
                Image(systemName: model.showsTranscript ? "chevron.down" : "chevron.up")
            }
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
        }

        private var fieldRow: some View {
            HStack(spacing: 8) {
                if hasTranscript { transcriptToggle }
                TextField("Ask for a change, such as: move the sofa toward the window", text: $model.requestDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldHasFocus)
                    .onSubmit { model.sendRequest() }
                    .onExitCommand { fieldHasFocus = false }
                    .disabled(!model.canAsk)
                    .help(
                        model.askBlock
                            ?? "Each request is read by a model, and nothing changes until you keep a proposal"
                    )
                    .accessibilityLabel("Request to the designer")
                if model.conversation.isBusy {
                    Button("Cancel") { model.cancelAsking() }
                        .accessibilityLabel("Cancel the request")
                } else {
                    Button("Send") { model.sendRequest() }
                        .disabled(!model.canSendRequest)
                        .accessibilityLabel("Send the request")
                }
            }
        }
    }

    /// The owner's words.
    private struct RequestWords: View {
        let words: String
        @Environment(\.studioColors) private var colors

        var body: some View {
            Text(verbatim: words)
                .font(.callout.weight(.semibold))
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("You asked: \(words)")
        }
    }

    /// One request and its answer.
    private struct TurnView: View {
        let model: StudioModel
        let turn: ConversationTurn
        @Environment(\.studioColors) private var colors
        @Environment(\.openSettings) private var openSettings

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                RequestWords(words: turn.words)
                switch turn.answer {
                case .proposals(let proposals):
                    ForEach(proposals) { ProposalCard(model: model, proposal: $0) }
                case .question(let words), .refusal(let words), .failed(let words):
                    Text(verbatim: words)
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if turn.offersModelChoice {
                    Button("Choose a Model…") { openSettings() }
                        .controlSize(.small)
                        .help("Open Settings, where Designer conversation holds the model")
                        .accessibilityLabel("Choose a model for the designer in Settings")
                }
            }
        }
    }

    /// One proposal: what it does, Core's notes, its score and the buttons that show, keep or discard it.
    private struct ProposalCard: View {
        let model: StudioModel
        let proposal: EditProposal
        @Environment(\.studioColors) private var colors

        var body: some View {
            let state = model.proposalState(proposal)
            Card {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: proposal.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(colors.text)
                        ProposalFacts(model: model, proposal: proposal)
                        if let words = ConversationPaneText.state(state) {
                            Text(verbatim: words)
                                .font(.callout)
                                .foregroundStyle(state == .stale ? colors.soft : colors.secondaryText)
                        }
                        if model.canFindProducts(for: proposal) {
                            // A plain item is only a kind and a size: this is where it becomes something to buy.
                            Button(ConversationPaneText.findProducts(isKept: state == .kept)) {
                                Task { await model.findProducts(for: proposal) }
                            }
                            .controlSize(.small)
                            .help(ConversationPaneText.findProductsHelp)
                            .padding(.top, 2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if hasButtons(state) { buttons(state) }
                }
            }
        }

        /// Whether the card still has buttons: it was neither kept, discarded nor imported, and its layout stands.
        private func hasButtons(_ state: StudioModel.ProposalState) -> Bool {
            switch state {
            case .open, .stale, .elsewhere: true
            case .kept, .undone, .discarded, .importing, .layoutDeleted: false
            }
        }

        private func buttons(_ state: StudioModel.ProposalState) -> some View {
            let isImport = ConversationPaneText.isImport(proposal)
            let isShown = model.shownProposal?.id == proposal.id
            return HStack(spacing: 6) {
                Button(isShown ? "Hide" : "Show") {
                    if isShown { model.hide(proposal) } else { model.show(proposal) }
                }
                .disabled(!isShown && state != .open)
                .help(isShown ? "Put the reference layout back" : "Draw it beside the layout")
                .accessibilityLabel(isShown ? "Hide: \(proposal.title)" : "Show: \(proposal.title)")
                Button(isImport ? "Import…" : "Keep") { Task { await model.keep(proposal) } }
                    .disabled(!model.canKeep(proposal))
                    .help(
                        isImport
                            ? "Import the product as a piece, to use on the item" : "Apply it as one step you can undo"
                    )
                    .accessibilityLabel(isImport ? proposal.title : "Keep: \(proposal.title)")
                Button("Discard") { model.discard(proposal) }
                    .help("Put it aside")
                    .accessibilityLabel("Discard: \(proposal.title)")
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    /// A proposal's score, an import's price, size and credit, its first hard failure and Core's notes, on its
    /// card and in the inspector.
    struct ProposalFacts: View {
        let model: StudioModel
        let proposal: EditProposal
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: ConversationPaneText.score(proposal))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(colors.secondaryText)
                if let facts = model.importFacts(of: proposal) {
                    Text(verbatim: "\(facts.price) · \(facts.size)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(colors.text)
                    if !facts.credits.isEmpty {
                        Text(verbatim: facts.credits.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                    }
                }
                if let invalid = ConversationPaneText.invalid(proposal) {
                    Text(verbatim: invalid)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(colors.hard)
                }
                ForEach(proposal.notes.indices, id: \.self) { index in
                    Text(verbatim: proposal.notes[index])
                        .font(.system(size: 12))
                        .foregroundStyle(colors.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The inspector's Proposal section, while one is shown beside the layout: its score before and after, and each
    /// finding it changes.
    struct ProposalSection: View {
        let model: StudioModel
        let proposal: EditProposal
        @Environment(\.studioColors) private var colors

        var body: some View {
            let lines = ConversationPaneText.changedFindings(proposal)
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("Proposal")
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: model.itemNames.naming(proposal.title))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                        ProposalFacts(model: model, proposal: proposal)
                        if let words = ConversationPaneText.state(model.proposalState(proposal)) {
                            Text(verbatim: words)
                                .font(.callout)
                                .foregroundStyle(colors.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if lines.isEmpty, !ConversationPaneText.isImport(proposal) {
                            Text("No finding changes.")
                                .font(.callout)
                                .foregroundStyle(colors.secondaryText)
                        }
                        ForEach(lines.indices, id: \.self) { index in
                            // The proposal's finding, not the session's, so nothing is offered to ignore (decision 1404).
                            FindingRow(model: nil, change: lines[index].change, namesRule: lines[index].namesRule)
                        }
                    }
                }
            }
        }
    }
#endif
