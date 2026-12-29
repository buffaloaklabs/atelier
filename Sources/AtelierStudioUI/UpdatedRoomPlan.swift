#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The plan behind an update's review: the room as updated, under the names the review uses, with the walls and
    /// openings it changes in the accent (decision 2062). The found room's own plan may number its walls differently.
    struct UpdatedRoomPlan: View {
        let plan: RoomUpdatePlan
        let scene: PlanScene
        @Environment(\.studioColors) private var colors

        /// Drawn as the import mode's other plans are.
        static func scene(of plan: RoomUpdatePlan) -> PlanScene {
            PlanSceneBuilder.build(
                room: plan.room, layout: nil, report: nil, options: StudioModel.annotationPlanOptions)
        }

        /// The changed walls, then the changed openings, in room meters.
        static func changes(in plan: RoomUpdatePlan) -> [Segment] {
            let ids = RoomUpdateText.changedOnPlan(plan)
            return plan.room.walls.filter { ids.contains($0.id) }.map(\.segment)
                + plan.room.openings.filter { ids.contains($0.id) }.compactMap { $0.segment(in: plan.room) }
        }

        var body: some View {
            let changes = UpdatedRoomPlan.changes(in: plan)
            GeometryReader { geometry in
                let mapping = PlanMapping(scene: scene, size: geometry.size)
                ZStack(alignment: .topLeading) {
                    PlanCanvas(scene: scene)
                    Path { path in
                        for change in changes {
                            let ends = [change.a, change.b].compactMap(mapping.viewPoint)
                            if ends.count == 2 { path.addLines(ends) }
                        }
                    }
                    .stroke(colors.accent.opacity(0.85), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        PaneTitle(title: plan.before.name, caption: RoomUpdateText.updatedPlan)
                        if !changes.isEmpty {
                            CanvasPill {
                                HStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 1.5).fill(colors.accent).frame(width: 14, height: 4)
                                    Text(RoomUpdateText.changedHere).font(.caption)
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }
#endif
