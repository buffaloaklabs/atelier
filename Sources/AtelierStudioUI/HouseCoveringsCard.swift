#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// "Coverings from the house project" on a room's checklist (decision 897): the window board's choices as a
    /// proposal the owner applies with one button, and, for a room added before openings carried the plan's IDs, the
    /// one-time match by position (decision 896). Shown only when a board folder is named; applies nothing by itself.
    struct HouseCoveringsCard: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.AnnotationState

        var body: some View {
            if let folder = model.houseBoardFolder {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHeading("COVERINGS FROM THE HOUSE PROJECT")
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                    content(folder: folder)
                }
                .task(id: folder) { await model.loadHouseBoard() }
            }
        }

        @ViewBuilder
        private func content(folder: URL) -> some View {
            if let read = model.houseBoardRead, read.folder == folder {
                if let problem = read.problem {
                    note(problem, color: colors.hard)
                    readAgain
                } else if let proposal = model.houseCoveringsProposal(for: state) {
                    proposalView(proposal)
                }
            } else {
                note("Reading the window board…")
            }
        }

        @ViewBuilder
        private func proposalView(_ proposal: HouseCoveringsProposal) -> some View {
            let match = proposal.openingsWithoutUID > 0 ? model.houseBoardRead?.match : nil
            if let match, !match.pairs.isEmpty || !match.unmatched.isEmpty {
                matchView(match)
            } else if proposal.openingsWithoutUID > 0, let why = match?.unavailable {
                note(
                    "\(proposal.openingsWithoutUID) window\(proposal.openingsWithoutUID == 1 ? "" : "s") "
                        + "can't be joined to the board: no plan ID, and \(why.lowercasedFirst)")
            }
            if proposal.isEmpty {
                note(
                    proposal.openingsWithoutUID > 0
                        ? "Nothing to apply yet." : "The board has no choices for this room's windows yet.")
            } else {
                Text(proposal.title)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                ForEach(proposal.entries, id: \.openingID) { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(entry.openingID)\(entry.windowName.map { " · \($0)" } ?? "")")
                            .font(.callout)
                        Text(CoveringText.chip(entry.covering) + (entry.note.map { " · \($0)" } ?? ""))
                            .font(.caption)
                            .foregroundStyle(colors.accent)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                }
                let replaced = proposal.replacements(in: state.room)
                if replaced > 0 {
                    note("\(replaced) of these replace what the room already records.")
                }
                HStack {
                    Spacer()
                    Button("Apply to Room") { Task { await model.applyHouseCoverings(proposal) } }
                        .disabled(model.isAnswering)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
            ForEach(proposal.skipped, id: \.openingID) { skip in
                note("\(skip.openingID): \(skip.reason)")
            }
            readAgain
        }

        @ViewBuilder
        private func matchView(_ match: SourceUIDProposal) -> some View {
            Text("Match windows to the plan")
                .font(.callout.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.top, 6)
            note(
                "This room was added before its openings carried the plan's IDs. Matched by position on each wall"
                    + (match.pairs.isEmpty ? "." : ": \(match.pairs.map(\.openingID).joined(separator: ", "))."))
            if !match.unmatched.isEmpty {
                note("No single match for \(match.unmatched.joined(separator: ", ")); they stay unmatched.")
            }
            if !match.pairs.isEmpty {
                HStack {
                    Spacer()
                    Button("Match \(match.pairs.count) Opening\(match.pairs.count == 1 ? "" : "s")") {
                        Task {
                            await model.applySourceUIDMatch(match)
                            await model.loadHouseBoard()
                        }
                    }
                    .disabled(model.isAnswering)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
        }

        private var readAgain: some View {
            HStack {
                Spacer()
                Button("Read Board Again") { Task { await model.loadHouseBoard() } }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            .padding(.horizontal, 12)
        }

        private func note(_ text: String, color: Color? = nil) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(color ?? Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
        }
    }

    extension String {
        fileprivate var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
    }
#endif
