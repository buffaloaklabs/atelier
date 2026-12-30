#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The import mode's pane, in place of the inspector (decision 363): for an import, the rooms found by floor, the
    /// selected one's warnings and problems, Add as New Room… and Skip; for a house room, its checklist, open rows first,
    /// with the editor of the row selected. Done ends the mode.
    struct ImportView: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                if let back = model.importReturn, model.annotation != nil { backRow(back) }
                header
                if let notice = model.notice {
                    Text(ProblemText.inFeet(notice.message))
                        .font(.callout)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(colors.soft.opacity(0.15))
                }
                if let turn = model.offeredRoomUpdates {
                    // Over the list and outside its scrolling: it is about the whole plan (decision 2090).
                    Button(turn.buttonTitle) { model.openRoomUpdates() }
                        .disabled(!model.canUpdateRooms)
                        .help(RoomUpdateTurn.buttonHelp)
                        .padding(.horizontal, 12)
                        // Clear of a notice's band; the heading keeps its own space.
                        .padding(.top, model.notice == nil ? 0 : 10)
                        .padding(.bottom, 10)
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let review = model.importReview {
                            FoundRooms(model: model, review: review)
                        } else if let state = model.annotation {
                            ChecklistView(model: model, state: state)
                        }
                    }
                }
                // Under the list and outside its scrolling, so a long plan never hides what can be done (decision 1856).
                if let review = model.importReview, !model.showsImportFurniture {
                    Divider()
                    ScrollView {
                        FoundRoomDetails(model: model, review: review)
                    }
                    .frame(maxHeight: 340)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheet(item: $model.addRoomForm) { form in
                AddRoomSheet(model: model, form: form)
            }
        }

        /// The way back to the import's other rooms (decision 2061).
        private func backRow(_ back: StudioModel.ImportReturn) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Button(ImportText.back, systemImage: "chevron.left") { model.returnToImport() }
                    .buttonStyle(.borderless)
                    .foregroundStyle(colors.accent)
                    .disabled(model.isAnswering)
                    .help(ImportText.backHelp(back.sourceName))
                if let more = ImportText.moreToUpdate(back.updatable, source: back.sourceName) {
                    Text(more)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        }

        private var header: some View {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    SectionHeading(model.annotation != nil ? "FILL IN" : "IMPORT")
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Done") { model.endImport() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }

        private var title: String {
            if let state = model.annotation { return state.room.name }
            if let review = model.importReview { return review.record.sourceName }
            return ""
        }
    }

    extension AnnotationChecklist.Row {
        /// The row with another editor: a problem's second way to answer it.
        func editing(_ editor: AnnotationChecklist.Editor) -> Self {
            var row = self
            row.editor = editor
            return row
        }
    }

    /// The Add sheet's fields: the name, the ceiling height in feet and inches, the type, and the plan's fixed objects.
    struct AddRoomForm: Identifiable, Equatable {
        var id: Int { index }
        /// The import whose found room this is.
        let importID: String
        var index: Int
        /// The name in the plan, which the sheet's heading keeps while another is typed.
        let foundName: String
        var name: String
        /// The ceiling over the found room's exact height: untouched, it adds that height (decision 367).
        var ceiling: LengthEntry
        var ceilingSource: String?
        var roomType: RoomType
        var proposedType: RoomType?
        /// The found room, whose walls the objects' lines name.
        var room: Room
        /// The plan's fixed objects under the ceiling `readAt` (decision 1374).
        private(set) var features = FeatureReading.none
        /// The same in each room it opens into, as a closet of it (decision 1815).
        private(set) var closetFeatures: [ClosetFeatures] = []
        private(set) var readAt: Double?
        /// The owner's checks by proposal, kept while another ceiling is read.
        private var checks: [String: Bool] = [:]

        init(importID: String, index: Int, found: FoundRoom) {
            self.importID = importID
            self.index = index
            foundName = found.name
            name = found.name
            ceiling = LengthEntry(found.room.ceilingHeight)
            ceilingSource = found.ceilingSource
            roomType = .unspecified
            proposedType = found.proposals.roomType
            room = found.room
        }

        /// Shows the objects read under `ceilingHeight`, unless another height was typed meanwhile.
        mutating func show(
            _ reading: FeatureReading, closets: [ClosetFeatures] = [], at ceilingHeight: Double
        ) {
            guard ceiling.value == ceilingHeight else { return }
            features = reading
            closetFeatures = closets
            readAt = ceilingHeight
        }

        mutating func choose(_ ids: [String], _ included: Bool) {
            for id in ids { checks[id] = included }
        }

        /// The room's objects to bring in: those checked that the plan places.
        var chosenFeatures: Set<String> { chosen(of: features) }

        /// The same with those of the closets that are the found rooms `closets`: one unchecked takes none.
        func chosenFeatures(inClosets closets: Set<Int>) -> Set<String> {
            closetFeatures.filter { closets.contains($0.foundIndex) }
                .reduce(into: chosenFeatures) { $0.formUnion(chosen(of: $1.reading)) }
        }

        private func chosen(of reading: FeatureReading) -> Set<String> {
            Set(
                reading.proposals.filter { proposal in
                    FeatureChoiceRows.canChoose(proposal) && (checks[proposal.id] ?? proposal.isCheckedByDefault)
                }.map(\.id))
        }

        /// Named, with a ceiling whose objects have been read.
        var canAdd: Bool {
            guard let height = ceiling.value else { return false }
            return !name.trimmingCharacters(in: .whitespaces).isEmpty && readAt == height
        }

        /// The types offered: MagicPlan's proposal first when there is one, then the rest.
        var choices: [RoomType] {
            guard let proposedType else { return RoomTypeText.choices }
            return [proposedType] + RoomTypeText.choices.filter { $0 != proposedType }
        }
    }

    /// The rooms found in an import, grouped by floor.
    struct FoundRooms: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let review: StudioModel.ImportReview

        var body: some View {
            let floors = FoundRooms.floors(review.record)
            ForEach(floors, id: \.name) { floor in
                SectionHeading(floor.name)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                ForEach(floor.indices, id: \.self) { index in
                    FoundRoomRow(
                        found: review.record.rooms[index], isSelected: index == review.selectedRoom && !showsFurniture,
                        closetOf: model.foundClosets.marks[index], closetSize: model.foundClosets.sizes[index],
                        isInHouse: model.updateTarget(forFoundRoom: index) != nil
                    )
                    .rowButton(isSelected: index == review.selectedRoom && !showsFurniture) {
                        model.selectFoundRoom(index)
                    }
                    .contextMenu { menu(for: index) }
                    FoundClosetRows(found: review.record.rooms[index]) { model.selectFoundRoom($0) }
                }
            }
            // A MagicPlan import's furniture, as owned pieces (decision 577).
            if let furniture {
                SectionHeading("Furniture")
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                FurnitureRow(plan: furniture.plan, isSelected: furniture.isShown)
                    .rowButton(isSelected: furniture.isShown) { model.selectImportFurniture() }
            }
            if let furniture, furniture.isShown {
                Divider().padding(.top, 8)
                FurnitureDetails(model: model, plan: furniture.plan, catalogProblem: furniture.catalogProblem)
            }
        }

        /// A found room's menu on a right click: Update for one the house holds (decision 1855), Add as New Room…, Attach as a Closet to… and Skip for that room, which it selects
        /// first (decisions 590 and 1325). A closet of a house room already is not offered as a room to add.
        @ViewBuilder
        private func menu(for index: Int) -> some View {
            let found = review.record.rooms[index]
            if let match = model.updateMatch(forFoundRoom: index), let target = model.updateTarget(forFoundRoom: index)
            {
                Button("Update \(target.room.name)…") {
                    model.selectFoundRoom(index)
                    model.openRoomUpdate(foundRoom: index, slug: match.slug, how: match.how)
                }
                .disabled(!found.canAdd || model.isAnswering || model.isReadingImport)
            }
            if !model.foundClosets.attached.contains(index) {
                Button("Add as New Room…") {
                    model.selectFoundRoom(index)
                    model.openAddRoomForm(index)
                }
                .disabled(!found.canAdd || model.isAnswering || model.isReadingImport)
            }
            AttachToMenu(model: model, index: index)
            Button("Skip") {
                model.selectFoundRoom(index)
                model.skipFoundRoom(index)
            }
            .disabled(found.isAdded || found.status == .skipped)
        }

        /// The furniture of the import shown, when it is a MagicPlan plan with furniture.
        private var furniture: StudioModel.ImportFurniture? {
            model.importFurniture.flatMap { $0.recordID == review.record.id ? $0 : nil }
        }

        private var showsFurniture: Bool { model.showsImportFurniture }

        /// The record's floors in order, each with its rooms' indices; a capture's room is under "Captured".
        static func floors(_ record: ImportRecord) -> [(name: String, indices: [Int])] {
            var floors: [(name: String, indices: [Int])] = []
            for (index, found) in record.rooms.enumerated() {
                let name = found.floor ?? "Captured"
                if let at = floors.firstIndex(where: { $0.name == name }) {
                    floors[at].indices.append(index)
                } else {
                    floors.append((name, [index]))
                }
            }
            return floors
        }
    }

    /// The Furniture row: how many pieces of furniture the plan holds and how many would be added (decision 577).
    struct FurnitureRow: View {
        @Environment(\.studioColors) private var colors
        let plan: FurnitureImportPlan
        let isSelected: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text("Furniture as owned pieces").font(.callout.weight(.medium))
                    Spacer()
                    Text(FurnitureRow.status(plan))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(FurnitureRow.summary(plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(isSelected ? colors.accent.opacity(0.18) : Color.clear)
        }

        /// "2 to add", "Added" once each is in the catalog, and nothing for a plan without a piece.
        static func status(_ plan: FurnitureImportPlan) -> String {
            guard plan.additions.isEmpty else { return "\(plan.additions.count) to add" }
            return plan.alreadyInCatalog > 0 ? "Added" : ""
        }

        /// "9 pieces · 2 types with no kind · 4 left out": the furniture that is a piece or becomes one, not cabinets and
        /// other fixtures.
        static func summary(_ plan: FurnitureImportPlan) -> String {
            let count = plan.additions.count + plan.alreadyInCatalog
            var parts = [count == 0 ? "No pieces" : "\(count) piece\(count == 1 ? "" : "s")"]
            if plan.alreadyInCatalog > 0 { parts.append("\(plan.alreadyInCatalog) in the catalog") }
            if !plan.unmapped.isEmpty {
                parts.append("\(plan.unmapped.count) type\(plan.unmapped.count == 1 ? "" : "s") with no kind")
            }
            if !plan.problems.isEmpty { parts.append("\(plan.problems.count) left out") }
            return parts.joined(separator: " · ")
        }
    }

    /// The furniture's details: the pieces to add with Add as Owned Pieces, then what is already in the catalog, the
    /// types with no matching kind, those that are not furniture, and the furniture left out (decisions 573 and 577).
    struct FurnitureDetails: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let plan: FurnitureImportPlan
        var catalogProblem: String?
        @State private var showsProblems = false

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button(FurnitureDetails.addTitle(plan.additions.count)) {
                        Task { await model.addImportFurniture() }
                    }
                    .disabled(plan.additions.isEmpty || catalogProblem != nil || model.isAnswering)
                    Spacer()
                }
                if let catalogProblem {
                    Text("\(catalogProblem) Nothing is added until it can be read.")
                        .font(.callout)
                        .foregroundStyle(colors.problem)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !plan.additions.isEmpty {
                    Text("Each takes MagicPlan's width and depth; measure its height.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if plan.alreadyInCatalog > 0 {
                    Text(
                        plan.alreadyInCatalog == 1
                            ? "1 piece is already in the catalog and is left as it is."
                            : "\(plan.alreadyInCatalog) pieces are already in the catalog and are left as they are."
                    )
                    .font(.callout)
                }
                if !plan.unmapped.isEmpty {
                    group(
                        "No matching kind, not added", plan.unmapped,
                        note: ImportText.noMatchingKind)
                }
                if !plan.notFurniture.isEmpty {
                    group("Not furniture, not added", plan.notFurniture, note: nil)
                }
                if !plan.problems.isEmpty {
                    DisclosureGroup("\(plan.problems.count) left out", isExpanded: $showsProblems) {
                        ForEach(Array(plan.problems.enumerated()), id: \.offset) { _, problem in
                            Text(ProblemText.inFeet(problem))
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.callout)
                    .foregroundStyle(colors.problem)
                }
                if !plan.additions.isEmpty {
                    Text("To add").font(.callout.weight(.medium))
                    ForEach(Array(plan.additions.enumerated()), id: \.offset) { _, piece in
                        HStack {
                            Text(piece.name).font(.callout)
                            Spacer()
                            Text(
                                "\(Length.feetAndInches(piece.size.width)) × \(Length.feetAndInches(piece.size.depth))"
                            )
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(12)
        }

        /// "Add 9 as Owned Pieces", "Add 1 as an Owned Piece", or "Nothing to Add".
        static func addTitle(_ count: Int) -> String {
            switch count {
            case 0: "Nothing to Add"
            case 1: "Add 1 as an Owned Piece"
            default: "Add \(count) as Owned Pieces"
            }
        }

        private func group(_ title: String, _ types: [FurnitureImportPlan.TypeCount], note: String?) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                ForEach(types) { type in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(type.type)
                                .font(.caption)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let note = FurnitureDetails.note(type) {
                                Text(note).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("× \(type.count)").font(.caption.monospacedDigit())
                    }
                }
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        /// What a type is, under it: "Named only in MagicPlan" for a library symbol, the table's words for a fixture.
        static func note(_ type: FurnitureImportPlan.TypeCount) -> String? {
            if type.isLibrarySymbol { return "Named only in MagicPlan" }
            return type.words
        }
    }

    /// The found room selected: what can be done with it, its problems to fix and its warnings.
    struct FoundRoomDetails: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let review: StudioModel.ImportReview
        @State private var showsWarnings = false

        var body: some View {
            let found = review.found
            VStack(alignment: .leading, spacing: 8) {
                Text(found.name).font(.callout.weight(.semibold))
                FoundRoomButtons(model: model, review: review)
                if !found.issues.isEmpty {
                    Text(
                        found.issues.count == 1
                            ? "1 problem to fix first" : "\(found.issues.count) problems to fix first"
                    )
                    .font(.callout.weight(.medium))
                    .foregroundStyle(colors.problem)
                    ForEach(review.checklist.open.filter { $0.group == .problem }) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ProblemText.inFeet(row.detail)).font(.callout)
                            let scope = "\(review.record.id)/\(review.selectedRoom)"
                            AnswerEditor(
                                room: found.room, row: row, proposals: .none, isFixing: true,
                                save: { answer in await model.fixFoundRoom(review.selectedRoom, with: answer) },
                                saveType: nil, preview: nil
                            )
                            .id(AnswerEditor.identity(scope: scope, row: row, room: found.room))
                            if let alternative = row.alternative {
                                Text(
                                    alternative == .ceilingPeak
                                        ? "Or set the room's highest point, for a vaulted or sloped ceiling:"
                                        : "Or raise the ceiling:"
                                )
                                .font(.caption.weight(.semibold))
                                AnswerEditor(
                                    room: found.room, row: row.editing(alternative), proposals: .none, isFixing: true,
                                    save: { answer in await model.fixFoundRoom(review.selectedRoom, with: answer) },
                                    saveType: nil, preview: nil
                                )
                                .id(AnswerEditor.identity(scope: scope + "/alternative", row: row, room: found.room))
                            }
                        }
                        .disabled(model.isAnswering)
                        .padding(8)
                        .background(colors.problem.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                let warnings = found.log.warnings
                if !warnings.isEmpty {
                    DisclosureGroup(
                        "\(warnings.count) warning\(warnings.count == 1 ? "" : "s")", isExpanded: $showsWarnings
                    ) {
                        ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                            Text("\(warning.subject): \(ProblemText.warning(warning.message))")
                                .font(.caption)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .font(.callout)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What can be done with the found room selected: Update for one the house holds, else what adding it does, then Add as
    /// New Room…, Attach as a Closet to…, Skip and Update a Room…. In one row, two or a column, whichever fits, so no
    /// button widens the pane (decision 1855).
    struct FoundRoomButtons: View {
        @Bindable var model: StudioModel
        let review: StudioModel.ImportReview

        var body: some View {
            let found = review.found
            let index = review.selectedRoom
            VStack(alignment: .leading, spacing: 8) {
                if let match = model.updateMatch(forFoundRoom: index),
                    let target = model.updateTarget(forFoundRoom: index)
                {
                    // The house already holds this room from an earlier plan (decision 1041).
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Already in the house as \(target.room.name)")
                            .font(.callout.weight(.medium))
                        Button("Update \(target.room.name)…") {
                            model.openRoomUpdate(foundRoom: index, slug: match.slug, how: match.how)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!found.canAdd || model.isAnswering)
                    }
                } else if found.status == .pending, model.foundClosets.marks[index] == nil {
                    Text(RoomUpdateText.newRoomNote(canChoose: offersUpdateMenu))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack {
                        addButton(found)
                        attachMenu
                        skipButton(found)
                        updateMenu(for: index, found: found)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            addButton(found)
                            skipButton(found)
                        }
                        HStack {
                            attachMenu
                            updateMenu(for: index, found: found)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            addButton(found)
                            skipButton(found)
                        }
                        attachMenu
                        updateMenu(for: index, found: found)
                    }
                }
            }
        }

        private var offersUpdateMenu: Bool {
            review.record.kind == .magicPlan && !model.updateCandidates(forFoundRoom: review.selectedRoom).isEmpty
        }

        /// "Update a Room…": the house's MagicPlan rooms of the found room's floor, for the owner to choose (decision
        /// 1041, rule 3).
        @ViewBuilder
        private func updateMenu(for index: Int, found: FoundRoom) -> some View {
            let candidates = model.updateCandidates(forFoundRoom: index)
            if review.record.kind == .magicPlan && !candidates.isEmpty {
                Menu("Update a Room…") {
                    ForEach(candidates, id: \.slug) { candidate in
                        Button(candidate.room.name) {
                            model.openRoomUpdate(foundRoom: index, slug: candidate.slug, how: .chosen)
                        }
                    }
                }
                .fixedSize()
                .disabled(!found.canAdd || model.isAnswering)
            }
        }

        @ViewBuilder
        private func addButton(_ found: FoundRoom) -> some View {
            if !model.foundClosets.attached.contains(review.selectedRoom) {
                Button("Add as New Room…") { model.openAddRoomForm(review.selectedRoom) }
                    .fixedSize()
                    .disabled(!found.canAdd || model.isAnswering || model.isReadingImport)
            }
        }

        private var attachMenu: some View {
            AttachToMenu(model: model, index: review.selectedRoom).fixedSize()
        }

        private func skipButton(_ found: FoundRoom) -> some View {
            Button("Skip") { model.skipFoundRoom(review.selectedRoom) }
                .fixedSize()
                .disabled(found.isAdded || found.status == .skipped)
        }
    }

    /// A room found: its name, size in feet and inches, walls and openings counted, warnings and status.
    struct FoundRoomRow: View {
        @Environment(\.studioColors) private var colors
        let found: FoundRoom
        let isSelected: Bool
        /// "Closet of Made-up Hall", for a room that is a closet or would be one (decision 1325).
        var closetOf: String?
        /// Such a room's size along its door's wall by across it (decision 1434).
        var closetSize: String?
        /// Whether a house room matches it, which Update changes (decision 1855).
        var isInHouse = false

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(found.name).font(.callout.weight(.medium))
                    Spacer()
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(found.issues.isEmpty ? Color.secondary : colors.problem)
                }
                Text(FoundRoomRow.summary(found, closetSize: closetSize))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let floor = FinishText.importedFloor(found.room.surfaces?.floor) {
                    Text(floor)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let closetOf {
                    Text(closetOf)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(isSelected ? colors.accent.opacity(0.18) : Color.clear)
        }

        private var status: String {
            switch found.status {
            case .added: return "Added"
            case .updated: return "Updated"
            case .skipped: return "Skipped"
            case .pending:
                guard found.issues.isEmpty else {
                    return found.issues.count == 1
                        ? "1 problem to fix first" : "\(found.issues.count) problems to fix first"
                }
                return closetOf == nil ? RoomUpdateText.rowStatus(isInHouse: isInHouse) : ""
            }
        }

        /// "14′ 0″ × 16′ 0″ · 4 walls · 3 openings · 1 warning", starting with `closetSize` when given.
        static func summary(_ found: FoundRoom, closetSize: String? = nil) -> String {
            let xs = found.room.outline.map(\.x)
            let zs = found.room.outline.map(\.z)
            let width = (xs.max() ?? 0) - (xs.min() ?? 0)
            let depth = (zs.max() ?? 0) - (zs.min() ?? 0)
            var parts = [
                closetSize ?? "\(Length.feetAndInches(width)) × \(Length.feetAndInches(depth))",
                "\(found.room.walls.count) walls",
                "\(found.room.openings.count) opening\(found.room.openings.count == 1 ? "" : "s")",
            ]
            let warnings = found.log.warnings.count
            if warnings > 0 { parts.append("\(warnings) warning\(warnings == 1 ? "" : "s")") }
            return parts.joined(separator: " · ")
        }
    }

    /// Add to House: the name, the ceiling height with where it came from, the type, the closets to attach and the
    /// plan's fixed objects by run, each to be checked.
    struct AddRoomSheet: View {
        @Bindable var model: StudioModel
        @State var form: AddRoomForm
        /// Why the room was not added, until Add is pressed again (decision 1825).
        @State var problem: String?
        @Environment(\.dismiss) private var dismiss
        @Environment(\.studioColors) private var colors

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(RoomUpdateText.addTitle(form.foundName)).font(.headline)
                        if let target = model.updateTarget(forFoundRoom: form.index) {
                            Text(RoomUpdateText.addsSecond(target.room.name))
                                .font(.callout)
                                .foregroundStyle(colors.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    fields
                    // Under the form, not in it: in a scrolling sheet a form does not wrap a long label, and a closet
                    // with two doors pushed the sheet's left edge out of view (decision 1910).
                    VStack(alignment: .leading, spacing: 6) { AddRoomClosets(model: model, index: form.index) }
                    AddRoomFeatures(form: $form, closets: closets)
                    if let problem {
                        Text(ProblemText.inFeet(problem))
                            .font(.callout)
                            .foregroundStyle(colors.problem)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } buttons: {
                buttons
            }
            .frame(width: form.features.proposals.isEmpty && closets.isEmpty ? 380 : 460)
            .task(id: form.ceiling.value) {
                guard let height = form.ceiling.value else { return }
                let reading = await model.foundFeatures(form.index, ceilingHeight: height)
                form.show(reading.room, closets: reading.closets, at: height)
            }
        }

        /// The checked closets that have built-ins to choose from.
        private var closets: [ClosetFeatures] {
            let rooms = model.closetRooms(model.checkedClosets(forFound: form.index), forFound: form.index)
            return form.closetFeatures.filter { rooms.contains($0.foundIndex) }
        }

        private var fields: some View {
            Form {
                TextField("Name", text: $form.name)
                TextField("Ceiling height", text: $form.ceiling.text)
                if let source = form.ceilingSource {
                    Text("MagicPlan's height: \(source).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Picker("Type", selection: $form.roomType) {
                    ForEach(form.choices, id: \.self) { roomType in
                        Text(
                            roomType == form.proposedType
                                ? "\(RoomTypeText.name(roomType)) (proposed by MagicPlan)" : RoomTypeText.name(roomType)
                        ).tag(roomType)
                    }
                }
            }
        }

        @ViewBuilder private var buttons: some View {
            Group {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Add New Room") {
                    let form = form
                    let closets = model.checkedClosets(forFound: form.index)
                    problem = nil
                    // The checklist that follows takes the sheet down.
                    Task { problem = await model.addFoundRoom(form, closets: closets) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!form.canAdd || model.isAnswering)
            }
        }
    }

    /// The Add sheet's fixed objects, the room's and then each checked closet's: nothing when the plan has none.
    struct AddRoomFeatures: View {
        @Environment(\.studioColors) private var colors
        @Binding var form: AddRoomForm
        let closets: [ClosetFeatures]

        static let footer = "Check where each lands before bringing it in."

        var body: some View {
            if !form.features.proposals.isEmpty || !closets.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    SectionHeading(RoomUpdateText.featuresLabel)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            FeatureChoiceRows(
                                groups: FeatureProposalGroups.groups(of: form.features, in: form.room),
                                proposals: form.features.proposals, chosen: form.chosenFeatures,
                                label: { FeatureProposalGroups.line(for: $0, in: form.room) },
                                choose: { form.choose($0, $1) })
                            ForEach(closets) { closet in
                                ClosetFeatureRows(
                                    features: closet, chosen: form.chosenFeatures(inClosets: [closet.foundIndex]),
                                    choose: { form.choose($0, $1) }
                                )
                            }
                        }
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                    .fixedSize(horizontal: false, vertical: true)
                    Text(Self.footer)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                }
            }
        }
    }

    /// A house room's checklist: Problems never occur here; the gaps, then To Measure, then Answered.
    struct ChecklistView: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.AnnotationState

        var body: some View {
            let gaps = state.checklist.open.filter { $0.group == .gap }
            let measure = state.checklist.open.filter { $0.group == .toMeasure }
            section("TO ANSWER", rows: gaps, numbered: true, note: gaps.isEmpty ? "Nothing left to answer." : nil)
            if !measure.isEmpty {
                section(
                    "TO MEASURE", rows: measure, numbered: true,
                    note:
                        "MagicPlan never had these values, so they are its defaults. Measure a sill from the floor to "
                        + "the bottom of the opening, and a height from there to its top.")
            }
            section("ANSWERED", rows: state.checklist.answered, numbered: false, note: nil)
            if let floor = ChecklistView.floorLine(state.room) {
                Text(floor)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
            }
            if !state.checklist.atCeiling.isEmpty {
                section(
                    "AT THE CEILING", rows: state.checklist.atCeiling, numbered: false,
                    note: "These openings reach the ceiling. To lower the ceiling below one, lower its height first; "
                        + "or set the room's highest point.")
            }
            HouseCoveringsCard(model: model, state: state)
        }

        /// The room's floor while it is still MagicPlan's, which asks nothing (decision 1387).
        static func floorLine(_ room: Room) -> String? {
            FinishText.importedFloor(room.surfaces?.floor)
        }

        /// Writes an answer; a closet's go by their own paths, which refuse to remove one that holds items and take a
        /// ceiling left as it is for a measured one (decision 1325).
        private func save(_ answer: RoomAnswer) async {
            switch answer {
            case .removeCloset(let closetID): await model.removeCloset(closetID, ofRoom: state.slug)
            case .setCloset(let closet):
                await model.setClosetCeiling(closet.id, to: closet.ceilingHeight, ofRoom: state.slug)
            default: await model.answer(answer)
            }
        }

        @ViewBuilder
        private func section(_ title: String, rows: [AnnotationChecklist.Row], numbered: Bool, note: String?)
            -> some View
        {
            SectionHeading(title)
                .padding(.horizontal, 12)
                .padding(.top, 10)
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 2)
            }
            ForEach(rows) { row in
                let number = numbered ? (state.checklist.open.firstIndex(of: row).map { $0 + 1 }) : nil
                ChecklistRow(row: row, number: number, isSelected: row.id == state.selectedRow)
                    .rowButton(isSelected: row.id == state.selectedRow) {
                        model.selectRow(row.id == state.selectedRow ? nil : row.id)
                    }
                if row.id == state.selectedRow {
                    AnswerEditor(
                        room: state.room, row: row, proposals: state.proposals, isFixing: false,
                        save: { answer in await save(answer) },
                        saveType: { roomType in await model.setRoomType(roomType, ofRoom: state.slug) },
                        preview: { answer in model.previewAnswer(answer) }, closetItems: state.closetItems,
                        addCloset: { model.openClosetSheet(adding: $0) },
                        changeCloset: { model.openClosetSheet(changing: $0, ofRoom: state.slug) }
                    )
                    .id(AnswerEditor.identity(scope: state.slug, row: row, room: state.room))
                    .disabled(model.isAnswering)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(colors.accent.opacity(0.06))
                }
            }
        }
    }

    struct ChecklistRow: View {
        @Environment(\.studioColors) private var colors
        let row: AnnotationChecklist.Row
        let number: Int?
        let isSelected: Bool

        var body: some View {
            HStack(alignment: .top, spacing: 8) {
                if let number {
                    Text("\(number)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(row.group == .toMeasure ? colors.soft : colors.accent, in: Circle())
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(colors.done)
                        .frame(width: 18, height: 18)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.title).font(.callout.weight(.medium))
                    Text(row.detail)
                        .font(.caption)
                        .foregroundStyle(row.proposal != nil ? colors.accent : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(isSelected ? colors.accent.opacity(0.14) : Color.clear)
        }
    }
#endif
