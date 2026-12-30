#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A room update's review (decision 1048): the match and its check, then each section in `RoomUpdateText`'s words,
    /// a box per new closet and per closet that may go (decision 1465), a box per fixed object MagicPlan places, in
    /// their groups, a choice per value, floor or closet's shape that changed, and what happens to each layout, read
    /// only until Update Room. Also Find Built-Ins in Its Plan…'s, over the room's own plan (decision 1376).
    struct RoomUpdateSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.RoomUpdateSheetState
        @Environment(\.sheetRoom) private var room

        /// What the title, the line, the buttons and the padding take of the sheet's height, with a problem's two lines,
        /// and a name match's three.
        private var chrome: CGFloat { nameMatch == nil ? 220 : 290 }

        /// What to check of a room matched only by its floor and name (decision 2090).
        private var nameMatch: String? { state.review.flatMap(RoomUpdateText.nameMatch) }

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
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: max(160, room - chrome))
                    .fixedSize(horizontal: false, vertical: true)
                    // The next room of a turn starts at its top.
                    .id(state.id)
                    // Where the review ends, or is cut off to scroll (decision 2079).
                    Divider()
                } else if state.isChecking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(isRereading ? "Reading the room's plan…" : "Reading the update and checking the layouts…")
                            .foregroundStyle(colors.secondaryText)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                }
                if let problem = state.problem {
                    Text(ProblemText.inFeet(problem))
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
                HStack {
                    SectionHeading(isRereading ? "Find built-ins" : "Update from MagicPlan")
                    if let turn = state.turn {
                        Spacer()
                        Text(turn.position)
                            .font(.callout.weight(.medium).monospacedDigit())
                            .foregroundStyle(colors.secondaryText)
                    }
                }
                Text(
                    state.review.map(RoomUpdateText.title)
                        ?? state.builtInsRoom.map(RoomUpdateText.builtInsTitle)
                        ?? "Update \(state.turn?.current?.name ?? state.slug)"
                )
                .font(.headline)
                .foregroundStyle(colors.text)
                if let review = state.review {
                    Text(RoomUpdateText.match(review))
                        .font(.caption)
                        .foregroundStyle(
                            RoomUpdateText.matchNeedsAttention(review) ? colors.soft : colors.secondaryText)
                }
                if let nameMatch {
                    Label {
                        Text(nameMatch)
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(colors.soft)
                    }
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(colors.soft.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                    .padding(.top, 6)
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
                    case RoomUpdateText.closetsLabel:
                        closets(review)
                    case RoomUpdateText.featuresLabel where RoomUpdateText.hasFeatureChoices(review.plan):
                        features(review.plan.ownPart, isRereading: review.isRereading)
                        ForEach(review.plan.closetFeatures) { closet in
                            Text(ClosetText.inside(closet.title)).fontWeight(.medium)
                            features(closet.plan, isRereading: review.isRereading)
                        }
                    case "Answers" where !RoomUpdateText.answerConflicts(review.plan).isEmpty:
                        lines(section.parts.filter { !$0.contains(": yours ") })
                        conflicts(review)
                    case "Finishes" where review.plan.floorConflict != nil:
                        floor(review.plan)
                        lines(RoomUpdateText.finishesWithoutChoice(review.plan))
                    case "Layouts" where state.isChecking:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Checking the layouts…").foregroundStyle(colors.secondaryText)
                        }
                    case "Layouts":
                        lines(section.parts, problems: RoomUpdateText.layoutsThatWillNotOpen(review))
                    default:
                        lines(section.parts)
                    }
                }
                .font(.callout)
            }
        }

        /// A line per part, those of `problems` in the problem color.
        private func lines(_ parts: [String], problems: [String] = []) -> some View {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part)
                    .foregroundStyle(problems.contains(part) ? colors.problem : colors.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        /// A box per proposal MagicPlan places, checked as the plan brings it in, under one for its group when it has
        /// several, and one per feature gone from the plan, checked when it is taken out; then the rest of what `plan`, the
        /// room's own part or a closet's, says of them.
        @ViewBuilder
        private func features(_ plan: RoomUpdatePlan, isRereading: Bool) -> some View {
            FeatureChoiceRows(
                groups: RoomUpdateText.featureGroups(plan), proposals: plan.proposals,
                chosen: plan.accepted, label: { RoomUpdateText.label($0, in: plan) },
                choose: { model.setRoomUpdateFeatures($0, included: $1) }
            )
            .disabled(state.isChecking)
            ForEach(RoomUpdateText.removals(plan), id: \.featureID) { removal in
                Toggle(
                    isOn: Binding(
                        get: { removal.isRemoved },
                        set: { model.setRoomUpdateRemoval(removal.featureID, removed: $0) })
                ) {
                    Text(RoomUpdateText.removal(of: removal.featureID, in: plan))
                        .foregroundStyle(colors.text)
                }
                .disabled(state.isChecking)
                if let isKept = RoomUpdateText.isKept(removal.featureID, in: plan) {
                    HStack(spacing: 8) {
                        if isKept {
                            Text("Kept. Later plans will not ask about it.").foregroundStyle(colors.secondaryText)
                        }
                        Button(isKept ? "Undo Keep" : "Keep") {
                            model.setRoomUpdateKeeps(removal.featureID, !isKept)
                        }
                        .accessibilityLabel(
                            isKept ? "Undo keeping \(removal.featureID)" : "Keep \(removal.featureID)")
                    }
                    .controlSize(.small)
                    .padding(.leading, 18)
                    .disabled(state.isChecking || model.isAnswering)
                }
            }
            lines(
                isRereading ? RoomUpdateText.builtInNotes(plan) : RoomUpdateText.featuresWithoutBoxes(plan))
        }

        /// A box per new closet, checked when it is added, one per closet the owner may take out, checked when it is, a
        /// choice per shape and ceiling both sides changed, then what those do not say. Why a closet stops the update is
        /// in the problem color, and its words say so too.
        @ViewBuilder
        private func closets(_ review: RoomUpdateReview) -> some View {
            let plan = review.plan
            ForEach(RoomUpdateText.newClosets(plan), id: \.foundIndex) { closet in
                let label = RoomUpdateText.newClosetLabel(closet.foundIndex, in: plan)
                box(
                    label, isOn: closet.isAdded, accessibilityLabel: "Add \(label)",
                    set: { model.setRoomUpdateCloset(closet.foundIndex, included: $0) })
            }
            ForEach(RoomUpdateText.closetRemovals(plan), id: \.closetID) { removal in
                let label = RoomUpdateText.closetRemovalLabel(removal.closetID, in: review)
                box(
                    label, isOn: removal.isRemoved, accessibilityLabel: label,
                    set: { model.setRoomUpdateClosetRemoval(removal.closetID, removed: $0) })
            }
            ForEach(RoomUpdateText.closetShapeConflicts(plan)) { conflict in
                let shapes = RoomUpdateText.shapes(of: conflict, in: plan)
                choice(
                    RoomUpdateText.shapeTitle(conflict.closetID, in: plan),
                    magicPlans: "MagicPlan's \(shapes.magicPlans)", yours: "Yours \(shapes.yours)",
                    keepsOld: conflict.keepsOld,
                    set: { model.setRoomUpdateKeepsShape(conflict.closetID, $0) })
            }
            ForEach(RoomUpdateText.closetCeilingConflicts(plan)) { conflict in
                choice(
                    RoomUpdateText.value(conflict.value, in: plan),
                    magicPlans: "MagicPlan's \(Length.feetAndInches(conflict.new))",
                    yours: "Yours \(Length.feetAndInches(conflict.old))", keepsOld: conflict.keepsOld,
                    set: { model.setRoomUpdateKeepsOld(conflict.value, $0) })
            }
            lines(RoomUpdateText.closetsWithoutControls(review), problems: RoomUpdateText.whyUpdateIsOff(plan))
        }

        private func box(
            _ label: String, isOn: Bool, accessibilityLabel: String, set: @escaping @MainActor @Sendable (Bool) -> Void
        ) -> some View {
            Toggle(isOn: Binding(get: { isOn }, set: set)) {
                Text(FeatureChoiceRows.keepingLengths(label))
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityLabel(accessibilityLabel)
            .disabled(state.isChecking || model.isAnswering)
        }

        /// The choice between the owner's floor and MagicPlan's (decision 1388).
        @ViewBuilder
        private func floor(_ plan: RoomUpdatePlan) -> some View {
            if let conflict = plan.floorConflict {
                let floors = RoomUpdateText.floors(of: conflict)
                choice(
                    "the floor", magicPlans: floors.magicPlans, yours: floors.yours, keepsOld: conflict.keepsOld,
                    set: { model.setRoomUpdateKeepsFloor($0) })
            }
        }

        /// `title` over MagicPlan's and the owner's, one under the other, since two shapes do not fit side by side.
        private func choice(
            _ title: String, magicPlans: String, yours: String, keepsOld: Bool,
            set: @escaping @MainActor @Sendable (Bool) -> Void
        ) -> some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                Picker(title, selection: Binding(get: { keepsOld }, set: set)) {
                    Text(FeatureChoiceRows.keepingLengths(magicPlans)).tag(false)
                    Text(FeatureChoiceRows.keepingLengths(yours)).tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .accessibilityLabel(title)
                .disabled(state.isChecking || model.isAnswering)
            }
        }

        /// A choice per value MagicPlan changed that the owner may have measured, the closets' ceilings aside.
        @ViewBuilder
        private func conflicts(_ review: RoomUpdateReview) -> some View {
            ForEach(RoomUpdateText.answerConflicts(review.plan)) { conflict in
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
                Text(RoomUpdateText.keeps)
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if state.turn != nil { turnButtons } else { buttons }
            }
        }

        /// A turn's (decision 2090). Update Room has no Return key here: held down, it would go on to rooms the owner has
        /// not looked at.
        @ViewBuilder
        private var turnButtons: some View {
            Button("Stop", role: .cancel) { model.stopRoomUpdates() }
                .keyboardShortcut(.cancelAction)
                .disabled(model.isAnswering)
                .help("Leave the rest of the plan's rooms as they are")
            Button("Skip") { model.skipRoomUpdate() }
                .disabled(model.isAnswering)
                .help("Leave this room as it is and review the next")
            Button("Update Room") { Task { await model.applyRoomUpdate() } }
                .buttonStyle(.borderedProminent)
                .disabled(state.review?.canApply != true || state.isChecking || model.isAnswering)
        }

        @ViewBuilder
        private var buttons: some View {
            Button("Cancel", role: .cancel) { model.cancelRoomUpdate() }
                .keyboardShortcut(.cancelAction)
            Button(isRereading ? "Add Built-Ins" : "Update Room") { Task { await model.applyRoomUpdate() } }
                .keyboardShortcut(.defaultAction)
                .disabled(state.review?.canApply != true || state.isChecking || model.isAnswering)
        }
    }
#endif
