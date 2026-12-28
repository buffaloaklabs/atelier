#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The choices of an item's Stands on menu, the same in the inspector and on the plan (decision 1836): the floor, then
    /// the pieces it could stand on, a check by where it stands now. One it cannot stand on is dimmed and says why.
    struct StandingMenuItems: View {
        let model: StudioModel
        let menu: StudioModel.StandingMenu

        var body: some View {
            if let held = menu.held {
                Text(held)
            } else {
                if menu.offersFloor {
                    choice("Floor", isChosen: menu.isOnFloor, on: nil)
                }
                choices(menu.choices.filter { !$0.isBuiltIn })
                let builtIns = menu.choices.filter(\.isBuiltIn)
                if !builtIns.isEmpty {
                    Section(Self.builtIns) { choices(builtIns) }
                }
                if menu.choices.isEmpty { Text("Nothing here can hold it") }
            }
        }

        /// Over the cabinets and other built-ins, after the pieces (decision 1843).
        static let builtIns = "Built-ins"

        private func choices(_ choices: [Stacking.Choice]) -> some View {
            ForEach(choices, id: \.supportID) { option in
                if let refusal = option.refusal {
                    Button(model.itemNames.naming(Self.title(option))) {}
                        .disabled(true)
                        .help(model.itemNames.naming(refusal))
                } else {
                    choice(
                        model.itemNames[option.supportID], isChosen: option.supportID == menu.supportID,
                        on: option.supportID)
                }
            }
        }

        /// "wardrobe-1", or for one it cannot stand on "wardrobe-1: basket-1 would go through the ceiling there."
        static func title(_ choice: Stacking.Choice) -> String {
            choice.refusal.map { "\(choice.supportID): \($0)" } ?? choice.supportID
        }

        private func choice(_ title: String, isChosen: Bool, on supportID: String?) -> some View {
            Toggle(
                title,
                isOn: Binding(
                    get: { isChosen },
                    set: { _ in
                        guard !isChosen else { return }
                        Task { await model.stand(menu.itemID, on: supportID) }
                    }))
        }
    }

    /// The inspector's Stands on rows: what the selected item stands on, in a menu, and how high its top is when that is
    /// not the floor. Nothing for a rug, a ceiling light or an item on a wall.
    struct StandsOnRows: View {
        let model: StudioModel
        let item: PlacedItem
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let menu = model.standingMenu(for: item.id) {
                GridRow {
                    Text("Stands on").foregroundStyle(.secondary)
                    Menu(model.itemNames.naming(InspectorText.standsOn(menu))) {
                        StandingMenuItems(model: model, menu: menu)
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(menu.held != nil || model.isDragging)
                    .help(
                        menu.held.map(model.itemNames.naming)
                            ?? "Stand it on top of another piece or a built-in cabinet, not on a shelf inside; on the seat of "
                            + "a sofa, chair or bed; or on the floor. Option-drag does it on the plan."
                    )
                    .accessibilityLabel("Stands on")
                    .accessibilityValue(model.itemNames.naming(InspectorText.standsOn(menu)))
                }
                if !menu.isOnFloor {
                    GridRow {
                        Text("Top").foregroundStyle(.secondary)
                        Text(InspectorText.topHeight(item)).monospacedDigit()
                    }
                }
                if let room = model.session?.room.room, let words = InspectorText.tooTall(item, in: room) {
                    GridRow {
                        Text(words)
                            .font(.caption)
                            .foregroundStyle(colors.soft)
                            .fixedSize(horizontal: false, vertical: true)
                            .gridCellColumns(2)
                            .help(
                                "Nothing else checks this, and the score does not change. If the cabinet hangs higher, "
                                    + "change its height in Built-ins.")
                    }
                }
            }
        }
    }

    /// The piece an Option-drag stands its item on, outlined in the accent, and in a pill what a drop does, or why it
    /// stands on nothing there (decision 1834).
    struct StandingOverlay: View {
        /// The support's footprint; empty for none.
        let support: [Vec2]
        let message: String
        let mapping: PlanMapping
        @Environment(\.studioColors) private var colors

        var body: some View {
            ZStack {
                outline.fill(colors.accent.opacity(0.18))
                outline.stroke(colors.accent, lineWidth: 3)
                VStack {
                    CanvasPill {
                        Text(message).font(.callout)
                    }
                    .padding(.top, 14)
                    Spacer()
                }
            }
            .allowsHitTesting(false)
        }

        private var outline: Path {
            Path { path in
                let points = support.compactMap(mapping.viewPoint)
                guard points.count >= 3 else { return }
                path.addLines(points)
                path.closeSubpath()
            }
        }
    }
#endif
