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
                    .contentShape(Rectangle())
                    .onTapGesture { select(proposal.foundIndex) }
            }
        }
    }

    /// Attach to…: the rooms a found room can be a closet of. One in the house takes it at once; one still pending opens
    /// its own Add sheet with this closet checked.
    struct AttachToMenu: View {
        let model: StudioModel
        let index: Int
        /// Opens the Add sheet of the found room at this index.
        let add: (Int) -> Void

        var body: some View {
            let targets = model.attachTargets(forFound: index)
            if !targets.isEmpty {
                Menu("Attach to…") {
                    ForEach(targets, id: \.parentIndex) { target in
                        Button(target.parentName) {
                            if let slug = target.slug {
                                Task { await model.attachFoundRoom(index, toRoom: slug) }
                            } else {
                                model.checkCloset(of: target)
                                add(target.parentIndex)
                            }
                        }
                    }
                }
                .disabled(model.isAnswering)
            }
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
                ForEach(adjoining.indices, id: \.self) { position in
                    Toggle(
                        AddRoomClosets.label(adjoining[position], in: record, parent: found.room),
                        isOn: Binding(
                            get: { model.checkedClosets(forFound: index).contains(position) },
                            set: { model.setCloset(position, checked: $0, forFound: index) }))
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

        /// A recognized closet reads "Closet · …"; another room its doors open into, by its name.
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

    /// Attach to a Room as a Closet… (decision 1323): the rooms this one opens into, whether to remove this one too, and
    /// what stays behind when it is kept.
    struct ClosetAttachSheet: View {
        let model: StudioModel
        let request: ClosetAttachRequest
        @State private var parentSlug: String?
        @State private var removesRoom: Bool

        init(model: StudioModel, request: ClosetAttachRequest) {
            self.model = model
            self.request = request
            _parentSlug = State(initialValue: request.candidates.first?.parentSlug)
            _removesRoom = State(initialValue: HouseClosetAttach.removesByDefault(request.contents))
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
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(ClosetText.alsoRemove(request.name), isOn: $removesRoom)
                        Text(ClosetText.contents(request.contents)).font(.caption).foregroundStyle(.secondary)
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
                            Task { await model.attachRoomAsCloset(request, to: candidate, removingRoom: removing) }
                        }
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
            .frame(width: 400)
        }
    }
#endif
