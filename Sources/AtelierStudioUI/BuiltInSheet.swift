#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Add a Built-In… and a built-in's Change… (decisions 1730 to 1733): what it is, where it stands and its size, drawn
    /// on a small plan of the sheet's own as they are typed, with Remove…. The logic and every word are `BuiltInDraft`'s
    /// and `BuiltInText`'s.
    struct BuiltInSheet: View {
        let model: StudioModel
        let state: StudioModel.BuiltInSheetState
        @State private var draft: BuiltInDraft?
        /// What the fields opened with, so a change begun is not lost to another choice.
        @State private var opened: BuiltInDraft?
        @State private var isRemoving = false
        @Environment(\.studioColors) private var colors
        @Environment(\.launchQuestion) private var launchQuestion

        init(model: StudioModel, state: StudioModel.BuiltInSheetState) {
            self.model = model
            self.state = state
            let draft = state.draft
            _draft = State(initialValue: draft)
            _opened = State(initialValue: draft)
        }

        private var room: Room { state.room }
        /// The closet a stored built-in stands in.
        private var closet: Closet? { state.featureIDs.first.flatMap(room.closet(holding:)) }

        /// What the layouts are checked for, again when any of it changes.
        private struct Check: Equatable {
            var answer: RoomAnswer?
            var room: Room
        }

        var body: some View {
            let answer = draft?.answer(in: room)
            FittedSheet {
                BuiltInSheetPlan(
                    room: room, changing: state.featureIDs, features: draft?.features(in: room) ?? [],
                    wallIDs: BuiltInSheet.wallIDs(of: draft), closetID: draft?.closetID
                )
                .frame(width: 300)
            } content: {
                fields(answer: answer)
            } buttons: {
                buttons(answer: answer)
            } leading: {
                removeButton
            }
            .frame(width: 730)
            .onChange(of: draft) { model.builtInSheet?.refusal = nil }
            .onChange(of: state.featureIDs) {
                draft = state.draft
                opened = draft
            }
            .task(id: Check(answer: answer, room: room)) {
                // A length half typed is not worth checking each layout for.
                if state.layouts != nil { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                await model.checkBuiltIns(answer)
            }
            // Once the layouts are read, as the button waits for them.
            .onChange(of: state.layouts == nil, initial: true) { _, isReading in
                if launchQuestion == .removal, !isReading, !state.featureIDs.isEmpty { isRemoving = true }
            }
        }

        /// The walls the fields measure from, marked on the plan.
        static func wallIDs(of draft: BuiltInDraft?) -> [String] {
            switch draft {
            case .one(let form)?:
                switch form.place {
                case .wall(let id, _): [id]
                case .free(let sides): sides.map(\.wallID)
                }
            case .several(let form)?: form.wallID.map { [$0] } ?? []
            case nil: []
            }
        }

        private func isChecked(_ answer: RoomAnswer?) -> Bool { answer == nil || state.checked == answer }

        /// The layouts that would newly fail a hard rule, once `answer` is checked.
        private func failing(_ answer: RoomAnswer?) -> [String] {
            answer != nil && isChecked(answer) ? state.failing : []
        }

        private func fields(answer: RoomAnswer?) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(BuiltInText.sheetTitle(changing: state.featureIDs))
                    .font(.headline)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                if let closet { note(BuiltInText.standsIn(closet)) }
                choices
                switch draft {
                case .one(let form)?: one(form)
                case .several(let form)?: several(form)
                case nil: callout(BuiltInText.closetUnreadable)
                }
                ForEach(draft?.notes(in: room) ?? [], id: \.self) { note($0) }
                if let reason = draft?.problem(in: room) ?? BuiltInText.fails(failing(answer)) { callout(reason) }
                if let refusal = state.refusal { callout(refusal) }
                if !isChecked(answer) { note(BuiltInText.checking) }
                if let faced = BuiltInText.faced(by: state.facing) { note(faced) }
            }
        }

        // MARK: Which

        @ViewBuilder private var choices: some View {
            let choices = BuiltInChoice.choices(for: state.rowFeatureIDs, in: room)
            if choices.count > 1 {
                choice(
                    "Change",
                    selection: Binding(
                        get: { state.featureIDs }, set: { model.builtInSheet?.featureIDs = $0 })
                ) {
                    ForEach(choices) { Text($0.label).tag($0.featureIDs) }
                }
                .disabled(draft != opened)
                if draft != opened { note(BuiltInText.finishFirst) }
            }
        }

        // MARK: One built-in

        private func edit(_ change: (inout BuiltInForm) -> Void) {
            guard case .one(var form) = draft else { return }
            change(&form)
            draft = .one(form)
        }

        private func entry(_ form: BuiltInForm, _ path: WritableKeyPath<BuiltInForm, LengthEntry>) -> Binding<String> {
            Binding(get: { form[keyPath: path].text }, set: { text in edit { $0[keyPath: path].text = text } })
        }

        /// Where a new one goes, in a room with a closet that can take one (decision 1814).
        @ViewBuilder private func place(_ form: BuiltInForm) -> some View {
            let closets = form.stored == nil ? room.closetsForBuiltIns : []
            if !closets.isEmpty {
                choice(
                    BuiltInText.place,
                    selection: Binding(get: { form.closetID }, set: { id in edit { $0.setCloset(id, in: room) } })
                ) {
                    Text(BuiltInText.theRoom).tag(String?.none)
                    ForEach(closets, id: \.id) { Text(ClosetText.title($0)).tag(Optional($0.id)) }
                }
            }
        }

        @ViewBuilder private func one(_ form: BuiltInForm) -> some View {
            place(form)
            choice(
                "Kind",
                selection: Binding(get: { form.kind }, set: { kind in edit { $0.setKind(kind, in: room) } })
            ) {
                ForEach(form.kinds, id: \.self) { Text(BuiltInText.kind($0)).tag($0) }
            }
            choice(
                "Wall",
                selection: Binding(get: { form.wallID }, set: { id in edit { $0.setWall(id, in: room) } })
            ) {
                ForEach(room.space(inCloset: form.closetID)?.walls ?? [], id: \.id) {
                    Text(BuiltInText.wall($0, inCloset: form.closetID)).tag(Optional($0.id))
                }
                Text(BuiltInText.noWall).tag(String?.none)
            }
            switch form.place {
            case .wall(let id, let offset):
                length(
                    DoorText.fromWallStart,
                    Binding(
                        get: { offset.text },
                        set: { text in
                            var changed = offset
                            changed.text = text
                            edit { $0.place = .wall(wallID: id, offset: changed) }
                        }))
                note(BuiltInText.wallSide(inCloset: form.closetID))
            case .free(let sides):
                ForEach(sides.indices, id: \.self) { index in
                    length(
                        BuiltInText.fromWall(sides[index].wallID, inCloset: form.closetID),
                        Binding(
                            get: { sides[index].distance.text },
                            set: { text in
                                var changed = sides
                                changed[index].distance.text = text
                                edit { $0.place = .free(changed) }
                            }))
                }
                HStack(alignment: .firstTextBaseline) {
                    if !sides.isEmpty { note(BuiltInText.nearSideNote) }
                    Spacer()
                    Button("Turn a Quarter") { edit { $0.turnQuarter() } }
                        .controlSize(.small)
                }
            }
            length("Width", entry(form, \.width))
            length("Depth", entry(form, \.depth))
            length("Height", entry(form, \.height))
            length("Above the floor", entry(form, \.bottom))
            Toggle(
                "Furniture can't stand there",
                isOn: Binding(get: { form.blocksFloor }, set: { blocks in edit { $0.blocksFloor = blocks } })
            )
            .font(.callout)
        }

        // MARK: Several

        private func editSet(_ change: (inout BuiltInSetForm) -> Void) {
            guard case .several(var form) = draft else { return }
            change(&form)
            draft = .several(form)
        }

        private func shared(
            _ title: String, _ form: BuiltInSetForm, _ path: WritableKeyPath<BuiltInSetForm, SharedLengthEntry>
        ) -> some View {
            length(
                title,
                Binding(
                    get: { form[keyPath: path].text }, set: { text in editSet { $0[keyPath: path].text = text } }),
                prompt: form[keyPath: path].original == nil ? BuiltInText.several : nil)
        }

        @ViewBuilder private func several(_ form: BuiltInSetForm) -> some View {
            shared("Depth", form, \.depth)
            shared("Height", form, \.height)
            shared("Above the floor", form, \.bottom)
            note(BuiltInText.severalNote)
            if form.wallID == nil {
                note(BuiltInText.severalWallsNote)
            } else {
                length(
                    "Move along the wall",
                    Binding(get: { form.move.text }, set: { text in editSet { $0.move.text = text } }))
                choice(
                    "Toward",
                    selection: Binding(
                        get: { form.movesLeft }, set: { isLeft in editSet { $0.movesLeft = isLeft } })
                ) {
                    Text("The left").tag(true)
                    Text("The right").tag(false)
                }
                note(BuiltInText.wallSide(inCloset: form.closetID))
            }
        }

        // MARK: Buttons

        @ViewBuilder private var removeButton: some View {
            if !state.featureIDs.isEmpty {
                Button(BuiltInText.removeTitle(state.featureIDs.count), role: .destructive) { isRemoving = true }
                    .disabled(
                        !state.facing.isEmpty || state.layouts == nil || !model.canEditBuiltIns || model.isAnswering
                    )
                    .confirmationDialog(
                        BuiltInText.removeQuestion(state.featureIDs, closet: closet), isPresented: $isRemoving
                    ) {
                        Button("Remove", role: .destructive) {
                            save(BuiltInChanges.removal(of: state.featureIDs, in: room))
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        let note = BuiltInText.removeNote(
                            state.featureIDs.compactMap(room.placedFeature),
                            layoutCount: state.layouts?.count ?? 0)
                        let strands = BuiltInText.strands(
                            BuiltInChanges.standing(
                                on: state.featureIDs, in: room, layouts: state.layouts ?? []),
                            count: state.featureIDs.count)
                        Text([strands, note].compactMap(\.self).joined(separator: " "))
                    }
            }
        }

        private func buttons(answer: RoomAnswer?) -> some View {
            Group {
                Button("Cancel", role: .cancel) { model.closeBuiltInSheet() }
                    .keyboardShortcut(.cancelAction)
                Button(
                    !failing(answer).isEmpty ? BuiltInText.saveAnyway : state.featureIDs.isEmpty ? "Add" : "Save"
                ) {
                    if let answer { save(answer) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(answer == nil || !isChecked(answer) || !model.canEditBuiltIns)
            }
            .disabled(model.isAnswering)
        }

        private func save(_ answer: RoomAnswer) {
            Task { await model.saveBuiltIns(answer) }
        }

        // MARK: Fields

        private func length(_ title: String, _ text: Binding<String>, prompt: String? = nil) -> some View {
            HStack {
                Text(title).font(.callout)
                Spacer()
                TextField(title, text: text, prompt: prompt.map { Text($0) }).labelsHidden().frame(width: 100)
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

        private func callout(_ text: String) -> some View {
            Text(text)
                .font(.callout)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The sheet's own small plan: the room without the built-ins being changed, those as the fields describe them in the
    /// accent, dashed for one that hangs, and the walls the fields measure from.
    struct BuiltInSheetPlan: View {
        let room: Room
        let changing: [String]
        let features: [FixedFeature]
        let wallIDs: [String]
        /// The closet those walls are of; `nil` for the room's own.
        var closetID: String?
        @State private var scene: PlanScene?
        @Environment(\.studioColors) private var colors

        /// What the scene is drawn from.
        private struct Drawn: Equatable {
            var room: Room
            var changing: [String]
        }

        /// The room without the features `ids`, without text or annotations.
        static func scene(of room: Room, without ids: [String]) -> PlanScene {
            var rest = room
            rest.fixedFeatures.removeAll { ids.contains($0.id) }
            for index in (rest.closets ?? []).indices {
                rest.closets?[index].fixedFeatures?.removeAll { ids.contains($0.id) }
            }
            return ClosetSheetPlan.scene(of: rest)
        }

        var body: some View {
            GeometryReader { geometry in
                if let scene {
                    let region = ClosetSheetPlan.region(of: scene, room: room, closet: nil)
                    let mapping = PlanMapping(scene: scene, size: geometry.size, region: region)
                    ZStack {
                        PlanCanvas(scene: scene, detail: .thumbnail, region: region)
                        ForEach(wallIDs.compactMap { room.space(inCloset: closetID)?.wall($0) }, id: \.id) {
                            WallHighlight(wall: $0, mapping: mapping)
                        }
                        ForEach(features, id: \.id) { feature in
                            let outline = Path { path in
                                path.addLines(feature.footprint.corners.compactMap(mapping.viewPoint))
                                path.closeSubpath()
                            }
                            outline.fill(colors.accent.opacity(feature.hangs ? 0.1 : 0.25))
                            outline.stroke(
                                colors.accent,
                                style: StrokeStyle(
                                    lineWidth: 2, dash: FeatureHighlight.dash(isOverhead: feature.hangs)))
                        }
                    }
                }
            }
            .frame(minHeight: 300)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Plan of the room with the built-in where the fields place it")
            .onChange(of: Drawn(room: room, changing: changing), initial: true) {
                scene = BuiltInSheetPlan.scene(of: room, without: changing)
            }
        }
    }
#endif
