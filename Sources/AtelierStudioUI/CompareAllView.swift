#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Compare All, concept B's light table as a mode of the window (decision 249): the pinned layouts' plans side by
    /// side over a table of every rule against every layout of the room. Selecting a row draws that rule's zones on
    /// every pinned plan; clicking a column's header pins or unpins it, and double-clicking a column edits it.
    struct CompareAllView: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(spacing: 0) {
                CompareBar(model: model)
                CompareRunBar(model: model)
                if model.comparison != nil {
                    VSplitView {
                        PinnedPlans(model: model)
                            .frame(minHeight: 220, idealHeight: 380, maxHeight: .infinity)
                        RuleTable(model: model)
                            .frame(minHeight: 200, idealHeight: 420, maxHeight: .infinity)
                    }
                } else {
                    ProgressView("Checking every layout…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// The mode's bar: how many layouts, the table's order and the way back to editing.
    private struct CompareBar: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Text("Compare All")
                        .font(.callout.weight(.semibold))
                    if let count = model.comparison?.columns.count {
                        Text("\(count) layout\(count == 1 ? "" : "s") · \(model.pinnedVariants.count) pinned")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Order", selection: $model.sortsByDifference) {
                        Text("Rule Order").tag(false)
                        Text("Most Different First").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Hard rules first, then the rules on which the layouts differ most")
                    Button("Done") { model.leaveCompareAll() }
                        .help("Return to editing \(model.activeVariant.map { model.layoutName($0) } ?? "the layout")")
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(.bar)
                Divider()
            }
        }
    }

    /// The room's designer or critique run, whose cards stand in a strip Compare All does not show (decision 1648): its
    /// stage with Stop, then a critique's review and a button that takes the line away.
    private struct CompareRunBar: View {
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let run = model.compareRun {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        if !run.isFinished { ProgressView().controlSize(.small) }
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(CompareText.run(run, now: context.date))
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(CompareText.run(run, now: context.date))
                        }
                        Spacer(minLength: 0)
                        if !run.isFinished {
                            Button("Stop") { model.stopRun() }
                                .help("Stop the run: the calls under way end, and no other starts")
                        }
                        if run.hasReview {
                            Button(DesignerText.showReview) { model.showCritiqueResult() }
                                .disabled(!model.canShowCritiqueResult)
                                .help(DesignerText.showReviewHelp)
                        }
                        if run.isFinished {
                            Button("Close", systemImage: "xmark.circle.fill") { model.dismissRun() }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(colors.secondaryText)
                                .help("Put the critique away")
                        }
                    }
                    .controlSize(.small)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    Divider()
                }
            }
        }
    }

    /// A run's line above the table, and a column's header as VoiceOver reads it.
    extension CompareText {
        /// "Critic · call 2 of at most 7", or for a designer run "Designer · 1 of 4 styles done".
        static func run(_ run: DesignRunState, now: Date) -> String {
            switch run.kind {
            case .critique:
                let words = run.cards.first.map { DesignerText.stage($0.stage, model: run.modelName, now: now) } ?? ""
                return words.hasPrefix("Critic") ? words : "Critic · \(words)"
            case .design:
                let done = run.cards.filter(\.stage.isEnded).count
                return "Designer · \(done) of \(run.cards.count) style\(run.cards.count == 1 ? "" : "s") done"
            }
        }

        /// A column's header as VoiceOver reads it: "good, pinned, score 0.91".
        static func columnLabel(_ column: ComparisonTable.Column, name: String, isPinned: Bool) -> String {
            [
                name, isPinned ? "pinned" : "not pinned", column.isValid ? nil : "invalid",
                "score \(InspectorText.score(column.plainScore))",
            ].compactMap { $0 }.joined(separator: ", ")
        }
    }

    // MARK: Pinned plans

    /// The pinned layouts' plans in panes of one size, so they share a scale.
    private struct PinnedPlans: View {
        @Bindable var model: StudioModel

        var body: some View {
            if model.pinnedVariants.isEmpty {
                ContentUnavailableView(
                    "No Layouts Pinned", systemImage: "pin",
                    description: Text("Click a layout's name in the table to pin its plan here."))
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(model.pinnedVariants.enumerated()), id: \.element) { index, variant in
                        if index > 0 { Divider() }
                        VStack(spacing: 0) {
                            PinnedTitle(model: model, variant: variant)
                            if let scene = model.pinnedScene(for: variant) {
                                PlanCanvas(scene: scene, region: model.pinnedRegion)
                            } else {
                                Color(nsColor: .textBackgroundColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { model.edit(variant) }
                        .help("Double-click to edit \(model.layoutName(variant))")
                    }
                }
            }
        }
    }

    /// A pinned plan's title: the layout, its profile, its plain score and whether it is valid, and a button to unpin.
    private struct PinnedTitle: View {
        let model: StudioModel
        let variant: String

        var body: some View {
            let column = model.comparisonColumn(variant)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(model.layoutName(variant))
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(model.layoutName(variant))
                    if variant == model.activeVariant {
                        Text("EDITING")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(0.42)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let column {
                        Text(column.profileID.map(model.styleTag) ?? "no profile")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !column.isValid {
                            InvalidTag()
                        }
                        Text(InspectorText.score(column.plainScore))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Button("Unpin", systemImage: "pin.slash") { model.togglePin(variant) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Unpin \(model.layoutName(variant))")
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(.bar)
                Divider()
            }
        }
    }

    /// "INVALID" in red, as the strip shows it.
    private struct InvalidTag: View {
        @Environment(\.studioColors) private var colors
        var body: some View {
            Text("INVALID")
                .font(.caption2.weight(.bold))
                .foregroundStyle(colors.hard)
        }
    }

    // MARK: The table

    /// One row per rule and one column per layout, the pinned layouts first (`StudioModel.displayedColumns`). The rule
    /// names and the pinned columns stay put while the other columns scroll sideways, and the layouts' names stay put
    /// while the rows scroll.
    private struct RuleTable: View {
        @Bindable var model: StudioModel
        @State private var scrollX: CGFloat = 0

        static let nameWidth: CGFloat = 200
        static let columnWidth: CGFloat = 112
        static let rowHeight: CGFloat = 38
        static let headerHeight: CGFloat = 66

        var body: some View {
            let columns = model.comparison?.columns ?? []
            let order = model.displayedColumns
            let pinnedCount = order.prefix { model.pinnedVariants.contains(columns[$0].id) }.count
            let layout = ColumnLayout(columns: columns, order: order, pinnedCount: pinnedCount)
            let rows = model.displayedRows
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        if model.comparesRatings { StarsRow(model: model, layout: layout, scrollX: scrollX) }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            RuleRow(model: model, row: row, layout: layout, isOdd: index % 2 == 1, scrollX: scrollX)
                        }
                    } header: {
                        HeaderRow(model: model, layout: layout, scrollX: scrollX)
                    }
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.x + geometry.contentInsets.leading
            } action: { _, offset in
                scrollX = max(offset, 0)
            }
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    /// Which columns are shown where: the pinned ones in the group that stays put beside the rule names, the rest in
    /// the part that scrolls. Indices are into the table's columns and each row's cells.
    @MainActor private struct ColumnLayout {
        let columns: [ComparisonTable.Column]
        let order: [Int]
        let pinnedCount: Int

        var pinned: [Int] { Array(order.prefix(pinnedCount)) }
        var scrolling: [Int] { Array(order.dropFirst(pinnedCount)) }
        /// The width of the rule names and the pinned columns.
        var frozenWidth: CGFloat { RuleTable.nameWidth + CGFloat(pinnedCount) * RuleTable.columnWidth }
    }

    /// The frozen group's edge, heavier than a column's.
    private struct FrozenEdge: View {
        var body: some View {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 2)
        }
    }

    /// The table's header: a corner over the rule names, then each layout's name, profile and plain score. A click
    /// pins or unpins the layout, a double click edits it.
    private struct HeaderRow: View {
        let model: StudioModel
        let layout: ColumnLayout
        let scrollX: CGFloat

        var body: some View {
            HStack(spacing: 0) {
                ForEach(layout.scrolling, id: \.self) { index in
                    ColumnHeader(model: model, column: layout.columns[index])
                }
            }
            .padding(.leading, layout.frozenWidth)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rule")
                            .font(.callout.weight(.semibold))
                        Text("Click a layout to pin it")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(width: RuleTable.nameWidth, height: RuleTable.headerHeight, alignment: .leading)
                    .overlay(alignment: .trailing) { ColumnRule() }
                    ForEach(layout.pinned, id: \.self) { index in
                        ColumnHeader(model: model, column: layout.columns[index])
                    }
                }
                .background(.bar)
                .overlay(alignment: .trailing) { FrozenEdge() }
                .offset(x: scrollX)
            }
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private struct ColumnHeader: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let column: ComparisonTable.Column

        var body: some View {
            let pinned = model.pinnedVariants.contains(column.id)
            // Trailing, as the cells' values are.
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 3) {
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(colors.accent)
                    }
                    Text(model.layoutName(column.id))
                        .font(.caption.weight(.semibold))
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(column.profileID.map(model.styleTag) ?? "no profile")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if !column.isValid { InvalidTag() }
                    Text(InspectorText.score(column.plainScore))
                        .font(.caption.monospacedDigit())
                }
            }
            .padding(.horizontal, 8)
            .frame(width: RuleTable.columnWidth, height: RuleTable.headerHeight, alignment: .trailing)
            .background(pinned ? colors.accent.opacity(0.12) : .clear)
            .overlay(alignment: .trailing) { ColumnRule() }
            .rowButton(
                isSelected: pinned,
                label: CompareText.columnLabel(
                    column, name: model.layoutName(column.id), isPinned: pinned),
                doubleClick: ("Edit", { model.edit(column.id) })
            ) {
                model.togglePin(column.id)
            }
            .help(
                "\(model.layoutName(column.id)): \(pinned ? "click to unpin" : "click to pin"), double-click to edit. Plain score "
                    + "\(InspectorText.score(column.plainScore)), the soft score without a profile's deferrals.")
        }
    }

    /// One rule: its name for people and severity, then a cell per layout, the pinned ones beside the name. A click
    /// selects the rule (or clears it), and a double click on a cell edits that layout.
    private struct RuleRow: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let row: ComparisonTable.Row
        let layout: ColumnLayout
        let isOdd: Bool
        let scrollX: CGFloat

        var body: some View {
            let selected = model.selectedRule == row.id
            HStack(spacing: 0) {
                ForEach(layout.scrolling, id: \.self) { index in cell(index, selected: selected) }
            }
            .padding(.leading, layout.frozenWidth)
            .background(background(selected: selected))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    RuleName(row: row, isSelected: selected)
                        .frame(width: RuleTable.nameWidth, height: RuleTable.rowHeight, alignment: .leading)
                        .overlay(alignment: .trailing) { ColumnRule() }
                        .rowButton(isSelected: selected) { select() }
                    ForEach(layout.pinned, id: \.self) { index in cell(index, selected: selected) }
                }
                .background(frozenBackground(selected: selected))
                .overlay(alignment: .trailing) { FrozenEdge() }
                .offset(x: scrollX)
            }
        }

        private func cell(_ index: Int, selected: Bool) -> some View {
            let variant = layout.columns[index].id
            return CellView(
                cell: row.cells[index], severity: row.severity, isSelected: selected, rule: row.name,
                variant: model.layoutName(variant), names: model.comparedItemNames(variant)
            )
            .onTapGesture(count: 2) { model.edit(variant) }
            .onTapGesture { select() }
        }

        private func select() {
            model.selectedRule = model.selectedRule == row.id ? nil : row.id
        }

        private func background(selected: Bool) -> Color {
            if selected { return colors.accent.opacity(0.16) }
            return isOdd
                ? Color(nsColor: .alternatingContentBackgroundColors[1]) : Color(nsColor: .controlBackgroundColor)
        }

        /// Opaque, so the cells scrolled under the frozen group do not show through.
        private func frozenBackground(selected: Bool) -> some View {
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                background(selected: selected)
            }
        }
    }

    /// Each layout's stars, above the rules whatever their order (decision 1247). A double click on a cell edits that
    /// layout, as a rule's does.
    private struct StarsRow: View {
        @Environment(\.studioColors) private var colors
        @Environment(\.studioAppearance) private var appearance
        let model: StudioModel
        let layout: ColumnLayout
        let scrollX: CGFloat

        var body: some View {
            HStack(spacing: 0) {
                ForEach(layout.scrolling, id: \.self) { index in cell(index) }
            }
            .padding(.leading, layout.frozenWidth)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(alignment: .topLeading) {
                HStack(spacing: 0) {
                    Text("Stars")
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .frame(width: RuleTable.nameWidth, height: RuleTable.rowHeight, alignment: .leading)
                        .overlay(alignment: .trailing) { ColumnRule() }
                    ForEach(layout.pinned, id: \.self) { index in cell(index) }
                }
                .background(Color(nsColor: .controlBackgroundColor))
                .overlay(alignment: .trailing) { FrozenEdge() }
                .offset(x: scrollX)
            }
            .overlay(alignment: .bottom) { Divider() }
        }

        private func cell(_ index: Int) -> some View {
            let variant = layout.columns[index].id
            let state = model.ratingState(variant: variant)
            return Text(state.stars.map(TasteText.stars) ?? "")
                .font(.callout)
                .foregroundStyle(state.isStale ? colors.secondaryText : colors.accent)
                .opacity(RatingStars.opacity(of: state, in: appearance))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(width: RuleTable.columnWidth, height: RuleTable.rowHeight, alignment: .trailing)
                .overlay(alignment: .trailing) { ColumnRule() }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.edit(variant) }
                .help(
                    [state.isStale ? TasteText.ratedBeforeEdits : "", state.note].filter { !$0.isEmpty }.joined(
                        separator: "\n")
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(model.layoutName(variant)): \(TasteText.accessibilityLabel(state))")
        }
    }

    private struct RuleName: View {
        let row: ComparisonTable.Row
        let isSelected: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                Text(severity)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .help("\(row.name) (\(row.id.rawValue))")
        }

        private var severity: String {
            switch row.severity {
            case .hard: "Hard"
            case .soft(let weight): weight == 1 ? "Soft" : "Soft, weight \(String(format: "%g", weight))"
            }
        }
    }

    /// One rule on one layout: the worst measured value in feet and inches and the score, tinted red for a hard
    /// failure and amber for a soft one; an en dash when not applicable; gray when deferred to the profile.
    struct CellView: View {
        @Environment(\.studioColors) private var colors
        let cell: ComparisonTable.Cell
        let severity: Severity
        let isSelected: Bool
        /// The rule's name and the layout's, for VoiceOver.
        let rule: String
        let variant: String
        /// What the layout's items are called.
        let names: PlanItemNames

        var body: some View {
            let text = CompareText.cell(cell, severity: severity)
            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 4) {
                    if let mark = text.ignoredMark {
                        Image(systemName: "eye.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(mark)
                    }
                    Text(text.primary)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(primaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                if let secondary = text.secondary {
                    Text(secondary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(width: RuleTable.columnWidth, height: RuleTable.rowHeight, alignment: .trailing)
            .background(tint)
            .overlay(alignment: .trailing) { ColumnRule() }
            .contentShape(Rectangle())
            .help(CompareText.help(cell).map(names.naming) ?? "")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(CompareText.spoken(cell, severity: severity, rule: rule, variant: variant))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }

        private var isFailing: Bool { cell.status == .fail }

        private var tint: Color {
            guard isFailing else { return .clear }
            return severity == .hard ? colors.hard.opacity(0.16) : colors.soft.opacity(0.18)
        }

        private var primaryColor: Color {
            switch cell.status {
            case .fail: severity == .hard ? colors.hard : colors.soft
            // An ignored hard cell reads "Pass", in a pass's color; a soft one's "–" stays quiet.
            case .ignored: severity == .hard ? .primary : .secondary
            case .deferred, .notApplicable: .secondary
            case .pass: .primary
            }
        }

        private var secondaryColor: Color {
            cell.status == .fail ? primaryColor.opacity(0.85) : .secondary
        }
    }

    /// The table's text, apart from the views so it can be tested. Values and scores are Core's own.
    enum CompareText {
        /// A cell's two lines: the measured value over the score for a soft rule, over "Pass" or "Fail" for a hard one;
        /// "–" when not applicable. A failing soft rule's score is followed by "Fail", so its color is not all that
        /// tells it from a pass (decision 1705). A cell whose findings are ignored reads as a pass does, and "–" for a
        /// soft rule, which has no score then. `ignoredMark` is "1 ignored" when the rule ignores a finding, whatever
        /// the cell's status (decision 1414).
        static func cell(_ cell: ComparisonTable.Cell, severity: Severity)
            -> (primary: String, secondary: String?, ignoredMark: String?)
        {
            let (primary, secondary) = lines(cell, severity: severity)
            return (primary, secondary, IgnoredFindingText.ringLine(count: cell.ignoredCount))
        }

        private static func lines(_ cell: ComparisonTable.Cell, severity: Severity) -> (String, String?) {
            if cell.status == .notApplicable { return ("–", nil) }
            if cell.status == .ignored { return (severity == .hard ? "Pass" : "–", nil) }
            let verdict: String
            switch cell.status {
            case .fail: verdict = cell.failureCount > 1 ? "\(cell.failureCount) fail" : "Fail"
            case .deferred: verdict = "Deferred"
            default: verdict = "Pass"
            }
            // A passing hard finding's value says nothing ("0′ 0″ outside"); a failure's does.
            if severity == .hard {
                guard cell.status == .fail, let value = cell.value else { return (verdict, nil) }
                return (value, verdict)
            }
            let score = cell.score.map(InspectorText.score)
            if cell.status == .deferred {
                return (cell.value ?? score ?? verdict, verdict)
            }
            guard let value = cell.value else { return (score ?? verdict, cell.status == .fail ? verdict : nil) }
            guard cell.status == .fail else { return (value, score) }
            return (value, [score, verdict].compactMap(\.self).joined(separator: " · "))
        }

        /// The cell for VoiceOver: "Main walkway, no-lamps: Fail, 2 feet 4 inches, score 0.62".
        static func spoken(
            _ cell: ComparisonTable.Cell, severity: Severity, rule: String, variant: String
        ) -> String {
            var parts: [String]
            switch cell.status {
            case .fail: parts = [cell.failureCount > 1 ? "\(cell.failureCount) fail" : "Fail"]
            case .deferred: parts = ["Deferred"]
            case .notApplicable: parts = ["Not applicable"]
            case .ignored: parts = []
            case .pass: parts = ["Pass"]
            }
            if cell.status == .fail || (cell.status != .notApplicable && severity != .hard), let value = cell.value {
                parts.append(SpokenText.lengths(in: value))
            }
            if severity != .hard, cell.status != .notApplicable, cell.status != .ignored, let score = cell.score {
                parts.append("score \(InspectorText.score(score))")
            }
            if let ignored = IgnoredFindingText.ringLine(count: cell.ignoredCount) { parts.append(ignored) }
            return "\(rule), \(variant): \(parts.joined(separator: ", "))"
        }

        /// The worst finding in plain words and its message, for a cell's help text, after "1 ignored" when the rule
        /// ignores a finding.
        static func help(_ cell: ComparisonTable.Cell) -> String? {
            let worst = cell.finding.map { finding in
                (InspectorText.measured(finding).map { $0 + "\n" } ?? "") + finding.message
            }
            let parts = [IgnoredFindingText.ringLine(count: cell.ignoredCount), worst].compactMap(\.self)
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
    }

    /// A column's edge: a vertical hairline, since a `Divider` in an overlay draws across.
    private struct ColumnRule: View {
        var body: some View {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
        }
    }

    // MARK: The inspector

    /// The inspector in Compare All: the selected rule's findings on each pinned layout, each layout's validity with
    /// its invalid banner, and its plain score.
    struct CompareInspector: View {
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                header
                Divider()
                List {
                    ForEach(model.pinnedVariants, id: \.self) { variant in
                        if let column = model.comparisonColumn(variant) {
                            PinnedFindings(model: model, column: column)
                                .listRowSeparator(.hidden)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 2) {
                SectionHeading("RULE")
                if let rule = model.selectedRule {
                    Text(InspectorText.ruleName(rule))
                        .font(.title3.weight(.semibold))
                } else {
                    Text("Select a rule in the table to see what it found on each pinned layout.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    /// One pinned layout in the inspector: its name and plain score, the invalid banner when it has a hard failure,
    /// and the selected rule's findings, failing first.
    private struct PinnedFindings: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let column: ComparisonTable.Column

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.layoutName(column.id)).font(.callout.weight(.semibold))
                    Spacer()
                    Text(InspectorText.score(column.plainScore))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let banner = InspectorText.invalidBanner(column.report) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(colors.hard)
                        Text(banner)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.hard.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                }
                if let rule = model.selectedRule {
                    let findings = CompareText.findings(of: rule, in: column.report)
                    if findings.isEmpty {
                        Text("Nothing to check.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(findings.indices, id: \.self) { index in
                        RuleFindingMessage(finding: findings[index], names: model.comparedItemNames(column.id))
                    }
                }
            }
            .padding(.vertical, 6)
        }
    }

    /// A finding of the selected rule: its status, its message with each item's name, and its score.
    private struct RuleFindingMessage: View {
        @Environment(\.studioColors) private var colors
        let finding: RuleFinding
        let names: PlanItemNames

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                symbol.frame(width: 14)
                Text(names.naming(finding.message))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let score = finding.score {
                    Text(InspectorText.score(score))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }

        @ViewBuilder
        private var symbol: some View {
            switch (finding.status, finding.severity) {
            case (.fail, .hard): Image(systemName: "xmark.octagon.fill").foregroundStyle(colors.hard)
            case (.fail, _): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.soft)
            case (.deferred, _): Image(systemName: "arrow.uturn.down.circle").foregroundStyle(.secondary)
            case (.ignored, _): Image(systemName: "eye.slash").foregroundStyle(.secondary)
            case (.pass, _): Image(systemName: "checkmark.circle").foregroundStyle(colors.done)
            case (.notApplicable, _): Image(systemName: "minus.circle").foregroundStyle(.tertiary)
            }
        }
    }

    extension CompareText {
        /// A rule's applicable findings in a report, failing first, in the report's order otherwise.
        static func findings(of rule: RuleID, in report: RuleReport) -> [RuleFinding] {
            let own = report.findings.filter { $0.ruleID == rule && $0.status != .notApplicable }
            return own.filter { $0.status == .fail } + own.filter { $0.status != .fail }
        }
    }
#endif
