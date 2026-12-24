#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The style choices, shared by the inspector's picker and the Layout menu's Style submenu: None, then the
    /// playbook's profiles by title, and the layout's own style when it is none of them (the owner's personal profile
    /// as "Your taste", or an ID the playbook does not hold, marked unknown). Choosing one is one undoable "Change
    /// Style" (decision 285).
    struct StyleChoices: View {
        @Bindable var model: StudioModel

        var body: some View {
            Text("None").tag(String?.none)
            Divider()
            ForEach(model.styleChoices, id: \.id) { profile in
                // The style the placed pieces are closest to is marked (decision 1066).
                let title = PieceStyleText.title(of: profile, starts: true)
                Text(profile.id == model.closestStyleID ? "\(title) — closest to your pieces" : title)
                    .tag(Optional(profile.id))
            }
            if let id = model.activeStyleID, !model.styleChoices.contains(where: { $0.id == id }) {
                Divider()
                Text(model.activeStyleName).tag(Optional(id))
            }
        }

        /// The active layout's style, set through `setStyle`, which commits off the main actor.
        static func selection(_ model: StudioModel) -> Binding<String?> {
            Binding(
                get: { model.activeStyleID },
                set: { id in Task { await model.setStyle(id) } })
        }
    }

    /// The inspector's style row: the layout's style, as a button that opens the style gallery (decision 289).
    struct StylePicker: View {
        @Bindable var model: StudioModel

        var body: some View {
            Button {
                model.openStyleGallery()
            } label: {
                HStack(spacing: 4) {
                    Text(model.activeStyleName)
                    Image(systemName: "photo.on.rectangle")
                        .foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
            .fixedSize()
            .disabled(!model.canChangeStyle)
            .help(help + " Click to see the styles with photos.")
        }

        private var help: String {
            guard let id = model.activeStyleID else { return "Judged with no style. Choose one to judge it under it." }
            if model.session?.profile == nil {
                return "The playbook holds no profile '\(id)', so the layout is judged with no style."
            }
            return "Judged under the profile \(id). Changing the style is one step you can undo."
        }
    }

    /// The inspector's style fit section (decision 286): each target the profile sets, with the reading, whether it is
    /// met and the miss as a bar and a number, each reading named in words with the CLI's ID as its help; then the findings the profile
    /// defers, as `atelier check --profile` lists them. A layout with no style is measured against a profile chosen
    /// here. All of it reads the session's layout, so it holds during a drag.
    struct StyleFitSection: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            DisclosureGroup(isExpanded: $model.showsStyleFit) {
                Card { content }
                    .padding(.top, 4)
            } label: {
                SectionHeading("Style fit") {
                    if let fit = model.styleFit {
                        Text(StyleFitText.summary(fit))
                            .font(.system(size: 11))
                            .foregroundStyle(colors.secondaryText)
                            .lineLimit(1)
                    }
                }
            }
        }

        @ViewBuilder
        private var content: some View {
            VStack(alignment: .leading, spacing: 6) {
                if model.session?.profile == nil {
                    measuredAgainst
                }
                if let fit = model.styleFit, let profile = model.fitProfile {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(StyleFitText.rows(fit), id: \.id) { row in
                                StyleFitRow(row: row)
                            }
                            let deferrals = model.session?.profile == nil ? [] : model.deferralLines
                            if !deferrals.isEmpty {
                                SectionHeading(
                                    "DEFERRED TO \(PieceStyleText.title(of: profile, starts: false).uppercased())"
                                )
                                .padding(.top, 4)
                                ForEach(deferrals, id: \.self) { line in
                                    Text(line)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 420)
                }
            }
            .padding(.top, 4)
        }

        /// Under no style: the profile to measure against, none chosen at first. The picker is as wide as its longest
        /// title, so it goes under the words where the two do not fit side by side.
        private var measuredAgainst: some View {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    measuredAgainstWords
                    measuredAgainstPicker
                }
                VStack(alignment: .leading, spacing: 4) {
                    measuredAgainstWords
                    measuredAgainstPicker
                }
            }
        }

        private var measuredAgainstWords: some View {
            Text(model.activeStyleID == nil ? "No style. Fit to" : "Unknown style. Fit to")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }

        private var measuredAgainstPicker: some View {
            Picker("Fit to", selection: $model.fitProfileID) {
                Text("Choose…").tag(String?.none)
                ForEach(model.styleChoices, id: \.id) { profile in
                    Text(PieceStyleText.title(of: profile, starts: true)).tag(Optional(profile.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .help("See how this layout fits a style without changing its own")
        }
    }

    /// One target: its status, the reading in words and the miss as a bar, over the target and the reading.
    struct StyleFitRow: View {
        let row: StyleFitText.Row
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                symbol.frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.name)
                            .font(.callout)
                            .lineLimit(2)
                            .layoutPriority(1)
                        Spacer(minLength: 4)
                        Text(row.statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    HStack(alignment: .center, spacing: 6) {
                        Text("target \(row.target) · reads \(row.reading)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if case .outside(let miss) = row.status {
                            MissBar(miss: miss)
                        }
                        if let missText = row.missText {
                            Text(missText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            // The reading's ID, as `atelier profiles fit` prints it.
            .help("\(row.id): target \(row.target), reads \(row.reading), \(row.statusText)")
        }

        @ViewBuilder
        private var symbol: some View {
            switch row.status {
            case .inside: Image(systemName: "checkmark").foregroundStyle(colors.ringPass)
            case .outside: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.soft)
            case .nothingToMeasure: Image(systemName: "minus.circle").foregroundStyle(.tertiary)
            }
        }
    }

    /// A miss from 0 to 1 as a short filled bar.
    struct MissBar: View {
        let miss: Double
        @Environment(\.studioColors) private var colors

        var body: some View {
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(colors.soft).frame(width: max(3, 40 * min(max(miss, 0), 1)))
            }
            .frame(width: 40, height: 5)
            .accessibilityLabel(StyleFitText.miss(miss))
        }
    }
#endif
