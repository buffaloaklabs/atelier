#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The plan without a mouse and with VoiceOver (decisions 1700 to 1702).
    extension StudioModel {
        // MARK: The plan's items

        /// Whether Layout > Select Next Item and Select Previous Item are on: the plan shows a layout with items, no drag
        /// is under way and no sheet is up. Off in 3D and while Products has the plan's place (decision 2125), where nothing takes the keys
        /// that move an item.
        var canStepItems: Bool {
            (mode == .edit || mode == .products) && !showsRoom3D && !isPlanHidden && !isDragging && !isPresentingSheet
                && displayedLayout?.items.isEmpty == false
        }

        /// Layout > Select Next Item (1) and Select Previous Item (-1): selects the item after or before the one
        /// selected last alone, around the end, and gives the plan the keys that move it (decision 1700). A size or yaw
        /// being typed for the item before lands on it, as when another item is clicked (`SizeFieldEntry`). Returns
        /// what VoiceOver says of it.
        @discardableResult
        func selectAdjacentItem(_ offset: Int) -> String? {
            guard canStepItems, let layout = displayedLayout,
                let id = PlanItemText.step(from: selection, by: offset, in: layout)
            else { return nil }
            selectItem(id)
            return planItems.first { $0.id == id }.map { "\($0.name), \($0.place)" }
        }

        /// Selects `id` alone, as VoiceOver's press on it does, and gives the plan the keys.
        func selectItem(_ id: String) {
            guard displayedLayout?.item(id) != nil else { return }
            selectedItemID = id
            focusCanvas(byPointer: false)
        }

        /// The canvas says whether Products has the plan's place. A plan shown again once Products is closed takes the
        /// keys back, which it lost when it went (decision 2125).
        func planHidden(_ isHidden: Bool) {
            let isBack = isPlanHidden && !isHidden
            isPlanHidden = isHidden
            if isBack, products == nil { focusCanvasAfterAdding() }
        }

        /// Gives the plan the keys after an item was added, unless words are being typed beside it; `byPointer` when a
        /// click or a drop on the plan added it (decision 1702).
        func focusCanvasAfterAdding(byPointer: Bool = false) {
            if !isTyping { focusCanvas(byPointer: byPointer) }
        }

        private func focusCanvas(byPointer: Bool) {
            canvasFocusIsByPointer = byPointer
            canvasFocusCount += 1
        }

        /// One item as VoiceOver reads it on the plan.
        struct SpokenPlanItem: Identifiable, Equatable {
            var id: String
            var name: String
            var place: String
            var footprint: OrientedBox
        }

        /// The items of the plan drawn, in the order the commands step through (decision 1701).
        var planItems: [SpokenPlanItem] {
            guard let layout = displayedLayout, let session else { return [] }
            let names = itemNames
            let places = PlanItemText.places(
                of: layout, in: session.room.room, tolerance: session.room.constants.restingTolerance,
                names: names)
            return layout.items.map { item in
                SpokenPlanItem(
                    id: item.id, name: PlanItemText.name(item, names: names), place: places[item.id] ?? "",
                    footprint: item.footprint)
            }
        }

        /// The selected room's name, as the sidebar has it.
        var selectedRoomName: String {
            rooms.first { $0.id == selectedRoom }?.name ?? "the room"
        }

        /// The room's size and how much stands in it, in words.
        var spokenSummary: String {
            guard let layout = displayedLayout, let session else { return "" }
            return SpokenText.summary(room: session.room.room, layout: layout)
        }
    }
#endif
