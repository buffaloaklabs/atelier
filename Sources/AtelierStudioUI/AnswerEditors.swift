#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The editor of one checklist row (decision 351): it starts from the room as it is, or from MagicPlan's proposal
    /// ("Proposed by MagicPlan", with Confirm), and its Save stays off until the answer is complete. Lengths are typed
    /// in feet and inches (or meters) and read with `Length.parse`.
    struct AnswerEditor: View {
        let room: Room
        let row: AnnotationChecklist.Row
        let proposals: MagicPlanProposals
        /// Fixing a found room that does not validate, rather than answering a house room.
        let isFixing: Bool
        let save: @MainActor (RoomAnswer) async -> Void
        /// The room type's own path, `setRoomType`; `nil` where it does not apply.
        let saveType: (@MainActor (RoomType) async -> Void)?
        /// Draws an answer on the plan before it is saved; `nil` where there is no plan to draw it on.
        let preview: (@MainActor (RoomAnswer?) -> Void)?
        /// How many items stand in each closet, over the room's layouts.
        var closetItems: [String: Int] = [:]
        /// Opens the closet sheet to add a closet behind an opening, or to change a closet; `nil` while fixing a found
        /// room, which has no sheet to open.
        var addCloset: (@MainActor (String) -> Void)?
        var changeCloset: (@MainActor (String) -> Void)?

        /// The editor's identity: the scope (an import record and its room, or a house room), the row, and the values
        /// it starts from, so a row that now names another element, or whose values changed, gets a fresh editor
        /// rather than the last one's text (the review's I4).
        static func identity(scope: String, row: AnnotationChecklist.Row, room: Room) -> String {
            var parts = [scope, row.id, row.subject ?? "", "\(room.ceilingHeight)", "\(room.ceilingPeakHeight ?? 0)"]
            if let id = row.subject, let opening = room.opening(id) {
                parts += [
                    "\(opening.offset)", "\(opening.width)", "\(opening.sillHeight)", "\(opening.height)",
                    opening.glazed.map(String.init) ?? "nil",
                ]
            }
            if let closet = row.subject.flatMap({ room.closet($0) }) { parts.append("\(closet.ceilingHeight)") }
            return parts.joined(separator: "|")
        }

        var body: some View {
            switch row.editor {
            case .roomType:
                RoomTypeEditor(current: room.roomType, proposal: proposals.roomType) { roomType in
                    await saveType?(roomType)
                }
            case .ceilingHeight:
                LengthsEditor(
                    fields: [("Ceiling height", room.ceilingHeight)],
                    note: "From the floor to the main flat ceiling.", action: isFixing ? "Apply" : "Save"
                ) { values in
                    await save(.ceilingHeight(values[0]))
                }
            case .mainEntry(let candidates):
                MainEntryEditor(candidates: candidates, current: room.mainEntryID) { id in
                    await save(.mainEntry(openingID: id))
                }
            case .door(let openingID):
                if let opening = room.opening(openingID) {
                    let isFree = ClosetForm.freeDoors(in: room).contains { $0.id == openingID }
                    DoorEditor(
                        opening: opening, proposal: row.proposal, save: save, preview: preview,
                        addCloset: isFree ? addCloset.map { add in { add(openingID) } } : nil)
                }
            case .addWayIn:
                WayInEditor(room: room, save: save)
            case .confirmWall(let id):
                ConfirmEditor(note: "To correct it, capture or import the room again.") {
                    await save(.confirmWall(wallID: id))
                }
            case .confirmFixedFeature(let id):
                ConfirmEditor(note: ConfirmEditor.note(for: room.fixedFeature(id))) {
                    await save(.confirmFixedFeature(featureID: id))
                }
            case .confirmOpening(let id):
                if let opening = room.opening(id) {
                    LengthsEditor(
                        fields: [("Offset from the wall's right end", opening.offset), ("Width", opening.width)],
                        note: "Check its position and width with the tape. \(DoorText.wallSide)", action: "Confirm"
                    ) { values in
                        await save(.confirmOpening(openingID: id, offset: values[0], width: values[1]))
                    }
                }
            case .ceilingPeak:
                PeakEditor(room: room, action: isFixing ? "Apply" : "Save", save: save)
            case .closet(let id):
                if let closet = room.closet(id) {
                    ClosetEditor(
                        closet: closet, itemCount: closetItems[id] ?? 0,
                        change: changeCloset.map { change in { change(id) } }
                    ) {
                        await save(.removeCloset(closetID: id))
                    }
                }
            case .closetCeiling(let id):
                if let closet = room.closet(id) {
                    LengthsEditor(
                        fields: [("Ceiling height", closet.ceilingHeight)], note: "Inside the closet.",
                        action: "Confirm"
                    ) { values in
                        var measured = closet
                        measured.ceilingHeight = values[0]
                        await save(.setCloset(measured))
                    }
                }
            case .reimport:
                Text("Nothing here fixes this: correct it in MagicPlan and import the plan again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .measurement(let id):
                if let opening = room.opening(id) {
                    LengthsEditor(
                        fields: [("Sill", opening.sillHeight), ("Height", opening.height)],
                        note: "Sill: the floor to the bottom of the opening. Height: from there to its top.",
                        action: isFixing ? "Apply" : "Save", allowsZero: [true, false]
                    ) { values in
                        await save(.measurement(openingID: id, sillHeight: values[0], height: values[1]))
                    }
                }
            }
        }
    }

    /// Fields of lengths in feet and inches, each starting at its value. A field left as shown saves its exact value
    /// (`LengthEntry`, decision 367), so confirming a value unchanged never rounds it.
    struct LengthsEditor: View {
        let fields: [(String, Double)]
        let note: String?
        let action: String
        var allowsZero: [Bool] = []
        let save: @MainActor ([Double]) async -> Void
        @State private var entries: [LengthEntry] = []

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(fields.indices, id: \.self) { index in
                    HStack {
                        Text(fields[index].0).font(.callout)
                        Spacer()
                        TextField(
                            fields[index].0,
                            text: Binding(
                                get: { entries.indices.contains(index) ? entries[index].text : "" },
                                set: { if entries.indices.contains(index) { entries[index].text = $0 } })
                        )
                        .labelsHidden()
                        .frame(width: 100)
                    }
                }
                if let note {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button(action) {
                        guard let values else { return }
                        Task { await save(values) }
                    }
                    .disabled(values == nil)
                }
            }
            .onAppear { entries = fields.map { LengthEntry($0.1) } }
        }

        private var values: [Double]? {
            guard entries.count == fields.count else { return nil }
            return LengthsEditor.values(entries, allowsZero: allowsZero)
        }

        /// Every entry's value, exact where untouched, or `nil` when one is not a length (zero only where allowed).
        static func values(_ entries: [LengthEntry], allowsZero: [Bool] = []) -> [Double]? {
            var result: [Double] = []
            for (index, entry) in entries.enumerated() {
                guard let value = entry.value else { return nil }
                let zeroAllowed = allowsZero.indices.contains(index) && allowsZero[index]
                guard zeroAllowed ? value >= 0 : value > 0 else { return nil }
                result.append(value)
            }
            return result
        }
    }

    /// The room's highest point under a vault (decision 364): a length from the floor, at least the ceiling and the
    /// top of the highest opening; Remove makes the ceiling flat again.
    struct PeakEditor: View {
        let room: Room
        let action: String
        let save: @MainActor (RoomAnswer) async -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                LengthsEditor(
                    fields: [
                        ("Highest point", room.ceilingPeakHeight ?? max(room.ceilingHeight, room.highestOpeningTop))
                    ],
                    note: "From the floor to the top of the vault or slope; the ceiling height stays the height at the "
                        + "walls, which the rules read.",
                    action: action
                ) { values in
                    await save(.ceilingPeak(values[0]))
                }
                if room.ceilingPeakHeight != nil {
                    HStack {
                        Spacer()
                        Button("Remove the Highest Point") { Task { await save(.ceilingPeak(nil)) } }
                    }
                }
            }
        }
    }

    struct RoomTypeEditor: View {
        @Environment(\.studioColors) private var colors
        let current: RoomType
        let proposal: RoomType?
        let save: @MainActor (RoomType) async -> Void
        @State private var choice: RoomType = .unspecified

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                if proposal != nil, current == .unspecified {
                    Text("Proposed by MagicPlan").font(.caption.weight(.semibold)).foregroundStyle(colors.accent)
                }
                Picker("Type", selection: $choice) {
                    ForEach(RoomTypeText.choices, id: \.self) { Text(RoomTypeText.name($0)).tag($0) }
                }
                .labelsHidden()
                HStack {
                    Spacer()
                    Button(proposal != nil && choice == proposal && current == .unspecified ? "Confirm" : "Save") {
                        Task { await save(choice) }
                    }
                    .disabled(choice == current)
                }
            }
            .onAppear { choice = current == .unspecified ? (proposal ?? .unspecified) : current }
        }
    }

    struct MainEntryEditor: View {
        let candidates: [String]
        let current: String?
        let save: @MainActor (String) async -> Void
        @State private var choice: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Main entry", selection: $choice) {
                    Text("Choose…").tag(String?.none)
                    ForEach(candidates, id: \.self) { Text($0).tag(Optional($0)) }
                }
                .labelsHidden()
                Text("The way people mostly come in.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Save") {
                        guard let choice else { return }
                        Task { await save(choice) }
                    }
                    .disabled(choice == nil || choice == current)
                }
            }
            .onAppear { choice = current }
        }
    }

    /// A door, closet door or passage: Door, Closet door or Passage, any of them for any of those openings (decision
    /// 862); for a door, Hinged, Sliding, Pocket or Bifold; Pair of doors, for two doors in one opening (decision 860);
    /// for hinged, the hinge end as you face the door from inside the room, which a pair has at both ends and so is not
    /// asked, and Into or Out of the room, required; for bifold, the direction, optional. A passage asks nothing more.
    /// The swing is drawn on the plan as it is chosen.
    struct DoorEditor: View {
        @Environment(\.studioColors) private var colors
        let opening: Opening
        let proposal: AnnotationChecklist.Proposal?
        let save: @MainActor (RoomAnswer) async -> Void
        let preview: (@MainActor (RoomAnswer?) -> Void)?
        /// Opens the closet sheet behind this door: for a closet door or passage no closet names, else `nil`.
        var addCloset: (@MainActor () -> Void)?

        @State private var kind: Opening.Kind = .door
        @State private var style: DoorSwing.Style?
        @State private var hand: DoorText.Hand?
        @State private var direction: DoorSwing.Direction?
        @State private var isPair = false
        @State private var glazed = false
        @State private var started = false

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                if case .swing = proposal {
                    Text("Proposed by MagicPlan").font(.caption.weight(.semibold)).foregroundStyle(colors.accent)
                }
                Picker("Kind", selection: $kind) {
                    Text("Door").tag(Opening.Kind.door)
                    Text("Closet door").tag(Opening.Kind.closetDoor)
                    Text("Passage").tag(Opening.Kind.passage)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if kind == .passage {
                    Text("An open way through, with no door.").font(.caption).foregroundStyle(.secondary)
                } else {
                    swingControls
                    Toggle("Has glass", isOn: $glazed)
                }
                HStack {
                    if let addCloset { Button("Add a Closet Behind It…", action: addCloset) }
                    Spacer()
                    let isProposed = answer != nil && answer == proposedAnswer && glazed == (opening.glazed ?? false)
                    Button(isProposed ? "Confirm" : "Save") {
                        guard let answer else { return }
                        let needsDoorSave =
                            opening.origin != .annotated
                            || answer != .door(openingID: opening.id, kind: opening.kind, swing: opening.swing)
                        let glassAnswer = DoorEditor.glazedAnswer(opening: opening, kind: kind, glazed: glazed)
                        Task {
                            if needsDoorSave { await save(answer) }
                            if let glassAnswer { await save(glassAnswer) }
                        }
                    }
                    .disabled(answer == nil)
                }
            }
            .onAppear(perform: start)
            .onChange(of: answer) { _, answer in preview?(answer) }
        }

        /// How a door or closet door moves: its style, pair, hinge and direction.
        @ViewBuilder private var swingControls: some View {
            Picker("Moves", selection: $style) {
                Text("Choose…").tag(DoorSwing.Style?.none)
                Text("Hinged").tag(DoorSwing.Style?.some(.hinged))
                Text("Sliding").tag(DoorSwing.Style?.some(.sliding))
                Text("Pocket").tag(DoorSwing.Style?.some(.pocket))
                Text("Bifold").tag(DoorSwing.Style?.some(.bifold))
            }
            if style != nil {
                Toggle("Pair of doors", isOn: $isPair)
            }
            if style == .hinged && !isPair {
                Picker("Hinge", selection: $hand) {
                    Text("Choose…").tag(DoorText.Hand?.none)
                    Text("Left").tag(DoorText.Hand?.some(.left))
                    Text("Right").tag(DoorText.Hand?.some(.right))
                }
                Text("As you face the door from inside the room.").font(.caption).foregroundStyle(.secondary)
            }
            if style == .hinged || style == .bifold {
                Picker("Opens", selection: $direction) {
                    Text(style == .bifold ? "Not said" : "Choose…").tag(DoorSwing.Direction?.none)
                    Text("Into the room").tag(DoorSwing.Direction?.some(.inward))
                    Text("Out of the room").tag(DoorSwing.Direction?.some(.outward))
                }
            }
        }

        /// The answer the choices make, or `nil` while one it needs is missing.
        var answer: RoomAnswer? {
            Self.answer(
                openingID: opening.id, kind: kind, style: style, hand: hand, direction: direction, isPair: isPair)
        }

        /// The answer a door editor's choices make, or `nil` while one it needs is missing: a passage needs nothing
        /// and drops any swing chosen (decision 862); a door or closet door needs its style; a hinged door needs its
        /// direction and, unless it is a pair, its hinge (decision 860); a bifold door's direction is optional, and
        /// any other style needs nothing more.
        static func answer(
            openingID: String, kind: Opening.Kind, style: DoorSwing.Style?, hand: DoorText.Hand?,
            direction: DoorSwing.Direction?, isPair: Bool
        ) -> RoomAnswer? {
            if kind == .passage { return .door(openingID: openingID, kind: .passage, swing: nil) }
            guard kind == .door || kind == .closetDoor, let style else { return nil }
            var swing = DoorSwing(style: style, leaves: isPair ? .pair : nil)
            if style == .hinged {
                guard let direction else { return nil }
                if !isPair {
                    guard let hand else { return nil }
                    swing.hinge = DoorText.hinge(for: hand)
                }
                swing.direction = direction
            } else if style == .bifold {
                swing.direction = direction
            }
            return .door(openingID: openingID, kind: kind, swing: swing)
        }

        /// The glass answer when `kind` allows glass and `glazed` differs from `opening`'s current state.
        static func glazedAnswer(opening: Opening, kind: Opening.Kind, glazed: Bool) -> RoomAnswer? {
            guard kind != .passage, glazed != (opening.glazed ?? false) else { return nil }
            return .glazed(openingID: opening.id, glazed: glazed)
        }

        private var proposedAnswer: RoomAnswer? {
            guard case .swing(let swing) = proposal else { return nil }
            return .door(openingID: opening.id, kind: .door, swing: swing)
        }

        private func start() {
            guard !started else { return }
            started = true
            let swing: DoorSwing? = if case .swing(let proposed) = proposal { proposed } else { opening.swing }
            kind = opening.kind == .window ? .door : opening.kind
            style = swing?.style
            hand = swing?.hinge.map(DoorText.hand(of:))
            direction = swing?.direction
            isPair = swing?.isPair ?? false
            glazed = opening.glazed ?? false
        }
    }

    /// Add a Way In: a door or passage on a chosen wall, at an offset and width, 6′ 8″ tall from the floor.
    struct WayInEditor: View {
        let room: Room
        let save: @MainActor (RoomAnswer) async -> Void
        @State private var kind: Opening.Kind = .door
        @State private var wallID = ""
        @State private var offset = ""
        @State private var width = "2′ 8″"

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Picker("Kind", selection: $kind) {
                    Text("Door").tag(Opening.Kind.door)
                    Text("Passage").tag(Opening.Kind.passage)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Picker("Wall", selection: $wallID) {
                    ForEach(room.walls, id: \.id) { wall in
                        Text("\(wall.id), \(Length.feetAndInches(wall.length))").tag(wall.id)
                    }
                }
                HStack {
                    Text(DoorText.fromWallStart).font(.callout)
                    Spacer()
                    TextField("Offset", text: $offset).labelsHidden().frame(width: 100)
                }
                Text(DoorText.wallSide).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Width").font(.callout)
                    Spacer()
                    TextField("Width", text: $width).labelsHidden().frame(width: 100)
                }
                Text("6′ 8″ tall, from the floor.").font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Add") {
                        guard let answer else { return }
                        Task { await save(answer) }
                    }
                    .disabled(answer == nil)
                }
            }
            .onAppear { if wallID.isEmpty { wallID = room.walls.first?.id ?? "" } }
        }

        private var answer: RoomAnswer? {
            guard let offset = Length.parse(offset), offset >= 0, let width = Length.parse(width), width > 0,
                room.wall(wallID) != nil
            else { return nil }
            return .addWayIn(
                kind: kind, wallID: wallID, offset: offset, width: width, height: RoomAnswer.standardDoorHeight)
        }
    }

    struct ConfirmEditor: View {
        let note: String
        let confirm: @MainActor () async -> Void

        /// What to do about a fixed feature that is not right. Importing the room again corrects no cabinet: an update
        /// offers it, and leaves it once it is confirmed (decision 1375).
        static func note(for feature: FixedFeature?) -> String {
            feature?.kind.isCabinetry == true
                ? "Its height and place can't be changed here yet. Confirm keeps them through later updates."
                : "To correct it, capture or import the room again."
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text(note).font(.caption).foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Confirm") { Task { await confirm() } }
                }
            }
        }
    }
#endif
