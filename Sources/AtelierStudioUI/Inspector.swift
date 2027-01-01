#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The right-hand panel (decision 414), on the palette's inspector color: the score card with its ring, counts and,
    /// when invalid, the first hard failure in words with Repair; the notice; the selected item or items (decision 1740);
    /// the style and the room in one card; the findings as cards, changed first after an edit, the passing ones folded
    /// and the ignored ones in a group of their own (decision 1413); the style fit (decision 286); the layout's history,
    /// collapsed (decision 1527); and Add Item.
    struct Inspector: View {
        @Bindable var model: StudioModel
        @State private var showsPassing = false
        private static let selectedSectionID = "selected-item"
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let session = model.session, let report = model.displayedReport {
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                ScoreCard(model: model, report: report, session: session)
                                // The proposal beside the layout (decision 1214).
                                if let proposal = model.shownProposal {
                                    ProposalSection(model: model, proposal: proposal)
                                }
                                if let notice = model.notice {
                                    NoticeView(notice: notice, model: model)
                                }
                                // Above the style and the room, whose rows would push it out of sight (decision 1740).
                                if let id = model.selectedItemID, let item = model.displayedLayout?.item(id) {
                                    SelectedItemView(model: model, item: item)
                                        .id(Self.selectedSectionID)
                                        .onAppear {
                                            // `--show-selected`: the section in view for a screenshot (decision 1398).
                                            if model.inspectorShowsSelection {
                                                proxy.scrollTo(Self.selectedSectionID, anchor: .bottom)
                                            }
                                        }
                                } else if let layout = model.displayedLayout,
                                    case let ids = model.selection.itemIDs.filter({ layout.item($0) != nil }),
                                    ids.count > 1
                                {
                                    // The count shown is the count checked: the selected items the layout holds.
                                    SelectionSummaryView(model: model, layout: layout, ids: ids)
                                }
                                Card(padding: 0) {
                                    VStack(spacing: 0) {
                                        InspectorRow(title: "Style") { StylePicker(model: model) }
                                        // The style the placed pieces are closest to, with what it rests on (decision 1066).
                                        if let line = model.piecesStyleLine {
                                            Text(line)
                                                .font(.caption)
                                                .foregroundStyle(colors.secondaryText)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 10)
                                                .padding(.bottom, 8)
                                        }
                                        ProposedFinishRows(model: model)
                                        ProposedCoveringRows(model: model)
                                        RoomSection(model: model)
                                    }
                                }
                                findings(report)
                                    .id(InspectorSection.findings)
                                StyleFitSection(model: model)
                                HistorySection(model: model)
                                    .id(InspectorSection.history)
                            }
                            .padding(14)
                        }
                        .onChange(of: model.inspectorScrollTarget) { _, target in
                            switch target {
                            case .findings: proxy.scrollTo(InspectorSection.findings, anchor: .top)
                            case .ignored: proxy.scrollTo(InspectorSection.ignored, anchor: .bottom)
                            case .history: proxy.scrollTo(InspectorSection.history, anchor: .bottom)
                            case nil: break
                            }
                        }
                    }
                    AddItemBar(model: model)
                        .padding(14)
                }
                .background(colors.inspector)
            } else {
                ContentUnavailableView("No Layout", systemImage: "square.dashed")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(colors.inspector)
            }
        }

        private func findings(_ report: RuleReport) -> some View {
            let delta = model.dragPreview != nil ? nil : model.lastDelta
            let rows = InspectorText.findings(report, delta: delta)
            let cards = FindingCard.cards(rows.attention)
            return VStack(alignment: .leading, spacing: 8) {
                SectionHeading(delta == nil ? "Findings" : "Findings, changed first") {
                    if InspectorText.hasFailingSoftFinding(report) {
                        if model.isImproving {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Improve…") { Task { await model.proposeImprovement() } }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!model.canImprove)
                                .help("Look nearby for a layout whose warnings score higher, moving no locked item")
                        }
                    }
                }
                ForEach(cards.indices, id: \.self) { index in
                    FindingCard(model: model, lines: cards[index])
                }
                if !rows.passing.isEmpty {
                    DisclosureGroup(isExpanded: $showsPassing) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(rows.passing.indices, id: \.self) { index in
                                FindingRow(
                                    model: model, change: rows.passing[index].change,
                                    namesRule: rows.passing[index].namesRule)
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        Text(InspectorText.passingFold(count: rows.passing.count, afterEdit: delta != nil))
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                    }
                }
                IgnoredGroup(model: model)
                    .id(InspectorSection.ignored)
            }
            // The popover asks about the layout it opened over, so any change of it, another layout shown or a drag
            // closes it.
            .onChange(of: model.session?.layout) { model.ignoreRequest = nil }
            .onChange(of: model.canIgnoreFindings) { model.ignoreRequest = nil }
            .onDisappear { model.ignoreRequest = nil }
        }
    }

    /// A 32 pt row of the style and room card: a label on the left and its control.
    struct InspectorRow<Control: View>: View {
        let title: String
        let control: Control
        var showsDivider = false
        @Environment(\.studioColors) private var colors

        init(title: String, showsDivider: Bool = false, @ViewBuilder control: () -> Control) {
            self.title = title
            self.showsDivider = showsDivider
            self.control = control()
        }

        var body: some View {
            VStack(spacing: 0) {
                if showsDivider { Rectangle().fill(colors.border).frame(height: 1) }
                HStack(spacing: 6) {
                    Text(title)
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                    Spacer(minLength: 6)
                    control
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
            }
        }
    }

    /// The score card (rulings 9 and 10): the ring, the score, the INVALID badge, the change line and the counts; when
    /// invalid, the first hard failure in words with Repair.
    struct ScoreCard: View {
        let model: StudioModel
        let report: RuleReport
        let session: EditSession
        @Environment(\.studioColors) private var colors

        var body: some View {
            let delta = model.isDragging ? nil : model.lastDelta
            let counts = FindingCounts(report: report)
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 12) {
                        ScoreRing(counts: counts, diameter: 56, lineWidth: 6)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                // A drag checks the hard rules alone (decision 250), so the score is the session's
                                // until release.
                                Text(InspectorText.score(InspectorText.currentScore(delta, current: session.report)))
                                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                                    .fixedSize()
                                    .foregroundStyle(model.isDragging ? colors.secondaryText : colors.text)
                                if !report.isValid {
                                    InvalidBadge()
                                }
                            }
                            if model.isDragging {
                                Text("scored on release")
                                    .font(.system(size: 12))
                                    .foregroundStyle(colors.secondaryText)
                            } else if let line = InspectorText.changeLine(delta) {
                                Text(line.text)
                                    .font(.system(size: 12))
                                    .foregroundStyle(trendColor(line.trend))
                            }
                            Group {
                                if let ignored = IgnoredFindingText.ringLine(count: counts.ignored) {
                                    // Four counts do not fit beside the ring at the inspector's usual width, so the
                                    // ignored one goes under the others rather than each count breaking in two.
                                    ViewThatFits(in: .horizontal) {
                                        HStack(spacing: 8) {
                                            judgedCounts(counts).fixedSize()
                                            ignoredCount(ignored)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            judgedCounts(counts).fixedSize()
                                            ignoredCount(ignored)
                                        }
                                    }
                                } else {
                                    judgedCounts(counts)
                                }
                            }
                            .font(.system(size: 12, weight: .semibold))
                        }
                        Spacer(minLength: 0)
                    }
                    if model.keepsRatings { RatingRow(model: model) }
                    if let banner = InspectorText.invalidBanner(report) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(banner)
                                .font(.system(size: 12))
                                .foregroundStyle(colors.hard)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if model.isRepairing {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Repair…") { Task { await model.proposeRepair() } }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(!model.canRepair)
                                    .help("Clear the hard failures by the nearest moves")
                            }
                        }
                    }
                }
            }
        }

        /// "1 hard  2 soft  62 passing", zero kinds left out.
        private func judgedCounts(_ counts: FindingCounts) -> some View {
            HStack(spacing: 8) {
                if counts.hard > 0 {
                    Text("\(counts.hard) hard").foregroundStyle(colors.hard)
                }
                if counts.soft > 0 {
                    Text("\(counts.soft) soft").foregroundStyle(colors.soft)
                }
                if counts.passing > 0 {
                    Text("\(counts.passing) passing").foregroundStyle(colors.secondaryText)
                }
            }
        }

        /// "2 ignored", its help the score and validity without them, from the session's report, since a drag's scores
        /// nothing.
        private func ignoredCount(_ text: String) -> some View {
            Text(text)
                .foregroundStyle(colors.secondaryText)
                .fixedSize()
                .help(InspectorText.withoutIgnores(session.report) ?? "")
        }

        private func trendColor(_ trend: InspectorText.Trend) -> Color {
            switch trend {
            case .fell: colors.soft
            case .rose: colors.accent
            case .unchanged: colors.secondaryText
            }
        }
    }

    /// "INVALID" in the inspector: white on the hard color, with a triangle.
    struct InvalidBadge: View {
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 12, weight: .semibold))
                Text("INVALID")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.44)
            }
            .lineLimit(1)
            .foregroundStyle(colors.hardOnFill)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(colors.hard, in: RoundedRectangle(cornerRadius: 5))
            .fixedSize()
        }
    }

    /// The inspector's Room section (decision 287): the room's type, a picker whose change is one undoable step,
    /// "Change Room Type", saved to the room. Off where the other edits are.
    struct RoomSection: View {
        @Bindable var model: StudioModel

        var body: some View {
            // Read the type here, not only inside the binding: the picker's menu evaluates the binding outside the
            // body, so a type read only there is not observed, and switching rooms would leave the menu showing the
            // last room's type.
            let current = model.activeRoomType
            InspectorRow(title: "Room type", showsDivider: true) {
                Picker("Type", selection: selection(current)) {
                    ForEach(RoomTypeText.choices, id: \.self) { roomType in
                        Text(RoomTypeText.name(roomType)).tag(Optional(roomType))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                .disabled(!model.canChangeRoomType)
                .help("What kind of room this is, for every layout of it. Changing it is one step you can undo.")
            }
            // What the owner wrote about it, which every prompt about the room carries (decision 2152).
            if let room = model.session?.room.room {
                InspectorRow(title: "About this room", showsDivider: true) {
                    Button(RoomAboutText.button(room.about)) { model.openRoomAbout() }
                        .controlSize(.small)
                        .disabled(!model.canChangeRoomAbout)
                        .help(RoomAboutText.caption)
                }
                if let about = room.about {
                    Text(about)
                        .font(.caption)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                        .help(about)
                }
            }
            // The room's ceiling, which can be corrected at any time, and what is still to fill in (decision 363).
            if let room = model.session?.room.room, let slug = model.selectedRoom {
                InspectorRow(title: "Ceiling \(Length.feetAndInches(room.ceilingHeight))", showsDivider: true) {
                    Button("Change…") { model.annotateRoom(slug, row: "ceilingHeight") }
                        .controlSize(.small)
                        .disabled(!model.canChangeRoomType)
                }
                let gaps = room.annotationGaps.count
                if gaps > 0 {
                    InspectorRow(
                        title: gaps == 1 ? "1 thing to fill in" : "\(gaps) things to fill in", showsDivider: true
                    ) {
                        Button("Fill In…") { model.annotateRoom(slug) }
                            .controlSize(.small)
                            .disabled(!model.canChangeRoomType)
                    }
                }
                if let layout = model.session?.layout { ClosetsRow(model: model, room: room, layout: layout) }
                // What the floor and walls are finished in (decision 768).
                FinishRow(
                    title: "Floor", finish: room.surfaces?.floor,
                    text: FinishText.chip(room.surfaces?.floor),
                    enabled: model.canChangeFinishes
                ) { model.openFinishSheet(.room, .floor) }
                FinishRow(
                    title: "Walls", finish: FinishRow.wallsFinish(room.surfaces),
                    text: FinishText.walls(room.surfaces, wallCount: room.walls.count), enabled: model.canChangeFinishes
                ) { model.openFinishSheet(.room, .walls) }
                BuiltInRows(model: model, room: room)
                RoomCoveringRows(model: model)
                Text(FinishText.approximate)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }

        private func selection(_ current: RoomType?) -> Binding<RoomType?> {
            Binding(
                get: { current },
                set: { roomType in
                    guard let roomType else { return }
                    Task { await model.setRoomType(roomType) }
                })
        }
    }

    /// The Room section's Built-ins group (decision 1377): what the bodies of each run's cabinets are finished in, by
    /// kind, and of each other feature but a bare vent or outlet, each with Change… for its size and place, then Add a
    /// Built-In… (decision 1733).
    struct BuiltInRows: View {
        let model: StudioModel
        let room: Room
        @Environment(\.studioColors) private var colors

        var body: some View {
            RoomSubheader(title: "Built-ins", colors: colors)
            ForEach(BuiltInFinishes.rows(in: room)) { row in
                FinishRow(
                    title: row.title, chip: FinishRow.chip(row.body, size: 12), text: FinishText.builtIns(row.body),
                    note: FinishRow.note(row.body), enabled: model.canChangeFinishes,
                    edit: FinishRow.Edit(isEnabled: model.canEditBuiltIns) {
                        model.openBuiltInSheet(changing: row.featureIDs)
                    }
                ) { model.openBuiltInFinishSheet(row: row) }
            }
            InspectorRow(title: "", showsDivider: true) {
                if !BuiltInFinishes.rows(in: room).isEmpty {
                    Button(BuiltInText.removeAllTitle) { model.openRemoveBuiltInsSheet() }
                        .controlSize(.small)
                        .disabled(!model.canEditBuiltIns)
                        .help(BuiltInText.removeAllHelp)
                }
                Button(BuiltInText.addTitle) { model.openBuiltInSheet() }
                    .controlSize(.small)
                    .disabled(!model.canEditBuiltIns)
                    .help(BuiltInText.addHelp)
            }
        }
    }

    /// The layout's proposed finishes, under its style (decision 768): the floor's and the walls', each "As the room"
    /// until the layout proposes one.
    struct ProposedFinishRows: View {
        @Bindable var model: StudioModel

        var body: some View {
            if let session = model.session {
                let room = session.room.room
                let proposal = session.layout.proposedSurfaces
                FinishRow(
                    title: "Proposed floor", finish: proposal?.floor,
                    text: FinishText.proposed(proposal?.floor, room: room.surfaces?.floor),
                    enabled: model.canChangeFinishes
                ) { model.openFinishSheet(.layout, .floor) }
                FinishRow(
                    title: "Proposed walls", finish: FinishRow.wallsFinish(proposal),
                    text: FinishText.proposedWalls(proposal, room: room.surfaces, wallCount: room.walls.count),
                    enabled: model.canChangeFinishes
                ) { model.openFinishSheet(.layout, .walls) }
            }
        }
    }

    /// A finish's row: its title and Change… on one line, its chip and words under them, so a long name wraps rather
    /// than crowding the button.
    struct FinishRow: View {
        let title: String
        let chip: FinishChip
        let text: String
        /// Said of the chip on hover, and by VoiceOver after the words: that its color is only its kind's (decision
        /// 1387).
        let note: String?
        let enabled: Bool
        /// A built-in's Change…, for its size and place; the finish's own button then says Finish…, beside the finish.
        let edit: Edit?
        let change: () -> Void
        @Environment(\.studioColors) private var colors

        struct Edit {
            var isEnabled: Bool
            var open: () -> Void
        }

        init(
            title: String, chip: FinishChip, text: String, note: String?, enabled: Bool, edit: Edit? = nil,
            change: @escaping () -> Void
        ) {
            self.title = title
            self.chip = chip
            self.text = text
            self.note = note
            self.enabled = enabled
            self.edit = edit
            self.change = change
        }

        init(title: String, finish: SurfaceFinish?, text: String, enabled: Bool, change: @escaping () -> Void) {
            self.init(
                title: title, chip: FinishChip(color: finish?.shownColor, size: 12), text: text,
                note: FinishText.usualColorNote(finish), enabled: enabled, change: change)
        }

        /// The chip of several features' finish: its color, dots when they are not alike, or none.
        static func chip(_ finish: BuiltInRow.Finish, size: CGFloat) -> FinishChip {
            switch finish {
            case .notSet: FinishChip(color: nil, size: size)
            case .one(let finish): FinishChip(color: finish.shownColor, size: size)
            case .mixed: FinishChip(color: nil, size: size, isMixed: true)
            }
        }

        /// The note for that chip.
        static func note(_ finish: BuiltInRow.Finish) -> String? {
            guard case .one(let finish) = finish else { return nil }
            return FinishText.usualColorNote(finish)
        }

        /// The finish the walls' chip shows: their own, else the first wall's that differs.
        static func wallsFinish(_ surfaces: RoomSurfaces?) -> SurfaceFinish? {
            surfaces?.walls ?? surfaces?.wallFinishes.first?.finish
        }

        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(colors.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                        Spacer(minLength: 6)
                        if let edit {
                            Button("Change…", action: edit.open)
                                .controlSize(.small)
                                .disabled(!edit.isEnabled)
                                .help(BuiltInText.changeHelp)
                                .accessibilityLabel(BuiltInText.changeLabel(title))
                        } else {
                            Button("Change…", action: change)
                                .controlSize(.small)
                                .disabled(!enabled)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        chip
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                            .help(note ?? "")
                            // After `help`, which gives VoiceOver a hint too: the words' label says the note once.
                            .accessibilityHidden(true)
                        Text(text)
                            .accessibilityLabel(note.map { "\(text). \($0)" } ?? text)
                            .font(.callout)
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if edit != nil {
                            Spacer(minLength: 6)
                            Button("Finish…", action: change)
                                .controlSize(.small)
                                .disabled(!enabled)
                                .accessibilityLabel(BuiltInText.finishLabel(title))
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                // Two buttons each keep a name and a press of their own.
                .accessibilityElement(children: edit == nil ? .combine : .contain)
            }
        }
    }

    /// The model's notice: a refusal, a store error, or a change on disk with the offer to read the layout again.
    private struct NoticeView: View {
        let notice: StudioModel.Notice
        let model: StudioModel

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "info.circle").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(notice.message)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(notice.detail ?? "")
                    if notice.offersReload {
                        Button("Open Again") { model.openAgain(notice) }
                            .controlSize(.small)
                    }
                    if let deletion = notice.undoes {
                        Button("Undo") { Task { await model.undoLayoutDeletion(deletion) } }
                            .controlSize(.small)
                            .disabled(!model.canUndoLayoutDeletion)
                            .help("Bring the layout back")
                    }
                    if let file = notice.revealedFile {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                            .controlSize(.small)
                    }
                }
                Spacer(minLength: 0)
                Button {
                    model.notice = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// Several items selected: how many, which, how many stay put, Lock, Unlock and Remove; one item's fields are not
    /// shown, and the other single-item commands are off (decisions 620 and 1535). `ids` are the selected items
    /// the layout drawn holds.
    struct SelectionSummaryView: View {
        @Bindable var model: StudioModel
        let layout: AtelierCore.Layout
        let ids: [String]

        var body: some View {
            let held = GroupMove.held(
                of: ids, in: layout,
                tolerance: model.session?.room.constants.restingTolerance ?? RuleConstants.standard.restingTolerance)
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("Selected")
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(InspectorText.selectionTitle(count: ids.count)).font(.system(size: 13, weight: .semibold))
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(ids, id: \.self) { id in
                                HStack(spacing: 6) {
                                    if let name = model.itemNames.names[id] {
                                        Text(name).font(.system(size: 12, weight: .medium))
                                    } else {
                                        Text(id).font(.system(size: 12, design: .monospaced))
                                    }
                                    if let item = layout.item(id) {
                                        Text(InspectorText.kind(item.kind)).foregroundStyle(.secondary)
                                    }
                                    if held.contains(id) {
                                        Image(systemName: "lock.fill").foregroundStyle(.secondary)
                                            .help("Stays put: locked, or carrying a locked item")
                                    }
                                }
                            }
                        }
                        if let note = InspectorText.heldNote(count: held.count) {
                            Text(note).foregroundStyle(.secondary)
                        }
                        Text(InspectorText.selectionHint).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack {
                            // Both, each on while it would change an item, so a selection of locked and unlocked items
                            // goes either way in one click.
                            Button("Lock", systemImage: "lock") { Task { await model.setSelectedLocked(true) } }
                                .disabled(GroupMove.operations(locking: true, ids, in: layout).isEmpty)
                                .help("Lock the selected items: drags, turns and repair leave them alone")
                            Button("Unlock", systemImage: "lock.open") {
                                Task { await model.setSelectedLocked(false) }
                            }
                            .disabled(GroupMove.operations(locking: false, ids, in: layout).isEmpty)
                            .help("Unlock the selected items")
                        }
                        // On a line of its own: the panel cuts "Unlock" short with all three on one.
                        HStack {
                            Spacer()
                            Button("Remove", role: .destructive) { Task { await model.removeSelected() } }
                                .disabled(!model.canRemoveSelection)
                                .help("Remove the selected items and anything resting on them (Delete)")
                        }
                    }
                }
            }
        }
    }

    /// The selected item: its ID, kind, size and position in feet and inches, yaw and lock, with its size and yaw
    /// editable, a Lock toggle, turns and Remove. The yaw is typed in degrees and committed on Return or on leaving the
    /// field; Option-click on a turn turns by 15° (decision 1398).
    struct SelectedItemView: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors
        let item: PlacedItem
        /// The size fields' texts and which item a typed one is for (`SizeFieldEntry`; decision 1644).
        @State private var size = SizeFieldEntry()
        /// The layout the size or yaw being typed is for: another one opened may hold an item of the same ID.
        @State private var typedIn: StudioModel.CommitTarget?
        @State private var yaw = ""
        /// Which item the typed yaw is for (`YawFieldEntry`), so leaving a field showing a rounded yaw ("22.5" for
        /// 22.53°) commits nothing, typing "22.5" over it does, and the yaw never lands on an item clicked meanwhile.
        @State private var yawEntry = YawFieldEntry()
        /// How high things stand on a seat or bed, kept as the yaw is (decision 1875).
        @State private var seat = ""
        @State private var seatEntry = YawFieldEntry()
        @FocusState private var focusedField: String?

        /// "In closet-1" for an item in one of the room's closets; `nil` for one in the room (decision 1325).
        static func closetPlace(of item: PlacedItem, in room: Room?) -> String? {
            guard let room, let id = ClosetRegions.closetID(of: item, in: room) else { return nil }
            return room.closet(id).map(ClosetText.itemPlace)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("Selected")
                Card {
                    selected
                }
            }
            .onAppear(perform: fill)
            .onChange(of: item.size) { size.fill(item.size) }
            .onChange(of: item.id) {
                // A size or yaw typed for the item selected before lands on it, before the fields show the new item's.
                submitSize()
                submitYaw()
                submitSeat()
                fill()
            }
            // Another layout opened: what was typed lands in the one it was typed in, before the fields show this one's.
            .onChange(of: model.activeTarget) {
                submitSize()
                submitYaw()
                submitSeat()
                fill()
            }
            .onChange(of: yaw) {
                noteLayout()
                yawEntry.edited(yaw, item: item.id)
            }
            .onChange(of: item.yawDegrees) { fillYaw() }
            .onChange(of: seat) {
                noteLayout()
                seatEntry.edited(seat, item: item.id)
            }
            .onChange(of: item.seatHeight) { showSeat(item.seatHeight) }
            // While a size or yaw field has focus, the Edit menu's Undo and Redo go to its text (decision 259).
            .onChange(of: focusedField) { old, new in
                model.isEditingText = new != nil
                if old == Self.yawFieldID, new != Self.yawFieldID { submitYaw() }
                if old == Self.seatFieldID, new != Self.seatFieldID { submitSeat() }
                if let left = SizeFieldEntry.Dimension.allCases.first(where: { Self.label($0) == old }), new != old {
                    submitSize([left])
                }
            }
            .onDisappear {
                model.isEditingText = false
                // Clicking empty floor clears the selection: a size or yaw typed still lands.
                submitSize()
                submitYaw()
                submitSeat()
            }
        }

        private var selected: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let name = model.itemNames.names[item.id] {
                        // The ID too: the designer conversation and the history call it that.
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.system(size: 13, weight: .semibold))
                            Text("\(InspectorText.kind(item.kind)) · \(item.id)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    } else {
                        Text(item.id).font(.system(size: 13, weight: .semibold, design: .monospaced))
                        Text(InspectorText.kind(item.kind)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(isOn: lockBinding) {
                        Label("Locked", systemImage: item.locked ? "lock.fill" : "lock.open")
                    }
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help(item.locked ? "Locked: drags, turns and repair leave it alone. Click to unlock." : "Lock")
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    GridRow {
                        Text("Size").foregroundStyle(.secondary)
                    }
                    // Under its label, the section's whole width: beside it, a field cut "2′ 11½″" short.
                    HStack(spacing: 4) {
                        field(.width)
                        Text("×").foregroundStyle(.secondary)
                        field(.depth)
                        Text("×").foregroundStyle(.secondary)
                        field(.height)
                    }
                    GridRow {
                        Text("Position").foregroundStyle(.secondary)
                        Text(InspectorText.position(item.position)).monospacedDigit()
                    }
                    if let place = SelectedItemView.closetPlace(of: item, in: model.session?.room.room) {
                        GridRow {
                            Text("Place").foregroundStyle(.secondary)
                            Text(place)
                        }
                    }
                    StandsOnRows(model: model, item: item)
                    if let room = model.session?.room.room, let words = InspectorText.aboveCeiling(item, in: room) {
                        GridRow {
                            Text(words)
                                .font(.caption)
                                .foregroundStyle(colors.soft)
                                .fixedSize(horizontal: false, vertical: true)
                                .gridCellColumns(2)
                                .help(
                                    "No rule checks this, and the score does not change. If the ceiling is higher, "
                                        + "correct its height in the room's checklist.")
                        }
                    }
                    if item.seatHeight != nil {
                        GridRow {
                            Text(InspectorText.seatHeightLabel(item.kind)).foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                TextField("Seat height", text: $seat)
                                    .textFieldStyle(.roundedBorder)
                                    .controlSize(.small)
                                    .monospacedDigit()
                                    .frame(width: 72)
                                    .focused($focusedField, equals: Self.seatFieldID)
                                    .onSubmit { submitSeat() }
                                    .disabled(item.locked)
                                    .help(
                                        "How high things stand on it, from its bottom, in feet and inches, such as 1′ 6″"
                                    )
                                Text("high").foregroundStyle(.secondary)
                            }
                        }
                    }
                    GridRow {
                        Text("Yaw").foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            TextField("Yaw", text: $yaw)
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .monospacedDigit()
                                .frame(width: 52)
                                .focused($focusedField, equals: Self.yawFieldID)
                                .onSubmit { submitYaw() }
                                .disabled(item.locked)
                                .help("Yaw in degrees, counterclockwise from above, such as 45 or -15")
                            Text("°").foregroundStyle(.secondary)
                            Spacer()
                            Button("Turn Left", systemImage: "rotate.left") {
                                let fine = NSEvent.modifierFlags.contains(.option)
                                Task { await model.rotateSelected(counterclockwise: true, byFineStep: fine) }
                            }
                            .disabled(item.locked)
                            .help("Turn counterclockwise (R); Option-click turns 15° (Option-R)")
                            Button("Turn Right", systemImage: "rotate.right") {
                                let fine = NSEvent.modifierFlags.contains(.option)
                                Task { await model.rotateSelected(counterclockwise: false, byFineStep: fine) }
                            }
                            .disabled(item.locked)
                            .help("Turn clockwise (Shift-R); Option-click turns 15° (Option-Shift-R)")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                .font(.callout)
                PieceInspectorRow(model: model, item: item)
                if item.kind == .rug { RugImageRow(model: model, item: item) }
                HStack {
                    Spacer()
                    Button("Remove", role: .destructive) { Task { await model.removeSelected() } }
                        .controlSize(.small)
                        .help("Remove the item and anything resting on it (Delete)")
                }
            }
        }

        private static func label(_ dimension: SizeFieldEntry.Dimension) -> String {
            switch dimension {
            case .width: "Width"
            case .depth: "Depth"
            case .height: "Height"
            }
        }

        private func field(_ dimension: SizeFieldEntry.Dimension) -> some View {
            let label = Self.label(dimension)
            let text = Binding(
                get: { size.text(dimension) },
                set: { typed in
                    noteLayout()
                    size.edited(dimension, typed, item: item.id)
                })
            return TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .monospacedDigit()
                .frame(minWidth: 52)
                .focused($focusedField, equals: label)
                .onSubmit { submitSize() }
                .disabled(item.locked)
                .help("\(label) in feet and inches, such as 6′ 6″")
        }

        private func fill() {
            size.fill(item.size)
            fillYaw()
            showSeat(item.seatHeight)
        }

        /// Remembers the layout typing began in, while nothing typed waits to be sent.
        private func noteLayout() {
            guard yawEntry.typedFor == nil, seatEntry.typedFor == nil,
                !SizeFieldEntry.Dimension.allCases.contains(where: size.isTyped)
            else {
                return
            }
            typedIn = model.activeTarget
        }

        private static let yawFieldID = "Yaw"

        private func fillYaw() {
            show(item.yawDegrees)
        }

        private func show(_ degrees: Double) {
            let text = InspectorText.yawField(degrees)
            yawEntry.fill(text)
            yaw = text
        }

        /// Sends the yaw typed since the field was filled to the item it was typed for (`YawFieldEntry`), never the one
        /// selected by then, once; the model compares it with the item's yaw as a number and commits nothing when they
        /// match. The field then shows that item's yaw as it stands, if it is still selected, so text that is not a
        /// number, or a refused edit, puts it back.
        private func submitYaw() {
            guard let submission = yawEntry.take(yaw) else { return }
            let (id, text) = (submission.itemID, submission.text)
            let target = typedIn
            Task {
                await model.setYaw(text, forItem: id, in: target)
                if model.selectedItemID == id, let current = model.session?.layout.item(id)?.yawDegrees {
                    show(current)
                }
            }
        }

        private static let seatFieldID = "Seat height"

        private func showSeat(_ height: Double?) {
            let text = height.map { Length.feetAndInches($0) } ?? ""
            seatEntry.fill(text)
            seat = text
        }

        /// Sends the seat height typed since the field was filled to the item it was typed for, once, as `submitYaw`
        /// does.
        private func submitSeat() {
            guard let submission = seatEntry.take(seat) else { return }
            let target = typedIn
            Task {
                await model.setSeatHeight(submission.text, forItem: submission.itemID, in: target)
                if model.selectedItemID == submission.itemID,
                    let current = model.session?.layout.item(submission.itemID)
                {
                    showSeat(current.seatHeight)
                }
            }
        }

        /// Sends the sizes typed in `dimensions` since the fields were filled to the item they were typed for, never the
        /// one selected by then, once. The fields then show that item's size as it stands, if it is still selected, so
        /// text that is not a length, or a refused edit, puts it back.
        private func submitSize(_ dimensions: [SizeFieldEntry.Dimension] = SizeFieldEntry.Dimension.allCases) {
            guard let typed = size.take(dimensions) else {
                size.fill(item.size)
                return
            }
            let target = typedIn
            Task {
                await model.resize(
                    typed.itemID, width: typed.width, depth: typed.depth, height: typed.height, in: target)
                if model.selectedItemID == typed.itemID, let current = model.session?.layout.item(typed.itemID)?.size {
                    size.fill(current)
                }
            }
        }

        private var lockBinding: Binding<Bool> {
            Binding(get: { item.locked }, set: { locked in Task { await model.setSelectedLocked(locked) } })
        }
    }

    /// The selected item's piece: its name and maker, or "Generic"; "Unknown piece <id>" when the catalog lacks it;
    /// "Size differs from the piece" with Update Size; Choose Piece…, or Change… and Clear once it has one, or Unlock for a locked item.
    struct PieceInspectorRow: View {
        let model: StudioModel
        let item: PlacedItem
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Piece").foregroundStyle(.secondary)
                    Text(title).lineLimit(1).truncationMode(.middle)
                    Spacer()
                }
                if model.selectedSizeDiffersFromPiece {
                    HStack {
                        Label("Size differs from the piece", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(colors.soft)
                        Spacer()
                        Button("Update Size") { Task { await model.updatePieceSize() } }
                            .controlSize(.small)
                    }
                    .font(.caption)
                }
                HStack {
                    Spacer()
                    if item.locked {
                        Button("Unlock to Choose a Piece") { Task { await model.setSelectedLocked(false) } }
                            .controlSize(.small)
                    } else {
                        // The row is headed Piece; the longer name was cut off beside Clear (decision 2081).
                        Button(item.pieceID == nil ? "Choose Piece…" : "Change…") { model.openPiecePicker() }
                            .controlSize(.small)
                            .disabled(!model.canChoosePiece)
                            .help("Check each piece of this kind in every layout of the room")
                        Button("Suggest…") { model.openSuggestions() }
                            .controlSize(.small)
                            .disabled(!model.canSuggest)
                            .help(
                                model.suggestionStore == nil
                                    ? "Not available in this build"
                                    : model.mode == .products
                                        ? SuggestionSheetText.closeProductsFirst : SuggestionSheetText.openHelp)
                    }
                    if item.pieceID != nil {
                        Button("Clear") { Task { await model.clearPiece() } }
                            .controlSize(.small)
                            .disabled(item.locked)
                    }
                }
            }
            .font(.callout)
        }

        private var title: String {
            guard let id = item.pieceID else { return "Generic" }
            guard let piece = model.pieces.first(where: { $0.id == id }) else { return "Unknown piece \(id)" }
            return [piece.name, piece.maker].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// The selected rug's image, its piece's (decision 827): entered by drop, paste or Choose Image…, turned and
    /// removed in the catalog. A rug that names no piece is made one when an image is entered, and says so first.
    struct RugImageRow: View {
        let model: StudioModel
        let item: PlacedItem
        @Environment(\.studioColors) private var colors

        var body: some View {
            let image = model.selectedRugImage
            VStack(alignment: .leading, spacing: 4) {
                Text("Image").foregroundStyle(.secondary)
                SurfaceImageControl(
                    image: image,
                    thumbnail: image.flatMap { model.surfaceImageCache.image(for: $0, in: model.surfaceImageLibrary) },
                    problem: model.rugImageProblem ?? model.surfaceImageProblem(image),
                    isEnabled: model.canSetRugImage,
                    onSource: { source in Task { await model.setRugImage(from: source) } },
                    onTurn: { Task { await model.turnRugImage() } },
                    onRemove: { Task { await model.removeRugImage() } })
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.callout)
        }

        private var note: String? {
            guard item.pieceID == nil else { return nil }
            return item.locked ? StudioModel.unlockToAddAnImage : StudioModel.rugImageMakesAPiece
        }
    }

    /// Adds a floor item at the middle of the room (decision 257): a full-width 36 pt button in the card's colors.
    private struct AddItemBar: View {
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            Menu {
                ForEach(FurnitureKindSymbol.alphabetized(ItemFactory.addableKinds), id: \.self) { kind in
                    Button(InspectorText.kind(kind), systemImage: FurnitureKindSymbol.name(for: kind)) {
                        Task { await model.beginAdding(kind) }
                    }
                }
                Divider()
                Section("On a Wall, a Piece or the Ceiling") {
                    ForEach(FurnitureKindSymbol.alphabetized(ItemFactory.mountedKinds), id: \.self) { kind in
                        Button(InspectorText.kind(kind) + "…", systemImage: FurnitureKindSymbol.name(for: kind)) {
                            Task { await model.beginAdding(kind) }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("Add Item")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(colors.accent)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(colors.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(colors.border, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .help(
                "Add a floor item at the middle of the room, or a wall, surface or ceiling item where you click "
                    + "next"
            )
        }
    }
#endif
