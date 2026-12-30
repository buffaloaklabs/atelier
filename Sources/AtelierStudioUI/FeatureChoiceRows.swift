#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A plan's fixed objects to choose from, for the Add sheet and an update's review (decision 1374): a box per object
    /// the plan places, under one for its group when it has several, and the others off with their reason.
    struct FeatureChoiceRows: View {
        @Environment(\.studioColors) private var colors
        let groups: [FeatureProposalGroup]
        let proposals: [FeatureProposal]
        let chosen: Set<String>
        let label: (FeatureProposal) -> String
        let choose: ([String], Bool) -> Void

        var body: some View {
            ForEach(groups) { group in
                let members = group.proposalIDs.compactMap { id in proposals.first { $0.id == id } }
                if members.count > 1 {
                    // On, off, or mixed when some of the group are chosen.
                    Toggle(sources: Self.bindings(members.map(\.id), chosen: chosen, choose: choose), isOn: \.self) {
                        text(group.title)
                    }
                }
                ForEach(members) { proposal in
                    Toggle(isOn: Self.binding(proposal, chosen: chosen, choose: choose)) {
                        text(label(proposal), isOff: !Self.canChoose(proposal))
                    }
                    .disabled(!Self.canChoose(proposal))
                    .padding(.leading, members.count > 1 ? 18 : 0)
                }
            }
        }

        private func text(_ words: String, isOff: Bool = false) -> some View {
            Text(Self.keepingLengths(words))
                .foregroundStyle(isOff ? colors.secondaryText : colors.text)
                .fixedSize(horizontal: false, vertical: true)
        }

        /// `words` with a length's feet and inches kept on one line: "4′ 6″" does not break after "4′".
        static func keepingLengths(_ words: String) -> String {
            words.replacingOccurrences(of: "′ ", with: "′\u{00A0}")
        }

        nonisolated static func canChoose(_ proposal: FeatureProposal) -> Bool { proposal.placement == .placed }

        /// A binding per member of a group, for its box, each of which sets the whole group: a click on a mixed box
        /// checks every member, and the next unchecks them, by the state the box was drawn in and not the value written.
        static func bindings(
            _ ids: [String], chosen: Set<String>, choose: @escaping ([String], Bool) -> Void
        ) -> [Binding<Bool>] {
            let included = !chosen.isSuperset(of: ids)
            return ids.map { id in Binding(get: { chosen.contains(id) }, set: { _ in choose(ids, included) }) }
        }

        static func binding(
            _ proposal: FeatureProposal, chosen: Set<String>, choose: @escaping ([String], Bool) -> Void
        ) -> Binding<Bool> {
            Binding(
                get: { chosen.contains(proposal.id) },
                set: { if canChoose(proposal) { choose([proposal.id], $0) } })
        }
    }
#endif
