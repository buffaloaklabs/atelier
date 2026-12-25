#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The covering sheet (decision 888): edits one opening's covering for the room or the layout's proposal. Shows
    /// type, mount, opacity, material, color (L*a*b*, hex or sampled from a photo), description, and length (drapery
    /// only), followed by the layout profile's style note (when the layout has a profile) and up to three catalog
    /// matches from the owner's covering catalogs with `"Use this"` buttons. "Drapery over it" (off by default, disabled for
    /// None) adds a second group of fields for a drapery hung in front, with its own color entry and matches
    /// (decision 903).
    struct CoveringSheet: View {
        let model: StudioModel
        let state: CoveringSheetState
        let room: Room
        let opening: Opening
        @State private var form: LayeredCoveringForm?
        @State private var photoProblem: String?
        @State private var isTargeted = false
        @Environment(\.studioColors) private var colors

        init(model: StudioModel, state: CoveringSheetState, room: Room, opening: Opening) {
            self.model = model
            self.state = state
            self.room = room
            self.opening = opening
            let current = state.start?.first { $0.openingID == state.openingID }
            _form = State(
                initialValue: current.map { LayeredCoveringForm(covering: $0.covering, over: $0.over) })
        }

        /// Replaces or removes `openingID`'s entry in `start`, keeping entries in `room.openings` order and returning
        /// `nil` when no entry remains.
        static func updatedCoverings(
            in start: [OpeningCovering]?,
            for openingID: String,
            to covering: WindowCovering?,
            over: WindowCovering? = nil,
            room: Room
        ) -> [OpeningCovering]? {
            var byID = Dictionary(
                (start ?? []).map { ($0.openingID, $0) },
                uniquingKeysWith: { _, latest in latest })
            byID[openingID] = covering.map { OpeningCovering(openingID: openingID, covering: $0, over: over) }
            let ordered = room.openings.compactMap { opening in byID[opening.id] }
            return ordered.isEmpty ? nil : ordered
        }

        private var result: Result<(covering: WindowCovering, over: WindowCovering?)?, CoveringFormError> {
            guard let form else { return .success(nil) }
            return form.layers().map(Optional.some)
        }

        private var title: String {
            state.target == .room ? "Covering · \(opening.id)" : "Proposed Covering · \(opening.id)"
        }

        private var unsetText: String {
            state.target == .room ? "Not set" : CoveringText.proposed(nil, room: nil)
        }

        private var canSave: Bool {
            if case .success = result { return true }
            return false
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(colors.text)
                    Text(CoveringText.openingSubtitle(opening))
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                }
                // A profile's note, the matches and a drapery make the fields taller than a window: they scroll, as the
                // finish sheet's do, so Save and Cancel stay on screen (decision 1556).
                ScrollView(.vertical) {
                    editor.frame(width: 384, alignment: .topLeading)
                        .padding(.vertical, 2)
                        .padding(.leading, 2)
                        .padding(.trailing, 14)
                }
                .frame(maxHeight: FinishSheet.maximumEditorHeight)
                Text(FinishText.approximate)
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                if case .failure(let error) = result {
                    Text(error.description)
                        .font(.callout)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.closeCoveringSheet() }
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: save)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                }
            }
            .padding(20)
            .frame(width: 440, alignment: .topLeading)
        }

        @ViewBuilder private var editor: some View {
            if let currentForm = form {
                let binding = Binding(
                    get: { currentForm.base },
                    set: { updated in
                        var next = updated
                        if next.type != currentForm.base.type {
                            next.product = nil
                        }
                        form?.base = next
                    })
                let overBinding = Binding(
                    get: { currentForm.over ?? CoveringForm.newDrapery() },
                    set: { form?.over = $0 })
                VStack(alignment: .leading, spacing: 10) {
                    fields(form: binding, isOver: false)
                    if currentForm.base.type != .none, let covering = try? currentForm.base.covering().get() {
                        styleNoteSection(for: covering)
                        catalogMatchesSection(for: covering, form: binding)
                    }
                    if currentForm.canLayer {
                        Toggle(
                            "Drapery over it",
                            isOn: Binding(get: { form?.hasOver ?? false }, set: { form?.hasOver = $0 }))
                        if currentForm.over != nil {
                            fields(form: overBinding, isOver: true)
                            if let drapery = try? currentForm.over?.covering().get() {
                                catalogMatchesSection(for: drapery, form: overBinding)
                            }
                        }
                    } else {
                        Toggle("Drapery over it", isOn: .constant(false)).disabled(true)
                    }
                    Button(state.target == .layout ? "As the Room" : "Clear") {
                        form = nil
                    }
                    .controlSize(.small)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text(unsetText)
                        .foregroundStyle(colors.secondaryText)
                    Button(state.target == .layout ? "Propose a Covering" : "Set a Covering") {
                        form = LayeredCoveringForm(covering: nil)
                    }
                }
            }
        }

        @ViewBuilder
        private func fields(form: Binding<CoveringForm>, isOver: Bool) -> some View {
            Form {
                if isOver {
                    Text("Drapery")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(colors.secondaryText)
                } else {
                    Picker("Type", selection: form.type) {
                        ForEach(CoveringType.allCases, id: \.self) { type in
                            Text(CoveringText.type(type)).tag(type)
                        }
                    }
                }
                if form.wrappedValue.type != .none {
                    Picker("Mount", selection: form.mount) {
                        Text("Not set").tag(CoveringMount?.none)
                        ForEach(CoveringText.allowedMounts(for: opening), id: \.self) { mount in
                            Text(CoveringText.mount(mount)).tag(Optional(mount))
                        }
                    }
                    Picker("Opacity", selection: form.opacity) {
                        Text("Not set").tag(CoveringOpacity?.none)
                        ForEach(CoveringOpacity.allCases, id: \.self) { opacity in
                            Text(CoveringText.opacity(opacity)).tag(Optional(opacity))
                        }
                    }
                    if form.wrappedValue.type == .drapery {
                        Picker("Length", selection: form.length) {
                            Text("Not set").tag(DraperyLength?.none)
                            ForEach(DraperyLength.allCases, id: \.self) { length in
                                Text(CoveringText.length(length)).tag(Optional(length))
                            }
                        }
                    }
                    TextField("Material", text: form.material, prompt: Text("linen, basswood, screen"))
                    colorFields(form: form, isOver: isOver)
                    TextField(
                        "Description",
                        text: form.description,
                        prompt: Text("warm white linen drapery, floor length"))
                    if let product = form.wrappedValue.product {
                        LabeledContent("Product") {
                            HStack(spacing: 6) {
                                Text(product.name)
                                    .font(.callout)
                                    .foregroundStyle(colors.text)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 4)
                                Button("Clear") { form.wrappedValue.product = nil }
                                    .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .formStyle(.columns)
        }

        @ViewBuilder
        private func colorFields(form: Binding<CoveringForm>, isOver: Bool) -> some View {
            Picker("Color", selection: form.entry) {
                Text(verbatim: "L*a*b*").tag(FinishForm.Entry.lab)
                Text("Hex").tag(FinishForm.Entry.hex)
                Text("From a Photo").tag(FinishForm.Entry.photo)
            }
            .pickerStyle(.segmented)
            switch form.wrappedValue.entry {
            case .lab:
                HStack(spacing: 6) {
                    TextField("L*", text: form.l, prompt: Text(verbatim: "L*"))
                    TextField("a*", text: form.a, prompt: Text(verbatim: "a*"))
                    TextField("b*", text: form.b, prompt: Text(verbatim: "b*"))
                }
                .labelsHidden()
                note(FinishText.labNote(for: form.wrappedValue))
            case .hex:
                TextField("Hex", text: form.hex, prompt: Text("#F2EFE6"))
            case .photo:
                photoEntry(form: form, isOver: isOver)
                note(FinishText.photoNote)
            }
            LabeledContent("Shown as") {
                HStack(spacing: 6) {
                    FinishChip(color: (try? form.wrappedValue.covering().get())?.shownColor, size: 18)
                    if form.wrappedValue.entry == .lab,
                        [form.wrappedValue.l, form.wrappedValue.a, form.wrappedValue.b].allSatisfy({
                            $0.trimmingCharacters(in: .whitespaces).isEmpty
                        })
                    {
                        Text("The type's usual color")
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                    }
                }
            }
        }

        private func photoEntry(form: Binding<CoveringForm>, isOver: Bool) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(
                        isTargeted ? colors.accent : colors.border,
                        style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                    )
                    .overlay {
                        HStack(spacing: 8) {
                            if let sampled = form.wrappedValue.sampled {
                                FinishChip(color: sampled, size: 22)
                            }
                            Text(
                                form.wrappedValue.sampled == nil
                                    ? "Drop a photo here" : "Sampled from the photo's center"
                            )
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                        }
                    }
                    .frame(height: 56)
                    .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                        guard let provider = providers.first else { return false }
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in await sample(url, isOver: isOver) }
                        }
                        return true
                    }
                Button("Choose Photo…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.image]
                    panel.allowsMultipleSelection = false
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    Task { await sample(url, isOver: isOver) }
                }
                .controlSize(.small)
                if let photoProblem {
                    Text(photoProblem).font(.caption).foregroundStyle(colors.hard)
                }
            }
        }

        private func sample(_ url: URL, isOver: Bool) async {
            if let color = await StudioModel.sampleColor(from: url) {
                if isOver { form?.over?.sampled = color } else { form?.base.sampled = color }
                photoProblem = nil
            } else {
                photoProblem = "That file is not a photo Drawing Room can read."
            }
        }

        @ViewBuilder
        private func styleNoteSection(for covering: WindowCovering) -> some View {
            if let profile = model.session?.profile {
                let styleNote = CoveringStyleNote.evaluate(covering: covering, profile: profile)
                if !styleNote.sentence.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        SectionHeading("Style note")
                        Text(styleNote.sentence)
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        @ViewBuilder
        private func catalogMatchesSection(for covering: WindowCovering, form: Binding<CoveringForm>) -> some View {
            let scan = model.coveringCatalogScan
            let matches = CoveringMatcher.matches(for: covering, opening: opening, in: scan.catalogs)
            if !matches.isEmpty || !scan.problems.isEmpty || model.coveringCatalogSource != nil {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeading("Catalog matches")
                    ForEach(scan.problems, id: \.self) { problem in
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(colors.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if matches.isEmpty {
                        Text("No matching catalog entries.")
                            .font(.caption)
                            .foregroundStyle(colors.secondaryText)
                    } else {
                        ForEach(Array(matches.enumerated()), id: \.offset) { index, match in
                            matchRow(match, isClosest: index == 0, form: form)
                        }
                    }
                }
            }
        }

        private func matchRow(
            _ match: CoveringMatch, isClosest: Bool, form: Binding<CoveringForm>
        ) -> some View {
            let isSelected = form.wrappedValue.product == match.product
            return HStack(alignment: .center, spacing: 8) {
                FinishChip(color: match.entry.color, size: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(CoveringMatchText.line(for: match, isClosest: isClosest))
                        .font(.callout)
                        .foregroundStyle(colors.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(matchSubtitle(match))
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colors.done)
                        .accessibilityLabel("Selected")
                }
                Button("Use this") {
                    form.wrappedValue.product = match.product
                }
                .controlSize(.small)
                .disabled(isSelected)
            }
            .padding(.vertical, 2)
        }

        private func matchSubtitle(_ match: CoveringMatch) -> String {
            var parts = [match.maker]
            if let material = match.entry.material { parts.append(material) }
            if let colorName = match.entry.colorName { parts.append(colorName) }
            return parts.joined(separator: " · ")
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                // The fields' column, which the note would run past.
                .frame(maxWidth: 290, alignment: .leading)
        }

        private func save() {
            guard case .success(let layers) = result else { return }
            let updated = CoveringSheet.updatedCoverings(
                in: state.start, for: state.openingID, to: layers?.covering, over: layers?.over, room: room)
            let target = state.target
            let start = state.start
            model.closeCoveringSheet()
            Task {
                switch target {
                case .room: await model.setRoomCoverings(updated, replacing: start)
                case .layout: await model.setProposedCoverings(updated, replacing: start)
                }
            }
        }
    }

    /// What the covering sheet shows when the layout or opening it opened over is no longer open: why, and Close.
    struct CoveringSheetGone: View {
        let model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("The layout or opening these coverings were for is no longer open.")
                HStack {
                    Spacer()
                    Button("Close") { model.closeCoveringSheet() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
            .frame(width: 360)
        }
    }
#endif
