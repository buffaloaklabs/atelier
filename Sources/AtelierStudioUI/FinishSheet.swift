#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// A finish's color as a small rounded swatch, bordered so a white wall still shows (decision 768); with a
    /// thumbnail, the finish's image in its place, turned as it lies (decision 826).
    struct FinishChip: View {
        let color: LabColor?
        var size: CGFloat = 14
        var thumbnail: CGImage?
        var quarterTurns = 0
        /// Several finishes together: dots in the chip, and none of their colors (decision 1377).
        var isMixed = false
        @Environment(\.studioColors) private var colors

        var body: some View {
            RoundedRectangle(cornerRadius: 3)
                .fill(color.map(FinishChip.swatch) ?? Color.clear)
                .overlay {
                    if let thumbnail {
                        Image(decorative: thumbnail, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .rotationEffect(.degrees(Double(90 * quarterTurns)))
                            .croppedThumbnail(width: size, height: size, cornerRadius: 3)
                    }
                }
                .overlay {
                    // The border's gray vanishes on a selected row, and a mixed chip has no fill to show its shape.
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(isMixed ? colors.secondaryText : colors.border, lineWidth: 1)
                    if isMixed {
                        Image(systemName: "ellipsis").font(.system(size: size * 0.6)).foregroundStyle(
                            colors.secondaryText)
                    } else if color == nil, thumbnail == nil {
                        // No finish: a slash through an empty chip.
                        Path { path in
                            path.move(to: CGPoint(x: size - 3, y: 3))
                            path.addLine(to: CGPoint(x: 3, y: size - 3))
                        }
                        .stroke(colors.secondaryText, lineWidth: 1)
                    }
                }
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }

        /// The color on screen: its sRGB value, approximate as `FinishText.approximate` says.
        static func swatch(_ color: LabColor) -> Color {
            let srgb = color.srgb
            return Color(.sRGB, red: srgb.red, green: srgb.green, blue: srgb.blue)
        }
    }

    /// The finish sheet (decision 768): the room's floor, walls or built-ins, or the layout's proposal for its floor or
    /// walls. One form edits a finish's kind, its color as L*a*b*, hex or a photo's sample, its name and its LRV, and an
    /// image, for the walls (decision 826) and the floor (decision 1190), stretched or tiled from a product page
    /// (`TileArea`). For walls a list of every wall by ID and length sits beside it, the walls' own finish first;
    /// selecting a wall's row highlights it on the plan, and the wall is "Same as the walls" until given its own. For a
    /// built-in, a list of how far the finish reaches stands in that list's place and the form takes no image (decision
    /// 1377, `BuiltInFinishDraft`). Save is off while a form holds a mistake, which shows under it, and while an
    /// image is being stored for one (decision 1947). One Save is one change: one answer for the room, one undoable step
    /// for the layout.
    struct FinishSheet: View {
        let model: StudioModel
        let state: FinishSheetState
        let room: Room
        @Environment(\.studioColors) private var colors
        /// How tall the sheet may be.
        @Environment(\.sheetRoom) private var sheetRoom

        /// What the sheet starts from: the room's finishes or the layout's proposal.
        private var start: RoomSurfaces? { state.start }

        /// The sheet's state as it stands; the forms are in it so a save that does not land keeps them (decision 1848).
        private var current: FinishSheetState {
            model.finishSheet.flatMap { $0.id == state.id ? $0 : nil } ?? state
        }

        private var floor: FinishForm? {
            get { current.draft.floor }
            nonmutating set { change { $0.floor = newValue } }
        }

        private var walls: FinishForm? {
            get { current.draft.walls }
            nonmutating set { change { $0.walls = newValue } }
        }

        private var own: [String: FinishForm] {
            get { current.draft.own }
            nonmutating set { change { $0.own = newValue } }
        }

        /// Changes the forms; a sheet closed since takes nothing.
        private func change(_ change: (inout SurfaceFinishDraft) -> Void) {
            guard model.finishSheet?.id == state.id, var draft = model.finishSheet?.draft else { return }
            change(&draft)
            model.finishSheet?.draft = draft
        }

        /// The surfaces the forms make, the walls' entries in the room's wall order; `nil` when nothing is set. The
        /// first mistake with its row's name when a form holds one.
        static func surfaces(
            floor: FinishForm?, walls: FinishForm?, own: [String: FinishForm], room: Room
        ) -> Result<RoomSurfaces?, FinishSheetError> {
            func made(_ form: FinishForm?, _ row: String) -> Result<SurfaceFinish?, FinishSheetError> {
                guard let form else { return .success(nil) }
                return form.finish().map { Optional($0) }.mapError { FinishSheetError(row: row, error: $0) }
            }
            do throws(FinishSheetError) {
                let floor = try made(floor, "Floor").get()
                let walls = try made(walls, "Walls").get()
                var entries: [WallFinish] = []
                for wall in room.walls {
                    if let finish = try made(own[wall.id], wall.id).get() {
                        entries.append(WallFinish(wallID: wall.id, finish: finish))
                    }
                }
                let surfaces = RoomSurfaces(floor: floor, walls: walls, wallFinishes: entries)
                return .success(surfaces.isEmpty ? nil : surfaces)
            } catch {
                return .failure(error)
            }
        }

        /// What Save writes for the floor's or the walls' sheet: the forms' finishes, the other surface as the sheet's
        /// `start` has it. A built-in's finish is saved apart, so only a mistake in its form shows here.
        static func result(of state: FinishSheetState, room: Room) -> Result<RoomSurfaces?, FinishSheetError> {
            let draft = state.draft
            var kept = state.start ?? RoomSurfaces()
            switch state.surface {
            case .floor:
                return surfaces(floor: draft.floor, walls: nil, own: [:], room: room).map { made in
                    kept.floor = made?.floor
                    return kept.isEmpty ? nil : kept
                }
            case .walls:
                return surfaces(floor: nil, walls: draft.walls, own: draft.own, room: room).map { made in
                    kept.walls = made?.walls
                    kept.wallFinishes = made?.wallFinishes ?? []
                    return kept.isEmpty ? nil : kept
                }
            case .builtIns:
                guard let builtIn = state.builtIn else { return .success(state.start) }
                return builtIn.finish().map { _ in state.start }
                    .mapError { FinishSheetError(row: title(of: state), error: $0) }
            }
        }

        private var result: Result<RoomSurfaces?, FinishSheetError> { FinishSheet.result(of: current, room: room) }

        private var title: String { FinishSheet.title(of: state) }

        private static func title(of state: FinishSheetState) -> String {
            switch (state.target, state.surface) {
            case (.room, .floor): "Floor"
            case (.room, .walls): "Walls"
            case (.layout, .floor): "Proposed Floor"
            case (.layout, .walls): "Proposed Walls"
            case (_, .builtIns): "Built-Ins"
            }
        }

        /// The tallest the editor grows before it scrolls, in points: the sheet with its title, notes and buttons
        /// fits the window's default 900-point height.
        static let maximumEditorHeight: CGFloat = 620

        /// What an unset finish reads: the room has none, or the layout proposes none.
        private var unsetText: String { state.target == .room ? "Not set" : FinishText.proposed(nil, room: nil) }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline).foregroundStyle(colors.text)
                HStack(alignment: .top, spacing: 14) {
                    switch state.surface {
                    case .floor: EmptyView()
                    case .walls: column(wallList, width: 220)
                    case .builtIns: column(scopeList.disabled(state.isSaving), width: 280)
                    }
                    // The tile area makes the editor taller than a window: it scrolls past `maximumEditorHeight`, the
                    // walls' list staying put, so Save and Cancel stay on screen (decision 1192). The padding leaves
                    // room for a scroller beside the editor.
                    ScrollView(.vertical) {
                        // The points around it keep a field's border and focus ring from being cut off.
                        editor.disabled(state.isSaving).frame(width: 330, alignment: .topLeading)
                            .padding(.vertical, 2)
                            .padding(.leading, 2)
                            .padding(.trailing, 16)
                    }
                    .frame(maxHeight: Self.maximumEditorHeight)
                }
                Text(FinishText.approximate)
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                Text(FinishText.nixHint)
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                if case .failure(let error) = result {
                    Text(error.description)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                KeptSheetButtons(
                    isSaving: state.isSaving, refusal: state.refusal, canSave: canSave,
                    waiting: current.isStoringImage ? TileText.saveWaits : nil,
                    cancel: { model.dismissFinishSheet() }, save: { model.saveOpenFinishSheet() })
            }
            .frame(width: width, alignment: .topLeading)
            .padding(20)
            // In a short window the list, the plan and the editor give up height, never the buttons (decision 2085).
            .frame(maxHeight: sheetRoom)
            .interactiveDismissDisabled(state.isSaving)
            // However the sheet goes, a page its tile area read leaves no files behind (decision 1190).
            .onDisappear { model.discardSurfaceReadInBackground() }
        }

        /// The width of the editor with the list beside it, so a refusal wraps rather than widening the sheet.
        private var width: CGFloat {
            switch state.surface {
            case .floor: 348
            case .walls: 582
            case .builtIns: 642
            }
        }

        private var canSave: Bool {
            guard case .success = result, !current.isStoringImage else { return false }
            guard case .builtIns = state.surface else { return true }
            return state.builtIn?.save(in: room) != nil
        }

        /// `list`, with a small plan under it that highlights what the selected row is about: the sheet stands over the
        /// middle of the window's own (decision 2085).
        private func column(_ list: some View, width: CGFloat) -> some View {
            VStack(spacing: 10) {
                list.frame(minHeight: 90, idealHeight: 260, maxHeight: 260)
                FinishSheetPlan(
                    room: room, wallID: current.selectedWallID,
                    features: current.scope(in: room)?.featureIDs.compactMap(room.placedFeature) ?? []
                )
                .frame(minHeight: 140, idealHeight: 200, maxHeight: 200)
            }
            .frame(width: width)
        }

        // MARK: The walls' list

        /// The selected row's key: `""` for the walls' own finish, else a wall's ID.
        private var selection: Binding<String> {
            Binding(
                get: { model.finishSheet?.selectedWallID ?? "" },
                set: { model.finishSheet?.selectedWallID = $0.isEmpty ? nil : $0 })
        }

        private var wallList: some View {
            List(selection: selection) {
                row(
                    title: "All walls",
                    detail: walls.flatMap(made).map { FinishText.chip($0, onWalls: true) } ?? unsetText, form: walls,
                    isSuggested: walls?.isDesigners == true
                )
                .tag("")
                ForEach(room.walls, id: \.id) { wall in
                    row(
                        title: "\(wall.id) · \(Length.feetAndInches(wall.segment.length))",
                        detail: own[wall.id].flatMap(made).map { FinishText.chip($0, onWalls: true) } ?? inheritedText,
                        form: own[wall.id] ?? walls, isSuggested: own[wall.id]?.isDesigners == true
                    )
                    .tag(wall.id)
                }
            }
            .listStyle(.bordered)
        }

        private func row(title: String, detail: String, form: FinishForm?, isSuggested: Bool) -> some View {
            row(
                title: title, detail: detail, isSuggested: isSuggested,
                chip: FinishChip(
                    color: form.flatMap(made)?.shownColor,
                    thumbnail: form?.image.flatMap {
                        model.surfaceImageCache.image(for: $0, in: model.surfaceImageLibrary)
                    },
                    quarterTurns: form?.image?.quarterTurns ?? 0))
        }

        private func row(title: String, detail: String, isSuggested: Bool = false, chip: FinishChip) -> some View {
            HStack(spacing: 8) {
                chip
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout)
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    // On a line of its own, so a long name never cuts it off (decision 1272).
                    if isSuggested {
                        Text(FinishText.designerMark).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
        }

        // MARK: The built-ins' scopes

        /// How far around its feature the finish reaches, each scope with what it is finished in now.
        private var scopeList: some View {
            List(
                selection: Binding(
                    get: { state.scope(in: room)?.reach },
                    set: { reach in
                        guard let reach else { return }
                        model.finishSheet?.builtIn?.select(reach, in: room)
                    })
            ) {
                if let builtIn = state.builtIn {
                    ForEach(BuiltInFinishes.scopes(for: builtIn.featureID, in: room)) { scope in
                        let finish = BuiltInFinishes.finish(of: scope, in: room)
                        row(
                            title: scope.label, detail: FinishText.builtIns(finish),
                            chip: FinishRow.chip(finish, size: 14)
                        )
                        .tag(scope.reach)
                    }
                }
            }
            .listStyle(.bordered)
            .accessibilityLabel("What the finish is for")
        }

        /// Gives the walls' form (`row` `nil`) or a wall's own form `image`, as the forms stand now; a row whose form
        /// was cleared meanwhile takes nothing.
        static func applying(
            _ image: SurfaceImage, toRow row: String?, walls: inout FinishForm?, own: inout [String: FinishForm]
        ) {
            if let row {
                own[row]?.image = image
            } else {
                walls?.image = image
            }
        }

        /// Gives the floor's form `image`, as it stands now (decision 1190); a form cleared meanwhile takes nothing.
        static func applying(_ image: SurfaceImage, toFloor floor: inout FinishForm?) {
            floor?.image = image
        }

        /// Fills the floor's form, the walls' (`row` `nil`), a wall's own or the built-ins' with `paint`, as the forms
        /// stand now (decision 838); a row whose form was cleared meanwhile takes nothing, and gives `nil`.
        static func importing(
            _ paint: PaintColor, surface: FinishSheetState.Surface, toRow row: String?, floor: inout FinishForm?,
            walls: inout FinishForm?, own: inout [String: FinishForm], builtIn: inout FinishForm?
        ) -> PaintImport? {
            filling(
                { $0.importing(paint) }, surface: surface, toRow: row, floor: &floor, walls: &walls, own: &own,
                builtIn: &builtIn)
        }

        /// Fills the row's form with what a Nix reading's image or text gave (decision 859), as `importing(_:…)` fills
        /// it with a page's color; a failure, or a row whose form was cleared meanwhile, takes nothing.
        static func importing(
            _ scan: NixScan, surface: FinishSheetState.Surface, toRow row: String?, floor: inout FinishForm?,
            walls: inout FinishForm?, own: inout [String: FinishForm], builtIn: inout FinishForm?
        ) -> PaintImport? {
            filling(
                { $0.importing(scan) }, surface: surface, toRow: row, floor: &floor, walls: &walls, own: &own,
                builtIn: &builtIn)
        }

        /// Gives the row's form the color `color` a photo was sampled at, as `importing(_:…)` fills it, and nothing else;
        /// whether a form took it.
        static func sampling(
            _ color: LabColor, surface: FinishSheetState.Surface, toRow row: String?, floor: inout FinishForm?,
            walls: inout FinishForm?, own: inout [String: FinishForm], builtIn: inout FinishForm?
        ) -> Bool {
            let made = filling(
                { form in
                    var form = form
                    form.sampled = color
                    return PaintImport(form: form, notes: [], offeredLRV: nil)
                }, surface: surface, toRow: row, floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
            return made != nil
        }

        private static func filling(
            _ make: (FinishForm) -> PaintImport?, surface: FinishSheetState.Surface, toRow row: String?,
            floor: inout FinishForm?, walls: inout FinishForm?, own: inout [String: FinishForm],
            builtIn: inout FinishForm?
        ) -> PaintImport? {
            func fill(_ form: inout FinishForm?) -> PaintImport? {
                guard let current = form, let made = make(current) else { return nil }
                form = made.form
                return made
            }
            switch (surface, row) {
            case (.floor, _): return fill(&floor)
            case (.walls, nil): return fill(&walls)
            case (.walls, let row?): return fill(&own[row])
            case (.builtIns, _): return fill(&builtIn)
            }
        }

        private func made(_ form: FinishForm) -> SurfaceFinish? {
            try? form.finish().get()
        }

        // MARK: The editor

        /// The form the selected row edits, and what to do when it has none.
        private var editedForm: Binding<FinishForm?> {
            switch state.surface {
            case .floor: return Binding(get: { floor }, set: { floor = $0 })
            case .walls:
                let key = model.finishSheet?.selectedWallID
                guard let key else { return Binding(get: { walls }, set: { walls = $0 }) }
                return Binding(get: { own[key] }, set: { own[key] = $0 })
            case .builtIns: return model.builtInForm(for: (model.finishSheet ?? state).ticket(row: nil))
            }
        }

        /// What a wall without its own finish reads: the walls' finish, or, in a proposal that proposes none for the
        /// walls, the room's.
        private var inheritedText: String {
            state.target == .layout && walls == nil ? FinishText.proposed(nil, room: nil) : "Same as the walls"
        }

        private var isWallRow: Bool { state.surface == .walls && model.finishSheet?.selectedWallID != nil }

        private var isBuiltIns: Bool { state.surface == .builtIns }

        /// Whether the form takes an image: a built-in takes none (decision 1377).
        var offersImage: Bool { !isBuiltIns }

        /// What an empty form reads: for built-ins, what their scope is finished in now, unless it was cleared.
        private var emptyText: String {
            guard isBuiltIns else { return isWallRow ? inheritedText : unsetText }
            return state.builtIn?.shown(in: room).map(FinishText.builtIns)
                ?? "What this finish was for is no longer in this room."
        }

        @ViewBuilder private var editor: some View {
            let binding = editedForm
            if let form = binding.wrappedValue {
                VStack(alignment: .leading, spacing: 8) {
                    // The row the image is entered for, fixed now: the image lands on that row's form as it stands when
                    // the image is stored, never on a copy from before (the review's finding 3).
                    let row = model.finishSheet?.selectedWallID
                    // The form as it stands now: what ends after it was cleared, or in another scope or sheet, is
                    // dropped (decision 1377).
                    let ticket = (model.finishSheet ?? state).ticket(row: row)
                    let isCurrent = { model.finishSheet?.takes(ticket) == true }
                    let builtInForm = model.builtInForm(for: ticket)
                    FinishFormView(
                        form: Binding(get: { form }, set: { if isCurrent() { binding.wrappedValue = $0 } }),
                        model: offersImage ? model : nil, room: room,
                        tileSurface: state.surface == .floor ? .floor : .wall, ticket: ticket,
                        enterImage: { image in
                            guard isCurrent() else { return false }
                            switch state.surface {
                            case .floor: FinishSheet.applying(image, toFloor: &floor)
                            case .walls: FinishSheet.applying(image, toRow: row, walls: &walls, own: &own)
                            case .builtIns: return false
                            }
                            return true
                        },
                        enterSample: { color in
                            guard isCurrent() else { return }
                            _ = FinishSheet.sampling(
                                color, surface: state.surface, toRow: row, floor: &floor, walls: &walls, own: &own,
                                builtIn: &builtInForm.wrappedValue)
                        },
                        readPage: model.canReadPaintPage ? { await model.readPaintPage($0) } : nil,
                        importPaint: { paint in
                            guard isCurrent() else { return nil }
                            return FinishSheet.importing(
                                paint, surface: state.surface, toRow: row, floor: &floor, walls: &walls, own: &own,
                                builtIn: &builtInForm.wrappedValue)
                        },
                        takePageAddress: {
                            defer { model.finishSheet?.pageAddress = nil }
                            return model.finishSheet?.pageAddress
                        },
                        readNix: { await model.readNixImage($0) },
                        importNix: { scan in
                            guard isCurrent() else { return nil }
                            return FinishSheet.importing(
                                scan, surface: state.surface, toRow: row, floor: &floor, walls: &walls, own: &own,
                                builtIn: &builtInForm.wrappedValue)
                        },
                        takeNixImage: {
                            defer { model.finishSheet?.nixImage = nil }
                            return model.finishSheet?.nixImage
                        },
                        takeSurfacePageAddress: {
                            defer { model.finishSheet?.surfacePageAddress = nil }
                            return model.finishSheet?.surfacePageAddress
                        },
                        takeSentPageID: { model.takeSentPageID() }
                    )
                    // A row's own import notes, reset when another row or scope is selected.
                    .id(ticket)
                    Button(
                        isWallRow
                            ? (inheritedText == "Same as the walls" ? "Same as the Walls" : "As the Room") : "Clear"
                    ) {
                        if isBuiltIns {
                            model.finishSheet?.builtIn?.clear()
                        } else {
                            binding.wrappedValue = nil
                            model.finishSheet?.noteCleared(row: row)
                        }
                    }
                    .controlSize(.small)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(emptyText)
                        .foregroundStyle(colors.secondaryText)
                    Button(isWallRow ? "Give This Wall Its Own Finish" : "Set a Finish") {
                        guard !isBuiltIns else {
                            model.finishSheet?.builtIn?.setFinish()
                            return
                        }
                        // A wall's own finish starts from the walls'.
                        binding.wrappedValue =
                            isWallRow
                            ? (walls.flatMap(made).map { FinishForm($0) } ?? FinishForm(nil)) : FinishForm(nil)
                    }
                    if state.builtIn?.shown(in: room) == .mixed {
                        Button("Clear All") { model.finishSheet?.builtIn?.clear() }.controlSize(.small)
                    }
                }
            }
        }
    }

    /// The finish sheet's own small plan: the room without text, with the wall or the built-ins the selected row is about
    /// highlighted as they are on the plan behind the sheet (decision 2085).
    struct FinishSheetPlan: View {
        let room: Room
        let wallID: String?
        let features: [FixedFeature]
        @State private var scene: PlanScene?

        var body: some View {
            GeometryReader { geometry in
                if let scene {
                    let region = ClosetSheetPlan.region(of: scene, room: room, closet: nil)
                    let mapping = PlanMapping(scene: scene, size: geometry.size, region: region)
                    ZStack {
                        PlanCanvas(scene: scene, detail: .thumbnail, region: region)
                        if let wall = wallID.flatMap(room.wall) { WallHighlight(wall: wall, mapping: mapping) }
                        FeatureHighlight(features: features, scene: scene, mapping: mapping)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .onChange(of: room, initial: true) { scene = ClosetSheetPlan.scene(of: room) }
        }

        private var label: String {
            if let wallID { return "Plan of the room with \(wallID) highlighted" }
            return features.isEmpty ? "Plan of the room" : "Plan of the room with these built-ins highlighted"
        }
    }

    /// What the finish sheet shows when the layout it opened over is no longer open: why, and Close.
    struct FinishSheetGone: View {
        let model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("The layout these finishes were for is no longer open.")
                HStack {
                    Spacer()
                    Button("Close") { model.closeFinishSheet() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }

    /// A mistake in one of the sheet's forms, naming its row.
    struct FinishSheetError: Error, Equatable, CustomStringConvertible {
        let row: String
        let error: FinishFormError

        var description: String { "\(row): \(error.description)" }
    }

    /// Lays its one view out as it is and hides the alignment guides inside it. A picker names the edge the form lines
    /// its labels up on, so one inside a row (a floor tile's "Runs") moved the whole row left (decision 1556).
    private struct PlainColumn: SwiftUI.Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }

        func explicitAlignment(
            of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews,
            cache: inout ()
        ) -> CGFloat? { nil }
    }

    /// One finish's fields: kind, color entry, name and LRV, and with a model, the surface's image, stretched (decision
    /// 826) or tiled (decision 1190).
    private struct FinishFormView: View {
        @Binding var form: FinishForm
        /// The window, when the form takes an image: the walls' forms and the floor's.
        let model: StudioModel?
        /// The room the forms are for: a floor tile's direction is along one of its walls.
        var room: Room?
        /// Which surface a tile is for.
        var tileSurface: TileSurface = .wall
        /// The form's own, which an image being stored for it is begun with (decision 1947).
        let ticket: FinishSheetState.FormTicket
        /// Puts a stored image on the form's row as it stands then; whether the row still took it.
        var enterImage: (SurfaceImage) -> Bool = { _ in false }
        /// Gives the form's row a photo's sampled color, as it stands then.
        var enterSample: (LabColor) -> Void = { _ in }
        /// Reads a paint color's page (decision 838); `nil` when the app has no page loader.
        var readPage: ((String) async -> Result<PaintColor, PaintPageError>)?
        /// Fills the form's row with a page's paint color, as it stands then.
        var importPaint: (PaintColor) -> PaintImport? = { _ in nil }
        /// The address the sheet was opened to read, taken once.
        var takePageAddress: () -> String? = { nil }
        /// Reads a Nix reading's image (decision 859): its text, else its swatch.
        var readNix: (SurfaceImageSource) async -> NixScan = { _ in .failure(.notAnImage) }
        /// Fills the form's row with what a Nix reading gave, as it stands then.
        var importNix: (NixScan) -> PaintImport? = { _ in nil }
        /// The Nix image the sheet was opened to read, taken once.
        var takeNixImage: () -> SurfaceImageSource? = { nil }
        /// The surface product's page the sheet was opened to read, taken once (decision 1190).
        var takeSurfacePageAddress: () -> String? = { nil }
        /// The page sent from Safari the sheet was opened to read, taken once (decision 1191).
        var takeSentPageID: () -> UUID? = { nil }
        @State private var isReadingNix = false
        @State private var nixNotes: [String] = []
        @State private var nixProblem: String?
        @State private var isNixTargeted = false
        @State private var pageAddress = ""
        @State private var isReadingPage = false
        @State private var pageNotes: [String] = []
        @State private var pageProblem: String?
        @State private var offeredLRV: String?
        @State private var isTargeted = false
        @State private var imageProblem: String?
        @State private var photoProblem: String?
        @Environment(\.studioColors) private var colors

        /// The width of the fields' column beside the widest label, in points. A row wider than it is moved left of the
        /// other fields, and a note runs past them, so both are held to it (decision 1556).
        private static let fieldWidth: CGFloat = 250

        var body: some View {
            Form {
                if let readPage { paintPage(readPage) }
                nixReading
                Picker("Kind", selection: $form.kind) {
                    ForEach(SurfaceKind.allCases, id: \.self) { Text(FinishText.kind($0)).tag($0) }
                }
                Picker("Color", selection: $form.entry) {
                    Text(verbatim: "L*a*b*").tag(FinishForm.Entry.lab)
                    Text("Hex").tag(FinishForm.Entry.hex)
                    Text("From a Photo").tag(FinishForm.Entry.photo)
                }
                .pickerStyle(.segmented)
                switch form.entry {
                case .lab:
                    HStack(spacing: 6) {
                        TextField("L*", text: $form.l, prompt: Text(verbatim: "L*"))
                        TextField("a*", text: $form.a, prompt: Text(verbatim: "a*"))
                        TextField("b*", text: $form.b, prompt: Text(verbatim: "b*"))
                    }
                    .labelsHidden()
                    note(FinishText.labNote(for: form))
                case .hex:
                    TextField("Hex", text: $form.hex, prompt: Text("#F2EFE6"))
                case .photo:
                    photo
                    note(FinishText.photoNote)
                }
                LabeledContent("Shown as") {
                    HStack(spacing: 6) {
                        FinishChip(color: (try? form.finish().get())?.shownColor, size: 18)
                        if form.entry == .lab,
                            [form.l, form.a, form.b].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty })
                        {
                            Text("The kind's usual color").font(.caption).foregroundStyle(colors.secondaryText)
                        }
                    }
                }
                TextField("Name", text: $form.name, prompt: Text(FinishText.namePrompt(for: tileSurface)))
                TextField("LRV", text: $form.lrv, prompt: Text("0 to 100"))
                if let offeredLRV, form.lrv.trimmingCharacters(in: .whitespaces) != offeredLRV {
                    Button("Use LRV \(offeredLRV), Computed from the Color") {
                        form.lrv = offeredLRV
                        self.offeredLRV = nil
                    }
                    .controlSize(.small)
                }
                if let model {
                    LabeledContent("Image") {
                        PlainColumn { imageArea(model) }.frame(width: Self.fieldWidth, alignment: .leading)
                    }
                }
            }
            .formStyle(.columns)
            .task {
                // `--paint-page`'s address, read once as the sheet shows (decision 838).
                if let readPage, let address = takePageAddress() {
                    pageAddress = address
                    await importPage(readPage)
                }
                // `--nix-reading`'s made-up reading, read once as the sheet shows (decision 859).
                if let image = takeNixImage() { await readNixImage(image) }
            }
        }

        /// The surface's image: entered by drop, paste or Choose Image…, stored at once, turned or removed here; or
        /// tiled from a product page's swatch in the tile area under it (decision 1190).
        private func imageArea(_ model: StudioModel) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                stretchedImage(model)
                if let room {
                    TileArea(
                        model: model, surface: tileSurface, kind: form.kind, room: room, image: form.image,
                        ticket: ticket,
                        enterImage: { image in
                            imageProblem = nil
                            return enterImage(image)
                        },
                        takePageAddress: takeSurfacePageAddress, takeSentPageID: takeSentPageID)
                }
            }
        }

        private func stretchedImage(_ model: StudioModel) -> some View {
            let image = form.image
            let cache = model.surfaceImageCache
            let thumbnail = image.flatMap { cache.image(for: $0, in: model.surfaceImageLibrary) }
            let missing = image.flatMap {
                cache.isMissing($0) ? SurfaceImageProblem.missing(fileName: $0.fileName) : nil
            }
            return SurfaceImageControl(
                image: image, thumbnail: thumbnail, problem: imageProblem ?? missing?.description,
                canTurn: image?.tile == nil,
                onSource: { source in Task.immediate { await enter(source, model: model) } },
                onTurn: { form.image = form.image?.turned() },
                onRemove: {
                    model.finishSheet?.removeImage(for: ticket)
                    imageProblem = nil
                })
        }

        private func enter(_ source: SurfaceImageSource, model: StudioModel) async {
            guard let work = model.finishSheet?.beginImage(for: ticket) else { return }
            defer { model.finishSheet?.endImage(work) }
            let stored = await model.storeSurfaceImage(from: source)
            // A newer image begun for the form stands, however the two end.
            guard model.finishSheet?.takes(work) == true else { return }
            switch stored {
            case .success(let image):
                _ = enterImage(image)
                imageProblem = nil
            case .failure(let error):
                imageProblem = error.description
            }
        }

        /// The paint page's field and Import, and what the last import said (decision 838).
        @ViewBuilder
        private func paintPage(_ readPage: @escaping (String) async -> Result<PaintColor, PaintPageError>) -> some View
        {
            LabeledContent("Paint page") {
                HStack(spacing: 6) {
                    TextField("Paint page", text: $pageAddress, prompt: Text("Paste a paint color's page"))
                        .labelsHidden()
                        .onSubmit { Task { await importPage(readPage) } }
                    if isReadingPage {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Import") { Task { await importPage(readPage) } }
                            .controlSize(.small)
                            .disabled(pageAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            if let pageProblem {
                Text(pageProblem).font(.caption).foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(pageNotes, id: \.self) { note($0) }
        }

        private func importPage(_ readPage: (String) async -> Result<PaintColor, PaintPageError>) async {
            guard !isReadingPage else { return }
            isReadingPage = true
            defer { isReadingPage = false }
            switch await readPage(pageAddress) {
            case .success(let paint):
                guard let made = importPaint(paint) else { return }
                pageProblem = nil
                pageNotes = made.notes
                offeredLRV = made.offeredLRV
                nixNotes = []
                nixProblem = nil
            case .failure(let error):
                pageProblem = error.description
                pageNotes = []
                offeredLRV = nil
            }
        }

        /// The Nix reading's well, Choose Image… and Paste, and what the last reading said (decision 859): an image of
        /// a reading, or its text, dropped or pasted.
        @ViewBuilder private var nixReading: some View {
            LabeledContent("Nix reading") {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(
                            isNixTargeted ? colors.accent : colors.border,
                            style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                        )
                        .overlay {
                            if isReadingNix {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Drop or paste").font(.caption).foregroundStyle(colors.secondaryText)
                            }
                        }
                        .frame(width: 92, height: 22)
                        .contentShape(Rectangle())
                        .focusable()
                        .onPasteCommand(of: [.fileURL, .png, .tiff, .image, .plainText]) { _ in pasteNix() }
                        .onDrop(of: [.fileURL, .image, .plainText], isTargeted: $isNixTargeted) { providers in
                            dropNix(providers)
                        }
                        .accessibilityLabel("Drop or paste a Nix reading")
                    Button("Choose Image…") {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [.png, .jpeg]
                        panel.allowsMultipleSelection = false
                        guard panel.runModal() == .OK, let url = panel.url else { return }
                        Task { await readNixImage(.file(url)) }
                    }
                    .controlSize(.small)
                    Button("Paste") { pasteNix() }
                        .controlSize(.small)
                }
                .disabled(isReadingNix)
            }
            if let nixProblem {
                Text(nixProblem).font(.caption).foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(nixNotes, id: \.self) { note($0) }
        }

        private func dropNix(_ providers: [NSItemProvider]) -> Bool {
            guard !isReadingNix, let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: URL.self) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in await readNixImage(.file(url)) }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let name = provider.suggestedName
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in await readNixImage(.data(data, name: name)) }
                }
                return true
            }
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                guard let text else { return }
                Task { @MainActor in readNixText(text) }
            }
            return true
        }

        /// The clipboard's image, else its text.
        private func pasteNix() {
            guard !isReadingNix else { return }
            let board = NSPasteboard.general
            if let source = SurfaceImageControl.source(from: board) {
                Task { await readNixImage(source) }
            } else if let text = board.string(forType: .string) {
                readNixText(text)
            }
        }

        private func readNixImage(_ source: SurfaceImageSource) async {
            guard !isReadingNix else { return }
            isReadingNix = true
            defer { isReadingNix = false }
            takeNix(await readNix(source))
        }

        private func readNixText(_ text: String) {
            switch NixScanReader.read(text.components(separatedBy: .newlines)) {
            case .success(let reading): takeNix(.reading(reading))
            case .failure(let error): takeNix(.failure(error))
            }
        }

        /// Fills the form with what the reading gave and shows its notes, or shows why it gave nothing.
        private func takeNix(_ scan: NixScan) {
            if case .failure(let error) = scan {
                nixProblem = error.description
                nixNotes = []
                return
            }
            guard let made = importNix(scan) else { return }
            nixProblem = nil
            nixNotes = made.notes
            offeredLRV = made.offeredLRV
            pageNotes = []
            pageProblem = nil
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: Self.fieldWidth, alignment: .leading)
        }

        private var photo: some View {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isTargeted ? colors.accent : colors.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
                    .overlay {
                        HStack(spacing: 8) {
                            if let sampled = form.sampled { FinishChip(color: sampled, size: 22) }
                            Text(form.sampled == nil ? "Drop a photo here" : "Sampled from the photo's center")
                                .font(.callout)
                                .foregroundStyle(colors.secondaryText)
                        }
                    }
                    .frame(height: 56)
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        guard let provider = providers.first else { return false }
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in await sample(url) }
                        }
                        return true
                    }
                Button("Choose Photo…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    Task { await sample(url) }
                }
                .controlSize(.small)
                if let photoProblem {
                    Text(photoProblem).font(.caption).foregroundStyle(colors.hard)
                }
            }
        }

        private func sample(_ url: URL) async {
            if let color = await StudioModel.sampleColor(from: url) {
                enterSample(color)
                photoProblem = nil
            } else {
                photoProblem = "That file is not a photo Drawing Room can read."
            }
        }
    }
#endif
