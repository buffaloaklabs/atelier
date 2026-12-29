#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Add a Closet… and Change… (decision 1440): a name, the door a new closet stands behind, the closet's four lengths
    /// and its ceiling, drawn dashed over the plan, and on a small plan of the sheet's own, as they are typed. The logic
    /// and every word are `ClosetForm`'s and `ClosetText`'s.
    struct ClosetSheet: View {
        let model: StudioModel
        let state: StudioModel.ClosetSheetState
        @State private var form: ClosetForm
        @State private var isRemoving = false
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, state: StudioModel.ClosetSheetState) {
            self.model = model
            self.state = state
            _form = State(initialValue: ClosetSheet.form(for: state))
        }

        /// The form the sheet opens with.
        static func form(for state: StudioModel.ClosetSheetState) -> ClosetForm {
            if let closet = state.closetID.flatMap({ state.room.closet($0) }) {
                return .changing(closet, in: state.room)
            }
            return .adding(to: state.room, behind: state.openingID, onWall: state.wallID)
        }

        /// `form` with the door `openingID`, or a new one for `nil`: the closet is as wide as suits the door again, and
        /// everything else typed stays.
        static func form(_ form: ClosetForm, behind openingID: String?, in room: Room) -> ClosetForm {
            let start = ClosetForm.adding(to: room, behind: openingID, onWall: nil)
            var changed = form
            changed.door = start.door
            changed.left = start.left
            changed.width = start.width
            return changed
        }

        /// `form` with its new door centered on the wall `wallID`; unchanged for a door the room has.
        static func form(_ form: ClosetForm, onWall wallID: String, in room: Room) -> ClosetForm {
            guard case .new(_, _, let width) = form.door, let wall = room.wall(wallID) else { return form }
            var changed = form
            let offset = max((wall.length - (width.value ?? Closet.standardNewDoorWidth)) / 2, 0)
            changed.door = .new(wallID: wallID, offset: LengthEntry(offset), width: width)
            return changed
        }

        private var room: Room { state.room }

        var body: some View {
            let problem = form.problem(in: room)
            FittedSheet {
                // The sheet stands over the middle of the plan, where most rooms' closets are (decision 1548).
                ClosetSheetPlan(room: room, closet: state.preview, door: state.previewDoor)
                    .frame(width: 280)
            } content: {
                fields(problem: problem)
            } buttons: {
                Group {
                    Button("Cancel", role: .cancel) { model.closeClosetSheet() }
                        .keyboardShortcut(.cancelAction)
                    Button(state.closetID == nil ? "Add" : "Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(problem != nil || !model.canEditClosets)
                }
                .disabled(model.isAnswering)
            } leading: {
                removeButton.disabled(model.isAnswering)
            }
            .frame(width: 700)
            .onChange(of: form, initial: true) {
                model.closetSheet?.refusal = nil
                model.previewCloset(form)
            }
            .onChange(of: state.room) { model.previewCloset(form) }
        }

        private func fields(problem: String?) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(ClosetText.sheetTitle(changing: state.closetID.flatMap { room.closet($0) }))
                    .font(.headline)
                    .foregroundStyle(colors.text)
                HStack {
                    Text("Name").font(.callout)
                    Spacer()
                    TextField("Name", text: $form.name, prompt: Text("Optional")).labelsHidden().frame(width: 200)
                }
                if state.closetID == nil { doorFields }
                if form.isRectangle {
                    length("Width", $form.width)
                    length("Depth", $form.depth)
                    if let note = form.depthNote(in: room) { self.note(note) }
                    length("Left of the door", $form.left)
                    note(ClosetText.leftNote)
                    length("Wall thickness", $form.wall)
                } else {
                    note(ClosetText.notARectangle)
                }
                length("Ceiling", $form.ceiling)
                if let reason = problem ?? state.refusal {
                    Text(reason)
                        .font(.callout)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let closet = changed, state.heldItems > 0 { note(ClosetText.holdsItems(closet, state.heldItems)) }
            }
        }

        /// The closet being changed; `nil` while adding.
        private var changed: Closet? { state.closetID.flatMap { room.closet($0) } }

        /// Takes the closet out, on the terms the room's FILL IN list has (decision 2066).
        @ViewBuilder private var removeButton: some View {
            if let closet = changed {
                Button(ClosetText.removeButton, role: .destructive) { isRemoving = true }
                    .disabled(state.heldItems > 0 || !model.canEditClosets)
                    .confirmationDialog(ClosetText.removeQuestion(closet), isPresented: $isRemoving) {
                        Button("Remove", role: .destructive) {
                            Task { await model.saveCloset(.removeCloset(closetID: closet.id)) }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(ClosetText.removeNote(closet))
                    }
            }
        }

        private func save() {
            guard let answer = form.answer(in: room) else { return }
            Task { await model.saveCloset(answer) }
        }

        // MARK: The door

        /// The door a new closet stands behind, and where a new one goes.
        @ViewBuilder private var doorFields: some View {
            choice("Door", selection: door) {
                ForEach(ClosetForm.freeDoors(in: room), id: \.id) { opening in
                    Text(ClosetText.doorChoice(opening)).tag(Optional(opening.id))
                }
                Text("New closet door…").tag(String?.none)
            }
            if case .new(let wallID, _, _) = form.door {
                choice(
                    "Wall",
                    selection: Binding(
                        get: { wallID }, set: { form = ClosetSheet.form(form, onWall: $0, in: room) })
                ) {
                    ForEach(room.walls, id: \.id) { wall in
                        Text("\(wall.id) · \(Length.feetAndInches(wall.length))").tag(wall.id)
                    }
                }
                length(DoorText.fromWallStart, newDoor(\.offset))
                note(DoorText.wallSide)
                length("Door width", newDoor(\.width))
                if let note = form.newDoorNote(in: room) { self.note(note) }
                if let note = form.blockedDoorNote(in: room) { self.note(note) }
            }
        }

        private var door: Binding<String?> {
            Binding(
                get: { if case .existing(let openingID) = form.door { openingID } else { nil } },
                set: { form = ClosetSheet.form(form, behind: $0, in: room) })
        }

        private struct NewDoorEntries {
            var offset: LengthEntry
            var width: LengthEntry
        }

        /// One of a new door's two lengths.
        private func newDoor(_ entry: WritableKeyPath<NewDoorEntries, LengthEntry>) -> Binding<LengthEntry> {
            Binding(
                get: {
                    guard case .new(_, let offset, let width) = form.door else { return LengthEntry(0) }
                    return NewDoorEntries(offset: offset, width: width)[keyPath: entry]
                },
                set: {
                    guard case .new(let wallID, let offset, let width) = form.door else { return }
                    var entries = NewDoorEntries(offset: offset, width: width)
                    entries[keyPath: entry] = $0
                    form.door = .new(wallID: wallID, offset: entries.offset, width: entries.width)
                })
        }

        // MARK: Fields

        private func length(_ title: String, _ entry: Binding<LengthEntry>) -> some View {
            HStack {
                Text(title).font(.callout)
                Spacer()
                TextField(title, text: entry.text).labelsHidden().frame(width: 100)
            }
        }

        /// A menu whose title and control stand where a length's do.
        private func choice<Value: Hashable, Choices: View>(
            _ title: String, selection: Binding<Value>, @ViewBuilder choices: () -> Choices
        ) -> some View {
            HStack {
                Text(title).font(.callout)
                Spacer()
                Picker(title, selection: selection, content: choices).labelsHidden().fixedSize()
            }
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The closet sheet's own small plan: the room as it is, fitted with the closet the fields describe, which is drawn
    /// as it is over the plan (decision 1548).
    struct ClosetSheetPlan: View {
        let room: Room
        let closet: Closet?
        let door: NewClosetDoor?
        @State private var scene: PlanScene?

        /// The room alone, without text or annotations.
        static func scene(of room: Room) -> PlanScene {
            PlanSceneBuilder.build(room: room, layout: nil, report: nil, options: StudioModel.annotationPlanOptions)
        }

        /// The part of `scene` shown: the room and its closets with `closet`, and a margin for the walls.
        static func region(of scene: PlanScene, room: Room, closet: Closet?) -> PlanScene.Rect? {
            guard let frame = scene.frame else { return nil }
            let corners = room.outline + (room.closets ?? []).flatMap(\.outline) + (closet?.outline ?? [])
            let points = corners.filter(\.isFinite).map(frame.scenePoint)
            guard let first = points.first else { return nil }
            let bounds = points.dropFirst().reduce(
                PlanScene.Rect(minX: first.x, minY: first.y, maxX: first.x, maxY: first.y)
            ) {
                $0.union(PlanScene.Rect(minX: $1.x, minY: $1.y, maxX: $1.x, maxY: $1.y))
            }
            return bounds.expanded(by: PlanScene.wallThickness * 2)
        }

        var body: some View {
            GeometryReader { geometry in
                if let scene {
                    let region = ClosetSheetPlan.region(of: scene, room: room, closet: closet)
                    ZStack {
                        PlanCanvas(scene: scene, detail: .thumbnail, region: region)
                        ClosetPreview(
                            closet: closet, door: door, room: room,
                            mapping: PlanMapping(scene: scene, size: geometry.size, region: region))
                    }
                }
            }
            .frame(minHeight: 280)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Plan of the room with the closet")
            .onChange(of: room, initial: true) { scene = ClosetSheetPlan.scene(of: room) }
        }
    }

    /// What the closet sheet's fields describe, over the plan and in the sheet, and never by the renderer (decision
    /// 1440): the closet's outline dashed in the accent, and a new door as a solid bar on its wall.
    struct ClosetPreview: View {
        let closet: Closet?
        let door: NewClosetDoor?
        let room: Room
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            ZStack {
                Path { path in
                    let corners = (closet?.outline ?? []).compactMap(mapping.viewPoint)
                    guard corners.count > 2 else { return }
                    path.addLines(corners)
                    path.closeSubpath()
                }
                .stroke(colors.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                Path { path in
                    let ends = ClosetPreview.ends(of: door, in: room).compactMap(mapping.viewPoint)
                    guard ends.count == 2 else { return }
                    path.addLines(ends)
                }
                .stroke(colors.accent, style: StrokeStyle(lineWidth: 5))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        /// The new door's two ends on its wall, in room meters; none without a door or its wall.
        static func ends(of door: NewClosetDoor?, in room: Room) -> [Vec2] {
            guard let door, let wall = room.wall(door.wallID) else { return [] }
            return [door.offset, door.offset + door.width].map { wall.start + wall.segment.direction * $0 }
        }
    }
#endif
