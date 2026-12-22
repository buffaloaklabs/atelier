#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A room update's review (decision 1048): the match and its check, then each section in `RoomUpdateText`'s words,
    /// a box per fixed object MagicPlan places, in their groups, a choice per value that changed, and what happens to
    /// each layout, read only until Update Room. Also Find Built-Ins in Its Plan…'s, over the room's own plan (decision
    /// 1376).
    struct RoomUpdateSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.RoomUpdateSheetState

        private var isRereading: Bool { state.builtInsRoom != nil }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let review = state.review {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(RoomUpdateText.sections(review, layoutsChecked: !state.isChecking)) { section in
                                row(section, review: review)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 280, maxHeight: 520)
                } else if state.isChecking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(isRereading ? "Reading the room's plan…" : "Reading the update and checking the layouts…")
                            .foregroundStyle(colors.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                }
                if let problem = state.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(colors.problem)
                        .fixedSize(horizontal: false, vertical: true)
                }
                footer
            }
            .padding(20)
            .frame(width: 560, alignment: .topLeading)
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 2) {
                SectionHeading(isRereading ? "Find built-ins" : "Update from MagicPlan")
                Text(
                    state.review.map(RoomUpdateText.title)
                        ?? state.builtInsRoom.map(RoomUpdateText.builtInsTitle) ?? "Update \(state.slug)"
                )
                .font(.headline)
                .foregroundStyle(colors.text)
                if let review = state.review {
                    Text(RoomUpdateText.match(review))
                        .font(.caption)
                        .foregroundStyle(
                            RoomUpdateText.matchNeedsAttention(review) ? colors.soft : colors.secondaryText)
                }
            }
        }

        @ViewBuilder
        private func row(_ section: RoomUpdateText.Section, review: RoomUpdateReview) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(section.label)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(section.label == "Problems" ? colors.problem : colors.secondaryText)
                    .frame(width: 92, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    switch section.label {
                    case RoomUpdateText.featuresLabel where !review.plan.proposals.isEmpty:
                        features(review)
                    case "Answers" where !review.plan.conflicts.isEmpty:
                        lines(section.parts.filter { !$0.contains(": yours ") })
                        conflicts(review)
                    case "Layouts" where state.isChecking:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking the layouts…").foregroundStyle(colors.secondaryText)
                        }
                    default:
                        lines(section.parts)
                    }
                }
                .font(.callout)
            }
        }

        private func lines(_ parts: [String]) -> some View {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part)
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        /// A box per proposal MagicPlan places, checked as the plan brings it in, under one for its group when it has
        /// several, and one per feature gone from the plan, checked when it is taken out; then the rest of the section.
        @ViewBuilder
        private func features(_ review: RoomUpdateReview) -> some View {
            ForEach(RoomUpdateText.featureGroups(review.plan)) { group in
                let proposals = group.proposalIDs.compactMap { id in review.plan.proposals.first { $0.id == id } }
                if proposals.count > 1 {
                    // On, off, or mixed when some of the group are chosen.
                    Toggle(sources: groupBindings(proposals, in: review.plan), isOn: \.self) {
                        Text(group.title).foregroundStyle(colors.text)
                    }
                    .disabled(state.isChecking)
                }
                ForEach(proposals) { proposal in
                    Toggle(isOn: featureBinding(proposal, in: review.plan)) {
                        Text(RoomUpdateText.label(proposal, in: review.plan))
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(proposal.placement != .placed || state.isChecking)
                    .padding(.leading, proposals.count > 1 ? 18 : 0)
                }
            }
            ForEach(RoomUpdateText.removals(review.plan), id: \.featureID) { removal in
                Toggle(
                    isOn: Binding(
                        get: { removal.isRemoved },
                        set: { model.setRoomUpdateRemoval(removal.featureID, removed: $0) })
                ) {
                    Text(RoomUpdateText.removal(of: removal.featureID, in: review.plan))
                        .foregroundStyle(colors.text)
                }
                .disabled(state.isChecking)
            }
            lines(
                review.isRereading
                    ? RoomUpdateText.builtInNotes(review.plan) : RoomUpdateText.featuresWithoutBoxes(review.plan))
        }

        /// A binding per member of a group, for its box: the box sets every one, and the first sets them all together, so
        /// the review is read once.
        private func groupBindings(_ proposals: [FeatureProposal], in plan: RoomUpdatePlan) -> [Binding<Bool>] {
            proposals.indices.map { index in
                Binding(
                    get: { plan.accepted.contains(proposals[index].id) },
                    set: { if index == 0 { model.setRoomUpdateFeatures(proposals.map(\.id), included: $0) } })
            }
        }

        private func featureBinding(_ proposal: FeatureProposal, in plan: RoomUpdatePlan) -> Binding<Bool> {
            Binding(
                get: { plan.accepted.contains(proposal.id) },
                set: { model.setRoomUpdateFeature(proposal.id, included: $0) })
        }

        /// A choice per value MagicPlan changed that the owner may have measured.
        @ViewBuilder
        private func conflicts(_ review: RoomUpdateReview) -> some View {
            ForEach(review.plan.conflicts) { conflict in
                Picker(
                    RoomUpdateText.value(conflict.value),
                    selection: Binding(
                        get: { conflict.keepsOld },
                        set: { model.setRoomUpdateKeepsOld(conflict.value, $0) })
                ) {
                    Text("MagicPlan's \(Length.feetAndInches(conflict.new))").tag(false)
                    Text("Yours \(Length.feetAndInches(conflict.old))").tag(true)
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .disabled(state.isChecking)
            }
        }

        private var footer: some View {
            HStack {
                Text("The earlier room is kept in the room's folder; repaired layouts are saved beside the old ones.")
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Cancel", role: .cancel) { model.cancelRoomUpdate() }
                    .keyboardShortcut(.cancelAction)
                Button(isRereading ? "Add Built-Ins" : "Update Room") { Task { await model.applyRoomUpdate() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.review?.canApply != true || state.isChecking || model.isAnswering)
            }
        }
    }
#endif
