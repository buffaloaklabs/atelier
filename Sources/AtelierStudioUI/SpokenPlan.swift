#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    extension View {
        /// The edited plan as VoiceOver reads it (decision 1701): the room's name and size over one button per item,
        /// each where the plan draws it, whose press selects it.
        func spokenPlan(_ model: StudioModel, mapping: PlanMapping) -> some View {
            modifier(SpokenPlan(model: model, mapping: mapping))
        }
    }

    /// `spokenPlan`'s elements, which are made only for VoiceOver, and not while an item is dragged: the plan is drawn
    /// again for every step of a drag.
    private struct SpokenPlan: ViewModifier {
        let model: StudioModel
        let mapping: PlanMapping
        @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsOn

        func body(content: Content) -> some View {
            let speaks = voiceOverIsOn && !model.isDragging
            let items = speaks ? model.planItems : []
            let corners = mapping.viewPoints(items.flatMap(\.footprint.corners)) ?? []
            let perItem = items.isEmpty ? 0 : corners.count / items.count
            content
                .accessibilityChildren {
                    ZStack {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            SpokenPlanItemView(
                                model: model, item: item,
                                corners: Array(corners[(index * perItem)..<((index + 1) * perItem)]))
                        }
                    }
                }
                .accessibilityLabel("Plan of \(model.selectedRoomName)")
                .accessibilityValue(speaks ? model.spokenSummary : "")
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
        /// Its footprint's corners as drawn.
        let corners: [CGPoint]

        var body: some View {
            let xs = corners.map(\.x)
            let ys = corners.map(\.y)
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
