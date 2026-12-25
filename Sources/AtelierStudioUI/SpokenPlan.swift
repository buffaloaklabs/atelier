#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    extension View {
        /// The edited plan as VoiceOver reads it (decision 1701): the room's name and size over one button per item,
        /// each where the plan draws it, whose press selects it.
        func spokenPlan(_ model: StudioModel, mapping: PlanMapping) -> some View {
            accessibilityChildren {
                ZStack {
                    ForEach(model.planItems) { item in
                        SpokenPlanItemView(model: model, item: item, mapping: mapping)
                    }
                }
            }
            .accessibilityLabel("Plan of \(model.selectedRoomName)")
            .accessibilityValue(model.spokenSummary)
        }
    }

    /// Has VoiceOver say `words`; nothing when it is off.
    @MainActor
    func announce(_ words: String) {
        AccessibilityNotification.Announcement(words).post()
    }

    private struct SpokenPlanItemView: View {
        let model: StudioModel
        let item: StudioModel.SpokenPlanItem
        let mapping: PlanMapping

        var body: some View {
            let points = item.footprint.corners.compactMap(mapping.viewPoint)
            let xs = points.map(\.x)
            let ys = points.map(\.y)
            if let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() {
                Color.clear
                    .frame(width: max(right - left, 8), height: max(bottom - top, 8))
                    .accessibilityElement()
                    .accessibilityLabel(item.name)
                    .accessibilityValue(item.place)
                    .accessibilityAddTraits(
                        model.selection.contains(item.id) ? [.isButton, .isSelected] : .isButton
                    )
                    .accessibilityAction { model.selectItem(item.id) }
                    .position(x: (left + right) / 2, y: (top + bottom) / 2)
            }
        }
    }
#endif
