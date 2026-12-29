#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The house's rooms, each with how many things it still needs from a person, its pieces (`PiecesSection`) and its
    /// imports (`ImportsSection`). A room with things to fill in offers Fill In Room Details… on a secondary click, and every
    /// room Delete Room… (decision 720); a MagicPlan room also Attach to a Room as a Closet… (decision 1325).
    struct Sidebar: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            // Rows drawn by hand rather than a selectable `List`, whose selection highlight a window snapshot draws as
            // a solid black bar over the row's text.
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    SectionHeading("House")
                        .padding(.horizontal, 8)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                        .contentShape(Rectangle())
                        // A double click renames the house, as File > Rename House… does (decision 417).
                        .onTapGesture(count: 2) { model.openRenameHouse() }
                        .help(model.renameHouseUnavailableReason ?? "Double-click to rename the house")
                    // iCloud's copies of `house.json` (decision 757).
                    if !model.houseConflictCopies.isEmpty {
                        ConflictCopyRow(copies: model.houseConflictCopies)
                    }
                    if model.floorGroups.isEmpty {
                        ForEach(model.rooms) { room in
                            roomRow(room)
                        }
                    } else {
                        ForEach(model.floorGroups, id: \.title) { group in
                            DisclosureGroup(
                                isExpanded: Binding(
                                    get: { model.isFloorGroupExpanded(group.title) },
                                    set: { model.floorGroupExpanded[group.title] = $0 }
                                )
                            ) {
                                VStack(alignment: .leading, spacing: 1) {
                                    ForEach(model.rooms(in: group)) { room in
                                        roomRow(room)
                                    }
                                }
                            } label: {
                                Text(group.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(colors.secondaryText)
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 6)
                        }
                    }
                    // Rooms put back from the Trash, never listed again without asking (decision 726).
                    ForEach(model.unlistedRooms, id: \.slug) { room in
                        UnlistedRoomRow(name: room.name, canAddBack: model.canAddBackRoom) {
                            model.addBackRoom(room.slug)
                        }
                    }
                    PiecesSection(model: model)
                    ImportsSection(model: model)
                }
                .padding(.horizontal, 8)
            }
            // The sidebar's visible area, which tells whether an import's row is in view (decision 701).
            .importShrinkMarker(ImportShrinkMarkers.sidebar)
            .background(colors.sidebar)
        }

        @ViewBuilder
        private func roomRow(_ room: StudioModel.RoomEntry) -> some View {
            RoomRow(
                room: room,
                isSelected: model.mode == .importing
                    ? room.id == model.annotation?.slug : room.id == model.selectedRoom,
                isRunning: model.designRun.map { $0.roomSlug == room.id && !$0.isFinished } ?? false
            )
            .rowButton(
                isSelected: model.mode == .importing
                    ? room.id == model.annotation?.slug : room.id == model.selectedRoom
            ) {
                if room.id != model.selectedRoom || model.mode == .importing { model.selectRoom(room.id) }
            }
            .contextMenu {
                Button("Fill In Room Details…") { model.annotateRoom(room.id) }
                    .disabled(room.problem != nil)
                // The import that updates a room, found where the room is (decision 2060).
                if room.isMagicPlan {
                    Button(ImportText.updateItem) { ImportPanel.run(model, updating: room.id) }
                        .disabled(room.problem != nil || !model.canImport)
                }
                // Shown for every room, off with why for one with no stored plan (decision 1376).
                Button("Find Built-Ins in Its Plan…") { model.findBuiltIns(inRoom: room.id) }
                    .disabled(!model.canFindBuiltIns(inRoom: room.id))
                    .help(model.builtInsProblems[room.id] ?? ImportText.findBuiltInsHelp)
                Divider()
                if room.isMagicPlan {
                    Button("Attach to a Room as a Closet…") {
                        Task { await model.requestClosetAttach(room.id) }
                    }
                    .disabled(!model.canDeleteRoom(room.id))
                }
                // Asks first; the room goes to the Trash (decisions 720 and 722).
                Button("Delete Room…", role: .destructive) { model.requestRoomDeletion(room.id) }
                    .disabled(!model.canDeleteRoom(room.id))
            }
            // iCloud's copies of a file both Macs wrote at once, never read (decisions 752 and 754).
            if let copies = model.conflictCopies[room.id], !copies.isEmpty {
                ConflictCopyRow(copies: copies)
            }
        }
    }

    /// A room in the sidebar: its name with its type in words under it (decision 287), and how many annotation gaps it
    /// still has open, or why it cannot be opened.
    struct RoomRow: View {
        let room: StudioModel.RoomEntry
        let isSelected: Bool
        /// A designer or critique run of the room is under way (decision 376).
        let isRunning: Bool

        @Environment(\.studioColors) private var colors

        /// The colors of a row's marks (decision 413): on the selected row's fill every mark takes the selection's
        /// secondary text, since the status colors measure under 1.2 against it; otherwise the gap badge is the
        /// secondary text on a border-colored capsule and the problem symbol is the soft status color.
        struct Marks: Equatable {
            var secondaryText: PlanTheme.Color
            var badgeText: PlanTheme.Color
            /// The badge's capsule fill; `nil` on the selected row, where it is an outline.
            var badgeFill: PlanTheme.Color?
            var badgeOutline: PlanTheme.Color?
            var problem: PlanTheme.Color
        }

        static func marks(isSelected: Bool, palette: StudioPalette) -> Marks {
            isSelected
                ? Marks(
                    secondaryText: palette.selectionSecondaryText, badgeText: palette.selectionSecondaryText,
                    badgeFill: nil, badgeOutline: palette.selectionSecondaryText,
                    problem: palette.selectionSecondaryText)
                : Marks(
                    secondaryText: palette.secondaryText, badgeText: palette.secondaryText, badgeFill: palette.border,
                    badgeOutline: nil, problem: palette.soft)
        }

        var body: some View {
            let marks = RoomRow.marks(isSelected: isSelected, palette: colors.palette)
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(room.name)
                        if let roomType = room.roomType {
                            Text(RoomTypeText.name(roomType))
                                .font(.caption)
                                .foregroundStyle(StudioColors.color(marks.secondaryText))
                        }
                    }
                } icon: {
                    Image(systemName: "square.split.bottomrightquarter")
                        .foregroundStyle(StudioColors.color(marks.secondaryText))
                }
                .foregroundStyle(isSelected ? colors.selectionText : colors.text)
                Spacer()
                if isRunning {
                    // The system's spinner takes no color, and its gray does not show on the selected row's fill.
                    Image(systemName: "progress.indicator")
                        .symbolEffect(.variableColor.iterative.hideInactiveLayers.nonReversing)
                        .foregroundStyle(isSelected ? colors.selectionText : colors.text)
                        .accessibilityLabel("Working")
                        .help("A designer or critique run of this room is under way")
                }
                if let problem = room.problem {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StudioColors.color(marks.problem))
                        .help([problem, room.problemDetail].compactMap(\.self).joined(separator: "\n\n"))
                } else if room.gapCount > 0 {
                    Text("\(room.gapCount)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(StudioColors.color(marks.badgeText))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background {
                            if let fill = marks.badgeFill { Capsule(style: .circular).fill(StudioColors.color(fill)) }
                        }
                        .overlay {
                            if let outline = marks.badgeOutline {
                                Capsule(style: .circular).strokeBorder(StudioColors.color(outline), lineWidth: 1)
                            }
                        }
                        .help(room.gapCount == 1 ? "1 thing to fill in" : "\(room.gapCount) things to fill in")
                }
            }
            .padding(.horizontal, 8)
            // Room around a name of two lines; a name of one line keeps the row's 44 points.
            .padding(.vertical, 5)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 7).fill(isSelected ? colors.selection : Color.clear))
        }
    }

    /// A room in the house folder that the house does not list, as Finder's Put Back leaves a deleted room: its name
    /// over "Not in the house", with Add Back (decision 726).
    struct UnlistedRoomRow: View {
        let name: String
        let canAddBack: Bool
        let addBack: () -> Void

        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .foregroundStyle(colors.secondaryText)
                // The name on its own line, so the sidebar's width truncates it rather than the label.
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("Not in the house")
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                }
                .help("Not in the house: \(name)")
                Spacer(minLength: 4)
                Button("Add Back", action: addBack)
                    .controlSize(.small)
                    .disabled(!canAddBack)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 36)
        }
    }

    /// Under a room whose package holds iCloud conflict copies: "A copy from another Mac was found." with Reveal in
    /// Finder, which selects the copies there, so the person can compare them (decision 754).
    struct ConflictCopyRow: View {
        let copies: [URL]

        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.doc")
                    .foregroundStyle(colors.secondaryText)
                Text(StudioModel.conflictCopyFound)
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(copies.map(\.lastPathComponent).joined(separator: ", "))
                Spacer(minLength: 4)
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(copies) }
                    .controlSize(.small)
            }
            .padding(.leading, 30)
            .padding(.trailing, 8)
            .padding(.bottom, 4)
        }
    }

    /// Delete Room…'s confirmation (decision 722): the question names the room, the message counts its layouts and says
    /// it moves to the Trash and Drawing Room cannot undo it, and Delete Room is destructive.
    struct RoomDeletionDialog: ViewModifier {
        @Bindable var model: StudioModel

        private var isPresented: Binding<Bool> {
            Binding(get: { model.pendingRoomDeletion != nil }, set: { if !$0 { model.pendingRoomDeletion = nil } })
        }

        func body(content: Content) -> some View {
            content.confirmationDialog(
                model.pendingRoomDeletion?.question ?? "", isPresented: isPresented,
                presenting: model.pendingRoomDeletion
            ) { request in
                Button("Delete Room", role: .destructive) { Task { await model.deleteRoom(request.slug) } }
                Button("Cancel", role: .cancel) {}
            } message: { request in
                Text(request.message)
            }
        }
    }
#endif
