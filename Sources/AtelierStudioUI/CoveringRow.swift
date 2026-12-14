#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A covering's row in the inspector (decision 888), mirroring `FinishRow`: its title and Change… on one line, its
    /// chip and words under them.
    struct CoveringRow: View {
        let title: String
        let color: LabColor?
        let text: String
        let enabled: Bool
        let change: () -> Void
        @Environment(\.studioColors) private var colors

        /// The chip's color for `covering`: `nil` when unset or `.none` so the empty slash draws.
        static func chipColor(_ covering: WindowCovering?) -> LabColor? {
            guard let covering, covering.type != .none else { return nil }
            return covering.shownColor
        }

        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(colors.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.callout)
                            .foregroundStyle(colors.secondaryText)
                        Spacer(minLength: 6)
                        Button("Change…", action: change)
                            .controlSize(.small)
                            .disabled(!enabled)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        FinishChip(color: color, size: 12)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The room's coverings section in the inspector's Room area (decision 888): each window and glazed door with its
    /// current covering, opening the covering sheet for the room.
    struct RoomCoveringRows: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let room = model.session?.room.room {
                let openings = room.openings.filter(\.canTakeCovering)
                if !openings.isEmpty {
                    CoveringSubheader(title: "Coverings", colors: colors)
                    ForEach(openings, id: \.id) { opening in
                        let current = room.coverings?.first { $0.openingID == opening.id }?.covering
                        CoveringRow(
                            title: CoveringText.openingTitle(opening),
                            color: CoveringRow.chipColor(current),
                            text: CoveringText.chip(current),
                            enabled: model.canChangeCoverings
                        ) { model.openCoveringSheet(.room, openingID: opening.id) }
                    }
                }
            }
        }
    }

    /// The layout's proposed coverings section in the inspector (decision 888): each window and glazed door, `"As the
    /// room"` until the layout proposes one, opening the covering sheet for the layout.
    struct ProposedCoveringRows: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            if let session = model.session {
                let room = session.room.room
                let openings = room.openings.filter(\.canTakeCovering)
                if !openings.isEmpty {
                    CoveringSubheader(title: "Proposed coverings", colors: colors)
                    ForEach(openings, id: \.id) { opening in
                        let roomCovering = room.coverings?.first { $0.openingID == opening.id }?.covering
                        let proposal = session.layout.proposedCoverings?.first {
                            $0.openingID == opening.id
                        }?.covering
                        CoveringRow(
                            title: CoveringText.openingTitle(opening),
                            color: CoveringRow.chipColor(proposal),
                            text: CoveringText.proposed(proposal, room: roomCovering),
                            enabled: model.canChangeCoverings
                        ) { model.openCoveringSheet(.layout, openingID: opening.id) }
                    }
                }
            }
        }
    }

    private struct CoveringSubheader: View {
        let title: String
        let colors: StudioColors

        var body: some View {
            VStack(spacing: 0) {
                Rectangle().fill(colors.border).frame(height: 1)
                HStack {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(colors.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .accessibilityAddTraits(.isHeader)
        }
    }
#endif
