#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A room update's review (decision 1048): the match and its check, then each section in `RoomUpdateText`'s words,
    /// a box per fixed object MagicPlan places, a choice per value that changed, and what happens to each layout, read
    /// only until Update Room.
    struct RoomUpdateSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.RoomUpdateSheetState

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
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Reading the update and checking the layouts…")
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
                SectionHeading("Update from MagicPlan")
                Text(state.review.map(RoomUpdateText.title) ?? "Update \(state.slug)")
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
                    .frame(width: 76, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    switch section.label {
                    case "Features" where !review.plan.proposals.isEmpty:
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

        /// A box per proposal MagicPlan places, checked as the plan brings it in, and one per feature gone from the plan,
        /// checked when it is taken out; then the rest of the section.
        @ViewBuilder
        private func features(_ review: RoomUpdateReview) -> some View {
            ForEach(review.plan.proposals) { proposal in
                Toggle(
                    isOn: Binding(
                        get: { review.plan.accepted.contains(proposal.id) },
                        set: { model.setRoomUpdateFeature(proposal.id, included: $0) })
                ) {
                    Text(featureLabel(proposal, in: review.plan))
                        .foregroundStyle(colors.text)
                }
                .disabled(proposal.placement != .placed || state.isChecking)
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
            lines(RoomUpdateText.featuresWithoutBoxes(review.plan))
        }

        private func featureLabel(_ proposal: FeatureProposal, in plan: RoomUpdatePlan) -> String {
            var label =
                "\(proposal.words), \(Length.feetAndInches(proposal.feature.footprint.width)) × "
                + "\(Length.feetAndInches(proposal.feature.footprint.depth))"
            if let note = RoomUpdateText.matchNote(proposal) { label += " · \(note)" }
            if proposal.placement == .placed {
                label += " · " + RoomUpdateText.place(of: proposal.feature, in: plan.room)
            }
            if let inRoom = RoomUpdateText.alreadyInRoom(proposal, in: plan) { label += " · \(inRoom)" }
            for case .added(let id, proposal.id) in plan.features {
                if let finish = RoomUpdateText.finishTaken(by: id, in: plan) { label += " · \(finish)" }
            }
            switch proposal.placement {
            case .placed: if !proposal.heightFromFile { label += " · height to confirm" }
            case .outsideRoom: label += " · outside the room"
            case .noPosition: label += " · no position in the plan"
            }
            return label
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
                Button("Update Room") { Task { await model.applyRoomUpdate() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.review?.canApply != true || state.isChecking || model.isAnswering)
            }
        }
    }
#endif
