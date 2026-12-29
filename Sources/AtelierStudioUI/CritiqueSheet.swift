#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The Critique sheet: the room's layouts to choose from, two to six and each valid, the brief, the model, the
    /// rounds and the most calls it may make (decision 376).
    struct CritiqueSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        @AppStorage("pieceExtractionModel") private var rememberedModel = ""

        var body: some View {
            if let sheet = model.critiqueSheet {
                content(sheet)
            }
        }

        private func content(_ sheet: CritiqueSheetState) -> some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Critique Layouts").font(.headline)
                    VStack(alignment: .leading, spacing: 4) {
                        heading("Layouts")
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(sheet.candidates.indices, id: \.self) { index in
                                    candidateRow(sheet.candidates[index], index: index)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 200)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        heading("Brief")
                        TextEditor(text: binding(\.brief, in: sheet))
                            .font(.body)
                            .frame(height: 60)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.quaternary))
                    }
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            Text("Model").foregroundStyle(.secondary)
                            Picker("Model", selection: binding(\.modelName, in: sheet)) {
                                ForEach(model.modelChoices) { Text(modelLabel($0)).tag($0.name) }
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            Text("Rounds").foregroundStyle(.secondary)
                            Stepper(
                                "\(sheet.rounds)", value: binding(\.rounds, in: sheet), in: 1...CritiqueLoopLimit.rounds
                            )
                        }
                    }
                    Toggle("Show the critic each plan", isOn: binding(\.attachPlanImages, in: sheet))
                    Toggle(DesignerText.considerAppearance, isOn: binding(\.considerAppearance, in: sheet))
                        .help(DesignerText.considerHelp(suggesting: false))
                    Text("At most \(sheet.mostCalls) model calls").font(.callout)
                    Divider()
                    ModelCallsView(tally: model.callTally)
                }
            } buttons: {
                Button("Cancel", role: .cancel) { model.dismissCritique() }
                    .keyboardShortcut(.cancelAction)
                let missing = sheet.missing(tally: model.callTally)
                Button("Start") {
                    rememberedModel = sheet.modelName
                    Task { await model.startCritique() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(missing != nil)
                .help(missing ?? "Start the critique")
            }
            .frame(width: 500)
            .onAppear {
                if model.modelChoices.contains(where: { $0.name == rememberedModel }) {
                    model.critiqueSheet?.modelName = rememberedModel
                }
            }
        }

        private func candidateRow(_ candidate: CritiqueSheetState.Candidate, index: Int) -> some View {
            HStack {
                Toggle(model.layoutName(candidate.variant), isOn: checkBinding(index))
                    .disabled(!candidate.isValid)
                Spacer()
                if let profile = candidate.profileID {
                    Text(model.styleTitle(profile)).font(.caption).foregroundStyle(.secondary)
                }
                Text(InspectorText.score(candidate.score)).font(.caption.monospacedDigit())
                if !candidate.isValid {
                    Text("Repair it first").font(.caption).foregroundStyle(colors.hard)
                }
            }
        }

        private func heading(_ text: String) -> some View {
            SectionHeading(text)
        }

        /// A field of the sheet's state; once the state is gone (Start or Cancel, while the sheet is still being torn
        /// down) it reads the value `sheet` held when the view was drawn, rather than trapping.
        func binding<Value>(_ path: WritableKeyPath<CritiqueSheetState, Value>, in sheet: CritiqueSheetState)
            -> Binding<Value>
        {
            Binding(
                get: { model.critiqueSheet?[keyPath: path] ?? sheet[keyPath: path] },
                set: { model.critiqueSheet?[keyPath: path] = $0 })
        }

        private func checkBinding(_ index: Int) -> Binding<Bool> {
            Binding(
                get: { model.critiqueSheet?.candidates[index].isChecked ?? false },
                set: { model.critiqueSheet?.candidates[index].isChecked = $0 })
        }
    }

    /// `CritiqueLoop.roundLimit`, which the views cannot import, since they link no model (decision 310);
    /// `CritiqueRoundLimitTests` in `AtelierStudioModelsTests`, which links both, holds the two equal.
    enum CritiqueLoopLimit {
        static let rounds = 3
    }

    /// A critique's result: the choice first, then every round's reviews with Core's numbers, each rationale set apart
    /// as the critic's own words (decision 375).
    struct CritiqueResultSheet: View {
        let model: StudioModel
        let summary: CritiqueSummary
        let savedVariant: String?
        /// The room whose layouts were critiqued.
        let roomSlug: String

        /// What the window calls a layout of that room (decision 1998).
        private func name(_ variant: String) -> String { model.layoutName(variant, inRoom: roomSlug) }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("Critique").font(.headline)
                choice
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(summary.rounds, id: \.number) { round in
                            VStack(alignment: .leading, spacing: 8) {
                                SectionHeading("ROUND \(round.number)")
                                ForEach(round.reviews.indices, id: \.self) { index in
                                    ReviewView(review: round.reviews[index], name: name)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 360)
                Text(CritiqueText.footnote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    if let savedVariant {
                        Button("Open") {
                            model.showsCritiqueResult = false
                            model.selectVariant(savedVariant)
                        }
                    }
                    Button("Done") { model.showsCritiqueResult = false }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 540)
        }

        @ViewBuilder
        private var choice: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(CritiqueText.choice(summary, saved: savedVariant, name: name)).font(.callout.weight(.semibold))
                if let rationale = summary.rationale {
                    CriticsWords(text: rationale)
                }
            }
        }
    }

    /// One review: the candidate, Keep or Revise, the revisions applied and refused, and the plain score before and
    /// after, all Core's; then the critic's words.
    private struct ReviewView: View {
        @Environment(\.studioColors) private var colors
        let review: CritiqueSummary.Review
        let name: (String) -> String

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                Text(CritiqueText.reviewLine(review, name: name)).font(.callout)
                ForEach(review.refused.indices, id: \.self) { index in
                    Text("Refused: \(review.refused[index])")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(CritiqueText.notApplied(review), id: \.self) { line in
                    Text(verbatim: line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let failure = review.failure {
                    Text(CritiqueText.failureLine(failure))
                        .font(.caption)
                        .foregroundStyle(colors.hard)
                    // The failure's message can quote the critic's answer, so it is set apart too (decision 386).
                    if !failure.message.isEmpty {
                        CriticsWords(label: CritiqueText.callsMessageLabel, text: failure.message)
                    }
                }
                if !review.rationale.isEmpty {
                    CriticsWords(text: review.rationale)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// A rationale under "The critic's words", in a secondary style.
    struct CriticsWords: View {
        var label = CritiqueText.criticsWordsLabel
        let text: String

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(text)
                    .font(.callout.italic())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The critique result's words, every number Core's (decision 375). `name` gives what the window calls a layout, which
    /// may have been renamed (decision 1998).
    enum CritiqueText {
        static let criticsWordsLabel = "The critic's words"
        /// The label of a failed review's message, which can quote the critic's answer.
        static let callsMessageLabel = "The call's message"

        /// "Failed: unusable answer": the failure's kind alone, Core's; its message is shown apart (decision 386).
        static func failureLine(_ failure: DesignFailure) -> String {
            "Failed: \(failure.summary)"
        }
        static let footnote = "The critic's words are its own; any figure in them was not measured."

        /// "Chose style-japandi, saved as style-japandi-critic-20261205-1432", or "Chose nothing: <why>".
        static func choice(_ summary: CritiqueSummary, saved: String?, name: (String) -> String) -> String {
            guard let chosen = summary.chosen else {
                return "Chose nothing: \(summary.refusal ?? summary.stopped ?? "no reason was given.")"
            }
            guard let saved else { return "Chose \(name(chosen)); it could not be saved." }
            return "Chose \(name(chosen)), saved as \(name(saved))"
        }

        /// "good · Keep · score 0.80", or "no-lamps · Revise · 1 of 2 applied · score 0.70 → 0.72, kept".
        static func reviewLine(_ review: CritiqueSummary.Review, name: (String) -> String) -> String {
            var parts = [name(review.candidate), review.keep ? "Keep" : "Revise"]
            if review.proposed > 0 { parts.append("\(review.applied) of \(review.proposed) applied") }
            var score = "score \(InspectorText.score(review.plainScoreBefore))"
            if let after = review.plainScoreAfter {
                score += " → \(InspectorText.score(after)), \(review.revisionKept ? "kept" : "not kept")"
            }
            parts.append(score)
            return parts.joined(separator: " · ")
        }

        /// "Not applied: Revision 0: the kind is 'bed', and nowhere takes one…", one for each revision that made no
        /// operation.
        static func notApplied(_ review: CritiqueSummary.Review) -> [String] {
            (review.notApplied ?? []).map { "Not applied: \($0)" }
        }

        /// Every line the result sheet shows outside the critic's words, for the test that no model number is shown.
        static func coreLines(_ summary: CritiqueSummary, saved: String?, name: (String) -> String) -> [String] {
            var lines = [choice(summary, saved: saved, name: name), footnote]
            for round in summary.rounds {
                lines.append("ROUND \(round.number)")
                for review in round.reviews {
                    lines.append(reviewLine(review, name: name))
                    lines += review.refused.map { "Refused: \($0)" }
                    lines += notApplied(review)
                    if let failure = review.failure { lines.append(failureLine(failure)) }
                }
            }
            return lines
        }
    }
#endif
