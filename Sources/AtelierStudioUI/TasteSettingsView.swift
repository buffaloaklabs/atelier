#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Settings' Taste tab (decision 1250): what the taste log holds, the targets proposed from it, those accepted, the
    /// measures with no proposal and why, and Delete Taste History….
    struct TasteSettingsView: View {
        @Bindable var model: TasteModel
        /// The launch's options, which may force Increase Contrast.
        var options = StudioLaunchOptions()

        /// Whether Not proposed is unfolded; `nil` until the owner folds or unfolds it.
        @State private var unfoldsNotProposed: Bool?

        // Settings is a scene of its own, which the window's palette does not reach.
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        private var appearance: StudioAppearance {
            .resolve(contrast: contrast, reduceTransparency: reduceTransparency, options: options)
        }
        private var colors: StudioColors { .resolve(colorScheme: colorScheme, appearance: appearance) }

        var body: some View {
            Form {
                summary
                if model.keepsHistory {
                    proposed
                    acceptedTargets
                    notProposed
                    deletion
                }
            }
            .formStyle(.grouped)
            .defaultScrollAnchor(options.tastePaneSection == nil ? nil : .bottom)
            .frame(width: 560)
            // The sheet's Done row stands under it; Settings' own window sets no `sheetRoom`.
            .sheetHeight(620, others: 38)
            .environment(\.studioColors, colors)
            .environment(\.studioAppearance, appearance)
            .task { await model.refresh() }
            .onDisappear { model.closed() }
        }

        private var summary: some View {
            Section {
                if model.keepsHistory {
                    Text(TasteText.countsLine(model.counts))
                    if let agreement = model.agreement {
                        Text(TasteText.plainAgreementLine(agreement)).font(.callout).foregroundStyle(
                            colors.secondaryText
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if let skipped = TasteText.skippedLine(model.skippedLines) { warning(skipped) }
                }
                if let problem = model.problem { warning(problem) }
                if let problem = model.learnedProblem { warning(problem) }
            }
        }

        private func warning(_ text: String) -> some View {
            Text(text).font(.callout).foregroundStyle(colors.hard).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }

        private var proposed: some View {
            Section {
                let proposals = model.result?.proposals ?? []
                if proposals.isEmpty { Text("None now.").foregroundStyle(colors.secondaryText) }
                ForEach(proposals, id: \.measure) { proposal in
                    TasteProposalCard(
                        proposal: proposal, canAccept: model.canAccept, canDecline: model.canChangeTargets,
                        accept: { Task { await model.accept(proposal.measure) } },
                        decline: { Task { await model.decline(proposal.measure) } })
                }
            } header: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Proposed")
                    Text(TasteText.proposedCaption).font(.callout).foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private var acceptedTargets: some View {
            Section("Accepted") {
                if model.accepted.isEmpty { Text("None now.").foregroundStyle(colors.secondaryText) }
                ForEach(model.accepted, id: \.tendency.measure) { target in
                    let measure = target.tendency.measure
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(measure.displayName): \(TasteText.range(target.tendency))")
                            Text(
                                "\(TasteText.fittedFrom(target)) Accepted "
                                    + "\(target.acceptedAt.formatted(date: .abbreviated, time: .omitted))."
                            )
                            .font(.callout).foregroundStyle(colors.secondaryText)
                            if let written = model.handWritten[measure] {
                                Text(TasteText.yourProfileSays(written)).font(.callout.weight(.medium))
                            }
                            if let skipped = model.skippedTargets[measure] { warning(skipped) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Remove") { Task { await model.remove(measure) } }
                            .disabled(!model.canChangeTargets)
                            .accessibilityLabel("Remove \(measure.displayName)")
                    }
                }
            }
        }

        private var notProposed: some View {
            Section {
                DisclosureGroup("Not proposed", isExpanded: notProposedIsUnfolded) {
                    ForEach(model.notProposed, id: \.measure) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.measure.displayName)
                            Text(row.reason).font(.callout).foregroundStyle(colors.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        // A disclosure group centers its rows, each at its own width.
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 3)
                    }
                }
            }
        }

        private var notProposedIsUnfolded: Binding<Bool> {
            Binding(
                get: { unfoldsNotProposed ?? (options.tastePaneSection == .notProposed) },
                set: { unfoldsNotProposed = $0 })
        }

        private var deletion: some View {
            Section {
                if model.asksToDelete {
                    Text(
                        "Delete every rating and recorded choice? Your layouts stay. This cannot be undone."
                    )
                    .fixedSize(horizontal: false, vertical: true)
                    Toggle("Also remove accepted targets", isOn: $model.alsoRemovesTargets).toggleStyle(.checkbox)
                    HStack {
                        Spacer()
                        Button("Cancel") { model.cancelDelete() }.keyboardShortcut(.cancelAction)
                        Button("Delete", role: .destructive) {
                            Task { await model.deleteHistory(includingLearned: model.alsoRemovesTargets) }
                        }
                    }
                } else {
                    HStack {
                        Spacer()
                        Button("Delete Taste History…", role: .destructive) { model.askToDelete() }
                            .disabled(model.isActing)
                    }
                }
            }
        }
    }

    /// The Taste tab as a sheet over the window, for a screenshot, which writes the studio's window alone.
    struct TasteSettingsSheet: View {
        let taste: TasteModel
        var options = StudioLaunchOptions()
        let done: () -> Void

        var body: some View {
            VStack(spacing: 0) {
                TasteSettingsView(model: taste, options: options)
                HStack {
                    Spacer()
                    Button("Done", action: done)
                }
                .padding([.horizontal, .bottom], 16)
            }
        }
    }
#endif
