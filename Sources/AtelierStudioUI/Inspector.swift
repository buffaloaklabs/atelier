#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The right-hand panel: the score and its change with the layout's style, the room's type, the invalid banner
    /// whenever the report is not valid, the findings sorted by change, the style fit (decision 286), and the selected
    /// item.
    struct Inspector: View {
        @Bindable var model: StudioModel
        @State private var showsPassing = false

        var body: some View {
            if let session = model.session, let report = model.displayedReport {
                VStack(alignment: .leading, spacing: 0) {
                    scoreHeader(report: report, session: session)
                    RoomSection(model: model)
                    if let banner = InspectorText.invalidBanner(report) {
                        InvalidBanner(text: banner, isRepairing: model.isRepairing, canRepair: model.canRepair) {
                            Task { await model.proposeRepair() }
                        }
                    }
                    if let notice = model.notice {
                        NoticeView(notice: notice, model: model)
                    }
                    Divider()
                    findings(report)
                    Divider()
                    StyleFitSection(model: model)
                    if let id = model.selectedItemID, let item = model.displayedLayout?.item(id) {
                        Divider()
                        SelectedItemView(model: model, item: item)
                    }
                    Divider()
                    AddItemBar(model: model)
                }
            } else {
                ContentUnavailableView("No Layout", systemImage: "square.dashed")
            }
        }

        private func scoreHeader(report: RuleReport, session: EditSession) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text("SCORE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline) {
                    // A drag checks the hard rules alone (decision 250), so the score is the session's until release.
                    Text(InspectorText.score(model.isDragging ? nil : model.lastDelta, current: session.report))
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .foregroundStyle(model.isDragging ? .secondary : scoreColor)
                    if model.isDragging {
                        Text("scored on release")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                // Its own row, so the score's change ("0.97 → 0.73") keeps the width it needs.
                HStack(spacing: 6) {
                    Text("Style")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    StylePicker(model: model)
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }

        private var scoreColor: Color {
            guard let delta = model.lastDelta else { return .primary }
            if delta.scoreAfter < delta.scoreBefore - ReportDelta.scoreTolerance { return .orange }
            if delta.scoreAfter > delta.scoreBefore + ReportDelta.scoreTolerance { return .green }
            return .primary
        }

        private func findings(_ report: RuleReport) -> some View {
            let delta = model.dragPreview != nil ? nil : model.lastDelta
            let rows = InspectorText.findings(report, delta: delta)
            return VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(delta == nil ? "FINDINGS" : "FINDINGS, CHANGED FIRST")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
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
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 4)
                List {
                    ForEach(rows.attention.indices, id: \.self) { index in
                        FindingRow(change: rows.attention[index].change, namesRule: rows.attention[index].namesRule)
                            .listRowSeparator(.hidden)
                    }
                    if !rows.passing.isEmpty {
                        DisclosureGroup(isExpanded: $showsPassing) {
                            ForEach(rows.passing.indices, id: \.self) { index in
                                FindingRow(change: rows.passing[index].change, namesRule: rows.passing[index].namesRule)
                                    .listRowSeparator(.hidden)
                            }
                        } label: {
                            Text("\(rows.passing.count) passing")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .listRowSeparator(.hidden)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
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
            HStack(spacing: 6) {
                Text("ROOM")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer().frame(width: 4)
                Text("Type")
                    .font(.callout)
                    .foregroundStyle(.secondary)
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
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
            // The room's ceiling, which can be corrected at any time, and what is still to fill in (decision 363).
            if let room = model.session?.room.room, let slug = model.selectedRoom {
                HStack(spacing: 6) {
                    Text("Ceiling \(Length.feetAndInches(room.ceilingHeight))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Change…") { model.annotateRoom(slug, row: "ceilingHeight") }
                        .controlSize(.small)
                        .disabled(!model.canChangeRoomType)
                    Spacer()
                    let gaps = room.annotationGaps.count
                    if gaps > 0 {
                        Text(gaps == 1 ? "1 thing to fill in" : "\(gaps) things to fill in")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Fill In…") { model.annotateRoom(slug) }
                            .controlSize(.small)
                            .disabled(!model.canChangeRoomType)
                    }
                }
                .padding(.horizontal, 12)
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

    /// "Invalid: Door swing clear, reach into the swing 0′ 5½″" with a Repair button: shown whenever the report has a
    /// hard failure, as a tinted banner in the manner of AppKit's.
    struct InvalidBanner: View {
        let text: String
        let isRepairing: Bool
        /// Whether Repair may start; off while Improve runs or is proposed (decision 271).
        let canRepair: Bool
        let repair: () -> Void

        var body: some View {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.title3)
                Text(text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if isRepairing {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Repair…", action: repair)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!canRepair)
                        .help("Clear the hard failures by the nearest moves")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.red.opacity(0.35), lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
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
                    if notice.offersReload {
                        Button("Open Again") { model.reloadActiveVariant() }
                            .controlSize(.small)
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
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    /// The selected item: its ID, kind, size and position in feet and inches, yaw and lock, with its size editable, a
    /// Lock toggle, turns and Remove.
    struct SelectedItemView: View {
        @Bindable var model: StudioModel
        let item: PlacedItem
        @State private var width = ""
        @State private var depth = ""
        @State private var height = ""
        @FocusState private var focusedField: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text("SELECTED")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                HStack {
                    Text(item.id).font(.headline)
                    Text(InspectorText.kind(item.kind)).foregroundStyle(.secondary)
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
                        HStack(spacing: 4) {
                            field($width, "Width")
                            Text("×").foregroundStyle(.secondary)
                            field($depth, "Depth")
                            Text("×").foregroundStyle(.secondary)
                            field($height, "Height")
                        }
                    }
                    GridRow {
                        Text("Position").foregroundStyle(.secondary)
                        Text(InspectorText.position(item.position)).monospacedDigit()
                    }
                    GridRow {
                        Text("Yaw").foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            Text(InspectorText.yaw(item.yawDegrees)).monospacedDigit()
                            Spacer()
                            Button("Turn Left", systemImage: "rotate.left") {
                                Task { await model.rotateSelected(counterclockwise: true) }
                            }
                            .help("Turn counterclockwise (R)")
                            Button("Turn Right", systemImage: "rotate.right") {
                                Task { await model.rotateSelected(counterclockwise: false) }
                            }
                            .help("Turn clockwise (Shift-R)")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
                .font(.callout)
                PieceInspectorRow(model: model, item: item)
                HStack {
                    Spacer()
                    Button("Remove", role: .destructive) { Task { await model.removeSelected() } }
                        .controlSize(.small)
                        .help("Remove the item and anything resting on it (Delete)")
                }
            }
            .padding(12)
            .onAppear(perform: fill)
            .onChange(of: item.size) { fill() }
            .onChange(of: item.id) { fill() }
            // While a size field has focus, the Edit menu's Undo and Redo go to its text (decision 259).
            .onChange(of: focusedField) { model.isEditingText = focusedField != nil }
            .onDisappear { model.isEditingText = false }
        }

        private func field(_ text: Binding<String>, _ label: String) -> some View {
            TextField(label, text: text)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .monospacedDigit()
                .frame(minWidth: 52)
                .focused($focusedField, equals: label)
                .onSubmit(submit)
                .help("\(label) in feet and inches, such as 6′ 6″")
        }

        private func fill() {
            width = Length.feetAndInches(item.size.width)
            depth = Length.feetAndInches(item.size.depth)
            height = Length.feetAndInches(item.size.height)
        }

        /// Sends the fields that changed; a field left as shown keeps that dimension exactly.
        private func submit() {
            let shown = (
                Length.feetAndInches(item.size.width), Length.feetAndInches(item.size.depth),
                Length.feetAndInches(item.size.height)
            )
            let changed = (
                width == shown.0 ? nil : width, depth == shown.1 ? nil : depth, height == shown.2 ? nil : height
            )
            Task {
                await model.resizeSelected(width: changed.0, depth: changed.1, height: changed.2)
                fill()
            }
        }

        private var lockBinding: Binding<Bool> {
            Binding(get: { item.locked }, set: { locked in Task { await model.setSelectedLocked(locked) } })
        }
    }

    /// The selected item's piece: its name and maker, or "Generic"; "Unknown piece <id>" when the catalog lacks it;
    /// "Size differs from the piece" with Update Size; Choose Piece… and Clear, or Unlock for a locked item.
    struct PieceInspectorRow: View {
        let model: StudioModel
        let item: PlacedItem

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
                            .foregroundStyle(.orange)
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
                        Button("Choose Piece…") { model.openPiecePicker() }
                            .controlSize(.small)
                            .disabled(!model.canChoosePiece)
                            .help("Check each piece of this kind in every layout of the room")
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

    /// Adds a floor item at the middle of the room (decision 257).
    private struct AddItemBar: View {
        let model: StudioModel

        var body: some View {
            HStack {
                Menu("Add Item", systemImage: "plus") {
                    ForEach(ItemFactory.addableKinds, id: \.self) { kind in
                        Button(InspectorText.kind(kind)) { Task { await model.beginAdding(kind) } }
                    }
                    Divider()
                    Section("On a Wall, a Piece or the Ceiling") {
                        ForEach(ItemFactory.mountedKinds, id: \.self) { kind in
                            Button(InspectorText.kind(kind) + "…") { Task { await model.beginAdding(kind) } }
                        }
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(
                    "Add a floor item at the middle of the room, or a wall, surface or ceiling item where you click "
                        + "next"
                )
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }
#endif
