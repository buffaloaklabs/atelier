#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The closets a found room opens into, under its row (decision 1325): each recognized one, which adding the room
    /// attaches unless it is unchecked. A click selects the closet's own row.
    struct FoundClosetRows: View {
        @Environment(\.studioColors) private var colors
        let found: FoundRoom
        let select: (Int) -> Void

        var body: some View {
            ForEach(found.proposedClosets, id: \.foundIndex) { proposal in
                Text(ClosetText.foundRow(proposal, in: found.room))
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 26)
                    .padding(.trailing, 12)
                    .padding(.bottom, 4)
                    .rowButton { select(proposal.foundIndex) }
            }
        }
    }

    /// Attach as a Closet to…: the rooms a found room can be a closet of. One in the house takes it at once, or after asking which
    /// of its plan's built-ins to bring in; one still pending opens its own Add sheet with this closet checked.
    struct AttachToMenu: View {
        let model: StudioModel
        let index: Int

        var body: some View {
            let targets = model.attachTargets(forFound: index)
            if !targets.isEmpty {
                Menu(ClosetText.attachMenu) {
                    if let heading = model.attachMenuHeading(forFound: index) {
                        Section(heading) { rooms(targets) }
                    } else {
                        rooms(targets)
                    }
                }
                .disabled(model.isAnswering || model.isReadingImport)
            }
        }

        private func rooms(_ targets: [ClosetAttachTarget]) -> some View {
            ForEach(targets, id: \.parentIndex) { target in
                Button(target.parentName) {
                    if target.slug != nil {
                        Task { await model.requestAttach(index, to: target) }
                    } else {
                        model.checkCloset(of: target)
                        model.openAddRoomForm(target.parentIndex)
                    }
                }
            }
        }
    }

    /// A closet's built-ins to choose from under its name, for the sheets that attach it (decision 1815).
    struct ClosetFeatureRows: View {
        let features: ClosetFeatures
        let chosen: Set<String>
        let choose: ([String], Bool) -> Void

        var body: some View {
            Text(ClosetText.inside(features.title)).fontWeight(.medium)
            FeatureChoiceRows(
                groups: FeatureProposalGroups.groups(of: features.reading, in: features.room),
                proposals: features.reading.proposals, chosen: chosen,
                label: { FeatureProposalGroups.line(for: $0, in: features.room) }, choose: choose)
        }
    }

    /// Attach as a Closet to… for a found closet whose plan has built-ins (decision 1815): each to be checked, then Attach.
    struct FoundClosetSheet: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let request: FoundClosetRequest
        @State private var chosen: Set<String>

        init(model: StudioModel, request: FoundClosetRequest) {
            self.model = model
            self.request = request
            _chosen = State(
                initialValue: Set(request.features.reading.proposals.filter(\.isCheckedByDefault).map(\.id)))
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(ClosetText.attachQuestion(request.features.title, to: request.parentName)).font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeading(RoomUpdateText.featuresLabel)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ClosetFeatureRows(features: request.features, chosen: chosen) { ids, included in
                                if included { chosen.formUnion(ids) } else { chosen.subtract(ids) }
                            }
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(AddRoomFeatures.footer).font(.caption).foregroundStyle(colors.secondaryText)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.foundClosetRequest = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Attach") {
                        let chosen = chosen
                        Task { await model.attachFoundRoom(request, features: chosen) }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 460)
        }
    }

    /// The Add sheet's closets: a checkbox for each room this one's doors open into, those MagicPlan calls closets
    /// checked, with a warning when they would take the room's last way in.
    struct AddRoomClosets: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let index: Int
        @State private var leavesNoWayIn = false

        var body: some View {
            if let record = model.importReview?.record, record.rooms.indices.contains(index) {
                let found = record.rooms[index]
                let adjoining = found.adjoining ?? []
                let checked = model.checkedClosets(forFound: index)
                if !adjoining.isEmpty {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(ClosetText.attachHeading)
                        Text(ClosetText.attachNote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(adjoining.indices, id: \.self) { position in
                    Toggle(
                        isOn: Binding(
                            get: { model.checkedClosets(forFound: index).contains(position) },
                            set: { model.setCloset(position, checked: $0, forFound: index) })
                    ) {
                        // Wrapped, or a closet with two doors loses their names and widens the form past the sheet.
                        Text(AddRoomClosets.label(adjoining[position], in: record, parent: found.room))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let unread = model.foundClosets.unreadBuiltIns[adjoining[position].foundIndex] {
                        Text(unread)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if leavesNoWayIn {
                    Text(ClosetText.noWayInWarning)
                        .font(.caption)
                        .foregroundStyle(colors.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Color.clear.frame(height: 0)
                    .onChange(of: checked, initial: true) { leavesNoWayIn = model.leavesNoWayIn(index) }
                if AddRoomClosets.isSeparateRoom(index, in: record) {
                    Text(ClosetText.separateRoomNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        /// A recognized closet reads as `foundRow` has it; another room its doors open into, by its name.
        static func label(_ proposal: ClosetProposal, in record: ImportRecord, parent: Room) -> String {
            guard !proposal.recognized, record.rooms.indices.contains(proposal.foundIndex) else {
                return ClosetText.foundRow(proposal, in: parent)
            }
            return "\(record.rooms[proposal.foundIndex].name) · \(ClosetText.detail(proposal.closet, in: parent))"
        }

        /// Whether the found room `index` is a recognized closet of another, which adding it here does not attach.
        static func isSeparateRoom(_ index: Int, in record: ImportRecord) -> Bool {
            record.rooms.contains { $0.proposedClosets.contains { $0.foundIndex == index } }
        }
    }

    /// A closet's row on the checklist: Change…, which opens the closet sheet, and Remove, which asks first, or why it
    /// cannot be removed while a layout has items in it.
    struct ClosetEditor: View {
        let closet: Closet
        /// What stands in it over all the layouts; `nil` for nothing.
        let held: ClosetHoldings?
        /// Opens the closet sheet; `nil` where there is none to open.
        var change: (@MainActor () -> Void)?
        let remove: @MainActor () async -> Void
        @State private var isAsking = false
        @Environment(\.launchQuestion) private var launchQuestion

        var body: some View {
            if let held {
                Text(ClosetText.holdsItems(closet, held))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let change {
                    HStack {
                        Spacer()
                        Button("Change…", action: change)
                    }
                }
            } else {
                HStack {
                    Spacer()
                    if let change { Button("Change…", action: change) }
                    Button("Remove", role: .destructive) { isAsking = true }
                }
                .confirmationDialog(ClosetText.removeQuestion(closet), isPresented: $isAsking) {
                    Button("Remove", role: .destructive) { Task { await remove() } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text(ClosetText.removeNote(closet))
                }
                .onAppear { if launchQuestion == .removal { isAsking = true } }
            }
        }
    }

    /// The inspector's Closets row: how many and their floor area, and on a click each one's size, doors and items in
    /// the layout shown, with Change…; under it, or alone in a room with none, Add a Closet….
    struct ClosetsRow: View {
        let model: StudioModel
        let room: Room
        let layout: AtelierCore.Layout
        @State private var isShown = false
        /// The closet Change… was pressed for, and its room then: its sheet opens once the popover has gone, never over
        /// it, and not at all when the window has gone on to another room (decision 1456).
        @State private var changing: (slug: String, closetID: String)?
        @Environment(\.launchQuestion) private var launchQuestion

        var body: some View {
            let closets = room.closets ?? []
            if !closets.isEmpty {
                InspectorRow(title: "Closets", showsDivider: true) {
                    Button(ClosetText.summary(closets)) { isShown = true }
                        .controlSize(.small)
                        .task {
                            guard launchQuestion == .closets else { return }
                            // Once the inspector has the row on screen, which the popover is anchored to.
                            try? await Task.sleep(for: .milliseconds(300))
                            isShown = true
                        }
                        .popover(isPresented: $isShown, arrowEdge: .leading) {
                            ClosetsList(room: room, layout: layout, canChange: model.canEditClosets) { closetID in
                                changing = model.selectedRoom.map { (slug: $0, closetID: closetID) }
                                isShown = false
                            }
                            .onDisappear {
                                guard let (slug, closetID) = changing else { return }
                                changing = nil
                                model.openClosetSheet(changing: closetID, ofRoom: slug)
                            }
                        }
                }
            }
            InspectorRow(title: closets.isEmpty ? "Closets" : "", showsDivider: closets.isEmpty) {
                Button("Add a Closet…") { model.openClosetSheet() }
                    .controlSize(.small)
                    .disabled(!model.canEditClosets)
                    .help(ClosetText.addHelp)
            }
        }
    }

    /// Each closet of a room: its title, its size and doors, and how many of the layout's items stand in it, with
    /// Change….
    struct ClosetsList: View {
        let room: Room
        let layout: AtelierCore.Layout
        var canChange = true
        let change: @MainActor (String) -> Void

        var body: some View {
            let counts = ClosetsList.counts(layout, in: room)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(room.closets ?? [], id: \.id) { closet in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ClosetText.title(closet)).font(.callout.weight(.medium))
                            Text(ClosetText.detail(closet, in: room)).font(.caption)
                            Text(ClosetText.holds(closet, items: counts[closet.id] ?? 0))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button("Change…") { change(closet.id) }
                            .controlSize(.small)
                            .disabled(!canChange)
                            .accessibilityLabel("Change \(ClosetText.title(closet))")
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 220, alignment: .leading)
        }

        /// The layout's items in each closet, by the closet's ID.
        static func counts(_ layout: AtelierCore.Layout, in room: Room) -> [String: Int] {
            Dictionary(
                ClosetRegions.split(layout, in: room).closets.map { ($0.closetID, $0.items.count) },
                uniquingKeysWith: +)
        }
    }

    /// Attach to a Room as a Closet… (decision 1323): the rooms this one opens into, what becomes of its built-ins there
    /// with those of its plan to choose from (decision 1818), whether to remove this one too, and what stays behind when
    /// it is kept.
    struct ClosetAttachSheet: View {
        let model: StudioModel
        let request: ClosetAttachRequest
        @State private var parentSlug: String?
        @State private var removesRoom: Bool
        /// The plan's built-ins to bring in besides the room's own: none until the owner checks one, since the room was
        /// left without them.
        @State private var chosen: Set<String> = []

        init(model: StudioModel, request: ClosetAttachRequest) {
            self.model = model
            self.request = request
            let first = request.candidates.first?.parentSlug
            _parentSlug = State(initialValue: first)
            _removesRoom = State(initialValue: Self.removesByDefault(request, to: first))
        }

        /// Whether the room goes too unless the owner says otherwise: not when a built-in of it would stay behind.
        static func removesByDefault(_ request: ClosetAttachRequest, to parentSlug: String?) -> Bool {
            let left = parentSlug.flatMap { request.builtIns[$0]?.left } ?? []
            return HouseClosetAttach.removesByDefault(request.contents, left: left)
        }

        private var builtIns: HouseClosetAttach.BuiltIns {
            parentSlug.flatMap { request.builtIns[$0] } ?? HouseClosetAttach.BuiltIns()
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(ClosetText.attachQuestion(request.name)).font(.headline)
                if request.candidates.isEmpty {
                    Text(ClosetText.noAdjoiningRoom).fixedSize(horizontal: false, vertical: true)
                } else {
                    Picker("Room", selection: $parentSlug) {
                        ForEach(request.candidates, id: \.parentSlug) { candidate in
                            Text(candidate.parentName).tag(Optional(candidate.parentSlug))
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    .onChange(of: parentSlug) {
                        chosen = []
                        removesRoom = Self.removesByDefault(request, to: parentSlug)
                    }
                    if let offered = builtIns.offered {
                        VStack(alignment: .leading, spacing: 5) {
                            SectionHeading(ClosetText.alsoInItsPlan)
                            ScrollView {
                                VStack(alignment: .leading, spacing: 5) {
                                    ClosetFeatureRows(features: offered, chosen: chosen) { ids, included in
                                        if included { chosen.formUnion(ids) } else { chosen.subtract(ids) }
                                    }
                                }
                                .font(.callout)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 200)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(ClosetText.alsoRemove(request.name), isOn: $removesRoom)
                        Text(ClosetText.contents(request.contents)).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(ClosetText.builtIns(builtIns), id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let finishes = ClosetText.finishesNotKept(request.contents.finishes) {
                        Text(finishes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !removesRoom {
                        Text(ClosetText.itemsStay)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.closetAttachRequest = nil }
                        .keyboardShortcut(.cancelAction)
                    if let candidate = request.candidates.first(where: { $0.parentSlug == parentSlug }) {
                        Button("Attach") {
                            let removing = removesRoom
                            let chosen = chosen
                            Task {
                                await model.attachRoomAsCloset(
                                    request, to: candidate, removingRoom: removing, features: chosen)
                            }
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
            .frame(width: builtIns.offered == nil ? 400 : 460)
        }
    }
#endif
