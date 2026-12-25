#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// Judge Styles of All Pieces…'s words (decision 1396).
    enum JudgeAllStylesText {
        static let command = "Judge Styles of All Pieces…"

        /// "Judge the styles of 34 pieces?", or that none needs judging.
        static func title(_ question: JudgeAllStylesQuestion) -> String {
            switch question.pieceIDs.count {
            case 0: "No piece's style needs judging."
            case 1: "Judge the style of 1 piece?"
            case let count: "Judge the styles of \(count) pieces?"
            }
        }

        /// What the question says under its title: the model, the calls, and what is skipped and left alone.
        static func message(_ question: JudgeAllStylesQuestion, modelName: String?) -> String {
            var sentences: [String] = []
            if !question.pieceIDs.isEmpty {
                // Never a sentence that starts with a model's name, which may be lowercase, as `stand-in` is.
                let model = modelName.map(ModelNameText.readable) ?? "the model you choose"
                sentences.append(
                    "Drawing Room asks \(model) to judge each from its photo, or from a picture of its model: one call "
                        + "each, counted in the ledger.")
            }
            switch question.noSource.count {
            case 0: break
            case 1: sentences.append("1 piece has no photo or model, and is skipped.")
            case let count: sentences.append("\(count) pieces have no photo or model, and are skipped.")
            }
            var leftAlone: [String] = []
            if question.ownersChoice > 0 {
                leftAlone.append(pieces(question.ownersChoice) + " whose style you chose")
            }
            if question.alreadyJudged > 0 {
                leftAlone.append(pieces(question.alreadyJudged) + " already judged")
            }
            if !leftAlone.isEmpty {
                let one = question.ownersChoice + question.alreadyJudged == 1
                sentences.append(leftAlone.joined(separator: " and ") + (one ? " is" : " are") + " left alone.")
            }
            return sentences.joined(separator: " ")
        }

        /// "Judging styles: 12 of 34…"
        static func progress(_ run: JudgeAllStylesRun) -> String {
            "Judging styles: \(max(run.position, 1)) of \(run.total)…"
        }

        /// The summary when a run ends: its first line says how it ended, then the failures in the piece sheet's
        /// words, then the pieces skipped.
        static func summary(_ run: JudgeAllStylesRun, names: [String: String]) -> [String] {
            let judged = "\(run.judged.count) of \(run.total)"
            var lines: [String] = []
            switch run.end {
            case .complete, nil: lines.append("Styles judged: \(judged).")
            case .stopped: lines.append("Stopped: judged \(judged), and the readings made are kept.")
            case .usageLimit:
                lines.append(
                    "The judge's model reached its usage limit: judged \(judged), and the readings made are kept.")
            case .refused(let reason): lines.append("\(reason) Judged \(judged), and the readings made are kept.")
            case .catalogUnreadable:
                lines.append("The catalog could not be read or written: judged \(judged).")
            }
            if !run.failures.isEmpty {
                lines.append("\(run.failures.count) failed:")
                for failure in run.failures {
                    lines.append("\(names[failure.pieceID] ?? failure.pieceID): \(failure.words)")
                }
            }
            if !run.skipped.isEmpty {
                lines.append("\(run.skipped.count) skipped, with no photo or model.")
            }
            if !run.passedOver.isEmpty {
                lines.append("\(run.passedOver.count) judged elsewhere during the run.")
            }
            return lines
        }

        private static func pieces(_ count: Int) -> String {
            count == 1 ? "1 piece" : "\(count) pieces"
        }
    }

    /// The question before judging every piece (decision 1396): how many, the model (a picker when none is chosen
    /// yet), one call each counted in the ledger, and what is skipped; Cancel and Judge.
    struct JudgeAllStylesSheet: View {
        let model: StudioModel
        let question: JudgeAllStylesQuestion
        @State private var pickedModel: String?
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, question: JudgeAllStylesQuestion) {
            self.model = model
            self.question = question
            _pickedModel = State(initialValue: question.modelName)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(JudgeAllStylesText.title(question))
                    .font(.headline)
                    .foregroundStyle(colors.text)
                if question.modelName == nil, !question.pieceIDs.isEmpty {
                    if let unusable = model.unusableStyleJudgeModel {
                        Text(unusable)
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Picker("Model", selection: $pickedModel) {
                        Text("Choose…").tag(String?.none)
                        ForEach(model.styleJudgeModelNames, id: \.self) { name in
                            Text(ModelNameText.readable(name, among: model.styleJudgeModelNames)).tag(Optional(name))
                        }
                    }
                    .frame(width: 340)
                }
                Text(JudgeAllStylesText.message(question, modelName: question.modelName))
                    .font(.callout)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    if question.pieceIDs.isEmpty {
                        Button("OK") { model.cancelJudgeAllStyles() }
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Cancel", role: .cancel) { model.cancelJudgeAllStyles() }
                            .keyboardShortcut(.cancelAction)
                        Button("Judge") {
                            if let pickedModel { model.startJudgeAllStyles(modelName: pickedModel) }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(pickedModel == nil)
                    }
                }
            }
            .padding(20)
            .frame(width: 380, alignment: .leading)
        }
    }

    /// The run under PIECES' heading (decision 1396): "Judging styles: 12 of 34…" with Stop while it runs, then its
    /// summary until closed.
    struct JudgeAllStylesLine: View {
        let model: StudioModel
        let run: JudgeAllStylesRun
        @Environment(\.studioColors) private var colors

        /// The failures shown by name before "and n more"; every one is in the help.
        static let failuresShown = 3

        var body: some View {
            Group {
                if run.isFinished {
                    finished
                } else {
                    running
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
        }

        private var running: some View {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(JudgeAllStylesText.progress(run))
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button(run.stopRequested ? "Stopping…" : "Stop") { model.stopJudgeAllStyles() }
                    .controlSize(.small)
                    .disabled(run.stopRequested)
                    .help("Stop after the piece being judged; its reading is kept.")
            }
        }

        private var finished: some View {
            let lines = JudgeAllStylesText.summary(run, names: model.pieceNames)
            let shown = Self.shownLines(lines)
            return HStack(alignment: .top, spacing: 6) {
                Image(systemName: run.end == .complete ? "checkmark.circle" : "exclamationmark.circle")
                    .foregroundStyle(run.end == .complete ? colors.accent : colors.soft)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(index == 0 ? colors.text : colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    model.dismissJudgeAllStyles()
                } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Close")
                .accessibilityLabel("Close")
            }
            .help(lines.joined(separator: "\n"))
        }

        /// The summary with its failures cut to `failuresShown`, then "and n more".
        static func shownLines(_ lines: [String]) -> [String] {
            guard let header = lines.firstIndex(where: { $0.hasSuffix(" failed:") }) else { return lines }
            let failureCount = lines[(header + 1)...].prefix {
                !$0.hasSuffix("skipped, with no photo or model.") && !$0.hasSuffix("judged elsewhere during the run.")
            }.count
            guard failureCount > failuresShown else { return lines }
            var shown = Array(lines[...header]) + lines[(header + 1)...].prefix(failuresShown)
            shown.append("and \(failureCount - failuresShown) more.")
            shown += lines[(header + 1 + failureCount)...]
            return shown
        }
    }
#endif
