#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The Designer sheet's interview (decision 2153): one question with its answer, or what the designer understood.
    struct InterviewView: View {
        let model: StudioModel
        let state: InterviewState

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if state.summary != nil {
                        InterviewSummaryView(model: model, state: state)
                    } else if let question = state.question {
                        InterviewQuestionView(model: model, state: state, question: question)
                            .id(state.turns.count)
                    } else if state.isAsking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(state.isFinishing ? InterviewText.summing : InterviewText.asking)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                    }
                    if let problem = state.problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } buttons: {
                buttons
            } leading: {
                Button("Close") { model.closeInterview() }
                    .keyboardShortcut(.cancelAction)
                    .help("Back to the Designer; the interview is kept until you quit")
                Button("Start Over") { model.restartInterview() }
                    .disabled(state.turns.isEmpty || state.isSaving)
            }
            .frame(width: 580)
        }

        private var header: some View {
            HStack(alignment: .firstTextBaseline) {
                Text(InterviewText.title).font(.headline)
                Spacer()
                if state.summary == nil {
                    Text(InterviewText.progress(min(state.turns.count + 1, InterviewLimits.maximumQuestions)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }

        @ViewBuilder private var buttons: some View {
            Button("Back") { model.backInInterview() }
                .disabled(state.turns.isEmpty || state.isAsking || state.isSaving)
            if let summary = state.summary {
                let problem = model.interviewProblem(summary)
                Button(InterviewText.use) { Task { await model.useInterview() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil || state.isSaving)
                    .help(problem ?? "Fill in the Designer sheet; nothing is designed until you press Start")
            } else {
                Button(InterviewText.enough) { model.finishInterview() }
                    .disabled(!model.canFinishInterview(state))
                    .help(InterviewText.enoughHelp)
                if let question = state.question {
                    Button("Skip") { model.answerInterview(skipping: true) }
                    Button("Next") { model.answerInterview() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!state.draft.answers(question))
                } else if state.problem != nil {
                    Button("Try Again") { model.retryInterview() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
    }

    /// A field of the room's interview, which reads `fallback` once the interview is gone.
    extension StudioModel {
        func interviewBinding<Value>(
            _ path: WritableKeyPath<InterviewState, Value>, in state: InterviewState
        ) -> Binding<Value> {
            Binding(
                get: { self.interviews[state.roomSlug]?[keyPath: path] ?? state[keyPath: path] },
                set: { self.interviews[state.roomSlug]?[keyPath: path] = $0 })
        }
    }

    private struct InterviewQuestionView: View {
        let model: StudioModel
        let state: InterviewState
        let question: InterviewQuestion
        @FocusState private var writes: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(question.text)
                    .font(.title3.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                switch question.form {
                case .open:
                    TextEditor(text: model.interviewBinding(\.draft.words, in: state))
                        .font(.body)
                        .frame(height: 96)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
                        .focused($writes)
                        .accessibilityLabel("Your answer")
                        .onAppear { writes = true }
                case .choice(let options, let several):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(options.indices, id: \.self) { index in
                            option(options[index], index, several: several)
                        }
                    }
                    note
                case .looks(let looks):
                    sides { looksSide(looks, $0) }
                    note
                case .layouts(let contrast):
                    sides { layoutSide(contrast, $0) }
                    note
                }
            }
        }

        private var note: some View {
            TextField(InterviewText.note, text: model.interviewBinding(\.draft.words, in: state))
                .textFieldStyle(.roundedBorder)
        }

        private func isChosen(_ index: Int) -> Bool { state.draft.chosen.contains(index) }

        private func choose(_ index: Int) {
            var draft = state.draft
            draft.neither = false
            if draft.chosen.contains(index) {
                draft.chosen.removeAll { $0 == index }
            } else {
                draft.chosen = question.takesSeveral ? (draft.chosen + [index]).sorted() : [index]
            }
            model.interviews[state.roomSlug]?.draft = draft
        }

        private func option(_ text: String, _ index: Int, several: Bool) -> some View {
            let symbol = several ? ("checkmark.square.fill", "square") : ("largecircle.fill.circle", "circle")
            return Button {
                choose(index)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: isChosen(index) ? symbol.0 : symbol.1)
                        .foregroundStyle(isChosen(index) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    Text(text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isChosen(index) ? .isSelected : [])
        }

        // MARK: Comparisons

        private func sides<Side: View>(@ViewBuilder _ content: @escaping (Int) -> Side) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<question.sideCount, id: \.self) { index in
                        Button {
                            choose(index)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(InterviewText.side(index)).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Image(systemName: isChosen(index) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(
                                            isChosen(index) ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                                }
                                content(index)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .background(
                                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8).strokeBorder(
                                    isChosen(index) ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                    lineWidth: isChosen(index) ? 2 : 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isChosen(index) ? .isSelected : [])
                    }
                }
                HStack {
                    Text(InterviewText.pickBoth).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Toggle(
                        question.sideCount > 2 ? InterviewText.noneOfThese : InterviewText.neither,
                        isOn: Binding(
                            get: { state.draft.neither },
                            set: { neither in
                                model.interviews[state.roomSlug]?.draft.neither = neither
                                if neither { model.interviews[state.roomSlug]?.draft.chosen = [] }
                            }))
                }
            }
        }

        @ViewBuilder private func looksSide(_ looks: InterviewLooks, _ index: Int) -> some View {
            let photos = state.sides.indices.contains(index) ? state.sides[index] : []
            let credits = photos.flatMap(\.credits).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            if photos.isEmpty {
                Text(InterviewText.noPhotos).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(photos) { InterviewPhotoView(cache: model.interviewThumbnails, photo: $0) }
            if let profile = model.designStyles.first(where: { $0.id == looks.profileIDs[index] }) {
                HStack(spacing: 4) {
                    ForEach(profile.palette.prefix(6), id: \.hex) { color in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(swatch(color))
                            .frame(height: 16)
                            .overlay(
                                RoundedRectangle(cornerRadius: 3).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                            )
                            .help(color.name)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Colors: \(profile.palette.prefix(6).map(\.name).joined(separator: ", "))")
            }
            if !credits.isEmpty {
                Text(credits.joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func swatch(_ color: NamedColor) -> Color {
            StudioColors.color(PlanTheme.Color(hex: Int(color.hex.dropFirst(), radix: 16) ?? 0x80_8080))
        }

        @ViewBuilder private func layoutSide(_ contrast: InterviewContrast, _ index: Int) -> some View {
            let layouts = model.interviewLayouts(contrast, in: state)
            if layouts.indices.contains(index), let room = model.openRoom, room.slug == state.roomSlug {
                InterviewPlan(
                    room: room.room.room, layout: layouts[index], pieceNames: model.pieceDrawing.names
                )
                .frame(height: 210)
            }
            Text(InterviewText.sentence(contrast.sides[index]))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One side's plan, drawn as the strip's thumbnails are, with its pieces labeled.
    private struct InterviewPlan: View {
        let room: Room
        let layout: AtelierCore.Layout
        let pieceNames: [String: String]
        @State private var scene: PlanScene?

        /// Each piece without a product of its own stands for its kind, so its label reads "Sofa", not `sofa-1`. Only
        /// the drawing's copy.
        private var named: AtelierCore.Layout {
            var layout = layout
            for index in layout.items.indices where layout.items[index].pieceID == nil {
                layout.items[index].pieceID = Self.kindID(layout.items[index].kind)
            }
            return layout
        }

        private var options: PlanOptions {
            var options = StudioModel.thumbnailOptions
            options.pieceNames = pieceNames
            for kind in FurnitureKind.allCases { options.pieceNames[Self.kindID(kind)] = ItemFactory.words(kind) }
            return options
        }

        private static func kindID(_ kind: FurnitureKind) -> String { "interview-\(kind.rawValue)" }

        var body: some View {
            Group {
                if let scene { PlanCanvas(scene: scene, detail: .text) } else { Color.clear }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
            .onChange(of: layout, initial: true) {
                scene = PlanSceneBuilder.build(room: room, layout: named, report: nil, options: options)
            }
        }
    }

    private struct InterviewPhotoView: View {
        let cache: SuggestionThumbnailCache
        let photo: InterviewPhoto

        var body: some View {
            let slot = cache.slot(for: photo.request)
            ZStack {
                // Stores shoot on white, in either appearance.
                RoundedRectangle(cornerRadius: 6).fill(slot.image == nil ? Color.primary.opacity(0.05) : .white)
                if let image = slot.image {
                    Image(decorative: image, scale: 1).resizable().interpolation(.high)
                        .aspectRatio(contentMode: .fit).padding(4)
                } else if slot.hasFailed {
                    Image(systemName: "photo").foregroundStyle(.tertiary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 104)
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel("Photo of \(photo.name)")
            .onAppear { cache.want(photo.request) }
            .onDisappear { cache.release(photo.request) }
        }
    }

    /// What the designer understood, every part of it editable.
    private struct InterviewSummaryView: View {
        let model: StudioModel
        let state: InterviewState

        var body: some View {
            if let summary = state.summary {
                VStack(alignment: .leading, spacing: 14) {
                    Text(InterviewText.summaryCaption).font(.callout).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeading("Brief")
                        editor("Brief", \.brief, height: 110)
                    }
                    if !summary.lasting.isEmpty || summary.addsLasting {
                        VStack(alignment: .leading, spacing: 4) {
                            Toggle(InterviewText.addLasting, isOn: binding(\.addsLasting))
                            editor(InterviewText.addLasting, \.lasting, height: 64).disabled(!summary.addsLasting)
                            Text(InterviewText.lastingCaption).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeading("Styles")
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3),
                            alignment: .leading, spacing: 4
                        ) {
                            ForEach(model.designStyles, id: \.id) { profile in
                                Toggle(profile.title, isOn: style(profile.id))
                            }
                        }
                    }
                    if let problem = model.interviewProblem(summary) {
                        Text(problem).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(state.isSaving)
            }
        }

        private func binding<Value>(_ path: WritableKeyPath<InterviewState.Summary, Value>) -> Binding<Value> {
            Binding(
                get: {
                    (model.interviews[state.roomSlug]?.summary ?? state.summary)![keyPath: path]
                },
                set: { model.interviews[state.roomSlug]?.summary?[keyPath: path] = $0 })
        }

        private func editor(
            _ label: String, _ path: WritableKeyPath<InterviewState.Summary, String>, height: CGFloat
        ) -> some View {
            TextEditor(text: binding(path))
                .font(.body)
                .frame(height: height)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
                .accessibilityLabel(label)
        }

        private func style(_ id: String) -> Binding<Bool> {
            let chosen = binding(\.profileIDs)
            return Binding(
                get: { chosen.wrappedValue.contains(id) },
                set: { isOn in
                    chosen.wrappedValue.removeAll { $0 == id }
                    if isOn { chosen.wrappedValue.append(id) }
                })
        }
    }
#endif
