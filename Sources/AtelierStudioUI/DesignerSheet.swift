#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The Designer sheet: a brief, the styles to try, a model with its billing, the method, the locked pieces to keep,
    /// and the model calls the run will make against what is left of the launch's (decision 376).
    struct DesignerSheet: View {
        @Bindable var model: StudioModel
        @AppStorage("pieceExtractionModel") private var rememberedModel = ""

        var body: some View {
            if let sheet = model.designerSheet {
                if sheet.showsInterview, let interview = model.interviews[sheet.roomSlug] {
                    InterviewView(model: model, state: interview)
                } else {
                    content(sheet)
                }
            }
        }

        private func content(_ sheet: DesignerSheetState) -> some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Designer").font(.headline)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            label("Brief")
                            Spacer()
                            // Questions in place of a blank box (decision 2153).
                            if model.interviewer != nil {
                                let missing = model.interviewBlock
                                Button(
                                    model.interviews[sheet.roomSlug] == nil
                                        ? InterviewText.button : InterviewText.resume
                                ) { model.openInterview() }
                                .controlSize(.small)
                                .disabled(missing != nil)
                                .help(missing ?? InterviewText.buttonHelp)
                            }
                        }
                        TextEditor(text: binding(\.brief, in: sheet))
                            .font(.body)
                            .frame(height: 72)
                            .overlay(alignment: .topLeading) {
                                // An example while the brief is empty (decision 704).
                                if sheet.brief.isEmpty {
                                    Text(DesignerText.briefPlaceholder)
                                        .font(.body)
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 5)
                                        .allowsHitTesting(false)
                                        .accessibilityHidden(true)
                                }
                            }
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
                            .accessibilityLabel("Brief")
                            .accessibilityHint(DesignerText.briefPlaceholder)
                        Text(DesignerText.briefCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        label("Styles")
                        // Two columns, so sixteen styles and No style keep the sheet short (decision 851).
                        LazyVGrid(columns: Self.styleColumns, alignment: .leading, spacing: 4) {
                            ForEach(sheet.styles.indices, id: \.self) { index in
                                let style = sheet.styles[index]
                                Toggle(isOn: styleBinding(index)) {
                                    HStack(spacing: 5) {
                                        Text(style.title)
                                        // The style the placed pieces are closest to, one click away (decision 1066).
                                        if style.profileID != nil, style.profileID == model.closestStyleID {
                                            PiecesStyleBadge(text: PieceStyleText.designerTag)
                                                .help(model.piecesStyleLine ?? "")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            Text("Model").foregroundStyle(.secondary)
                            Picker("Model", selection: binding(\.modelName, in: sheet)) {
                                ForEach(model.modelChoices) { choice in
                                    Text(modelLabel(choice)).tag(choice.name)
                                }
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            Text("Method").foregroundStyle(.secondary)
                            Picker("Method", selection: binding(\.path, in: sheet)) {
                                Text("Solver places a design intent").tag(DesignPath.intent)
                                Text("Model places every item").tag(DesignPath.direct)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                        }
                    }
                    if !sheet.lockedItems.isEmpty {
                        Toggle(
                            DesignerText.keepLine(
                                count: sheet.lockedItems.count - sheet.supportCount, layout: sheet.layoutName,
                                withSupports: sheet.supportCount > 0),
                            isOn: binding(\.keepsLockedPieces, in: sheet))
                    }
                    Toggle("Show the model the plan", isOn: binding(\.attachPlanImage, in: sheet))
                    Toggle("Suggest window coverings", isOn: binding(\.suggestCoverings, in: sheet))
                    Toggle(DesignerText.considerAppearance, isOn: binding(\.sendsAppearance, in: sheet))
                        .disabled(sheet.suggestFinishes)
                        .help(DesignerText.considerHelp(suggesting: sheet.suggestFinishes))
                    Toggle(DesignerText.suggestFinishes, isOn: binding(\.suggestFinishes, in: sheet))
                    Text(sheet.callCountLine).font(.callout)
                    Divider()
                    ModelCallsView(tally: model.callTally)
                }
            } buttons: {
                Button("Cancel", role: .cancel) { model.dismissDesigner() }
                    .keyboardShortcut(.cancelAction)
                let missing = sheet.missing(tally: model.callTally, openRoom: model.openRoom?.slug)
                Button("Start") {
                    rememberedModel = sheet.modelName
                    Task { await model.startDesign() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(missing != nil)
                .help(missing ?? "Start one model call per style")
            }
            .frame(width: 500)
            .onAppear {
                if model.modelChoices.contains(where: { $0.name == rememberedModel }) {
                    model.designerSheet?.modelName = rememberedModel
                }
            }
        }

        /// The styles' columns: two of equal width, each style's toggle at its leading edge.
        private static let styleColumns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: 2)

        private func label(_ text: String) -> some View {
            SectionHeading(text)
        }

        /// A field of the sheet's state; once the state is gone (Start or Cancel, while the sheet is still being torn
        /// down) it reads the value `sheet` held when the view was drawn, rather than trapping.
        func binding<Value>(_ path: WritableKeyPath<DesignerSheetState, Value>, in sheet: DesignerSheetState)
            -> Binding<Value>
        {
            Binding(
                get: { model.designerSheet?[keyPath: path] ?? sheet[keyPath: path] },
                set: { model.designerSheet?[keyPath: path] = $0 })
        }

        private func styleBinding(_ index: Int) -> Binding<Bool> {
            Binding(
                get: { model.designerSheet?.styles[index].isChecked ?? false },
                set: { model.designerSheet?.styles[index].isChecked = $0 })
        }
    }

    /// The Designer's and the run cards' words.
    enum DesignerText {
        /// The brief's example while it is empty, in the voice of the eval cases' briefs (decision 704).
        static let briefPlaceholder =
            "Say what the room is for and what matters to you — e.g. “Movie nights for four, a reading chair by the "
            + "window, and keep the piano where it is.”"

        /// The line under the brief.
        static let briefCaption = "Write the brief in plain words; the styles below steer the look."

        /// The box on both sheets that puts the room's appearance in the prompts, and the Designer sheet's that asks for
        /// finishes (decision 1272).
        static let considerAppearance = "Consider the room's finishes and coverings"
        static let suggestFinishes = "Suggest wall and floor colors"
        /// Why the first is checked and cannot be changed while the second is on.
        static let suggestNeedsAppearance = "Suggesting colors always considers what the room has."

        /// The first's help: what it covers that its label does not name (decision 1379), after why it cannot be changed
        /// while the second is on.
        static func considerHelp(suggesting: Bool) -> String {
            (suggesting ? "\(suggestNeedsAppearance) " : "") + "Includes the finishes of cabinets and other built-ins."
        }

        /// "Keep the 1 locked piece of good", or "Keep the 2 locked pieces of good, and what they stand on" when an
        /// unlocked piece is kept for a locked one on it (decision 1996).
        static func keepLine(count: Int, layout: String, withSupports: Bool = false) -> String {
            "Keep the \(count) locked piece\(count == 1 ? "" : "s") of \(layout)"
                + (withSupports ? ", and what \(count == 1 ? "it stands" : "they stand") on" : "")
        }

        /// A card's stage in words: "Asking <model> · 0:42", "Placing with the solver", "Saved · INVALID", ….
        static let showReview = "Show Review"
        static let showReviewHelp = "What the critic said of each layout, what it changed and why it chose"

        static func stage(_ stage: DesignRunState.Stage, model: String, now: Date) -> String {
            switch stage {
            case .queued: "Waiting"
            case .calling(let since):
                "Asking \(ModelNameText.readable(model)) · \(elapsed(now.timeIntervalSince(since)))"
            case .solving: "Placing with the solver"
            case .repairing: "Repairing"
            case .saved(let isValid, _): isValid ? "Saved" : "Saved · INVALID"
            case .failed(let failure): "Failed: \(failure.summary)"
            case .refused(let words): "Not made: \(words)"
            case .canceled: "Stopped"
            case .critic(let call, let atMost):
                call == 0 ? "Critic · starting" : "Critic · call \(call) of at most \(atMost)"
            case .chose(let variant): "Chose \(variant)"
            case .choseNothing(let why): "Chose nothing: \(why)"
            }
        }

        /// The card's tooltip: the stage, and after a failure its whole reason, which the card has no room for.
        static func help(_ stage: DesignRunState.Stage, model: String, now: Date) -> String {
            let words = self.stage(stage, model: model, now: now)
            guard case .failed(let failure) = stage else { return words }
            return ["\(words).", failure.message, failure.remedy].compactMap { $0 }.joined(separator: " ")
        }

        /// "0:42", "12:05".
        static func elapsed(_ seconds: TimeInterval) -> String {
            let whole = max(0, Int(seconds))
            return "\(whole / 60):" + String(format: "%02d", whole % 60)
        }
    }
#endif
