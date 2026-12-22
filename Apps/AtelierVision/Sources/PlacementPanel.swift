import AtelierVisionKit
import SwiftUI

/// Placing the real pieces (decision 1304), in the alignment panel's place while the mode runs: the list, what is left
/// to do for the active piece, and its buttons. The words are `PlacementText`'s; the steps are `HeadsetModel`'s.
struct PlacementPanel: View {
    let model: HeadsetModel
    let tracking: RoomTracking
    let pieceTracking: PieceTracking
    /// The list's own height, so that a short list takes no more than it needs and a long one scrolls.
    @State private var listHeight: CGFloat = 0

    static let maximumListHeight: CGFloat = 440

    var body: some View {
        // The owner walks around and a reading ages, so what is said is read again each second.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let session = model.placement {
                panel(
                    session, guidance: model.placementGuidance(facingWorld: tracking.facing(), now: context.date))
            }
        }
        .padding(24)
        .frame(width: 460)
        .glassBackgroundEffect()
    }

    /// Whether the room is lost for now: the ghosts are hidden and no pinch is taken.
    private var isLost: Bool {
        if case .trackingLost = model.alignment.phase { true } else { false }
    }

    private var problems: [String] {
        [tracking.problem, model.invalidLine, pieceTracking.problem, model.placementProblem].compactMap(\.self)
    }

    private func panel(_ session: PlacementSession, guidance: PlacementGuidance?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(PlacementText.header(placed: session.placedCount, of: session.targets.count)).font(.title2)
            HStack {
                Text(PlacementText.entry).font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Adjust") { tracking.adjustAlignment(of: model) }.disabled(isLost)
            }
            ForEach(problems, id: \.self) { problem in Text(problem) }
            if isLost { Text(PlacementText.trackingLost) }
            list(session, guidance: isLost ? nil : guidance)
            if let guidance, !isLost { steps(session, guidance: guidance) }
            Button("Done") { model.stopPlacing() }
        }
    }

    private func list(_ session: PlacementSession, guidance: PlacementGuidance?) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(session.rows()) { row in
                        self.row(row, isMeasuring: session.isMeasuring, guidance: row.isActive ? guidance : nil)
                    }
                }
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    listHeight = $0
                }
            }
            .frame(height: min(listHeight, Self.maximumListHeight))
            .onChange(of: session.rows().first(where: \.isActive)?.id, initial: true) { _, active in
                if let active { withAnimation { scroll.scrollTo(active) } }
            }
        }
    }

    private func row(_ row: PlacementRow, isMeasuring: Bool, guidance: PlacementGuidance?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                model.placementActivate(row.nextItemID)
            } label: {
                HStack {
                    Image(systemName: row.isPlaced ? "checkmark.circle.fill" : "circle")
                    Text(row.title).fontWeight(row.isActive ? .semibold : .regular)
                    Spacer()
                    if let note = row.note { Text(note).font(.callout).foregroundStyle(.secondary) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // The session takes no other piece while it reads this one's pinches.
            .disabled(isMeasuring)
            .accessibilityAddTraits(row.isActive ? .isSelected : [])
            if let guidance {
                Text(guidance.sourceLine).font(.callout).foregroundStyle(.secondary)
                GuidanceWords(guidance: guidance)
            }
        }
        .padding(10)
        .background(.white.opacity(row.isActive ? 0.15 : 0), in: .rect(cornerRadius: 12))
    }

    /// The active piece's buttons.
    @ViewBuilder private func steps(_ session: PlacementSession, guidance: PlacementGuidance) -> some View {
        HStack {
            if session.isMeasuring {
                Button("Cancel") { model.placementCancelMeasuring() }
            } else {
                Button(session.readings[guidance.itemID] == nil ? "Measure" : "Check Again") {
                    model.placementMeasure()
                }
                // No pinch would come; the problem's line says to place by eye.
                .disabled(pieceTracking.problem != nil)
            }
            Button(guidance.confirmTitle) { model.placementConfirm() }
            if session.state(of: guidance.itemID) == .toPlace {
                Button("Skip") { model.placementSkip() }
            } else {
                Button("Undo") { model.placementUnplace(guidance.itemID) }
            }
        }
        if guidance.offersRound {
            Toggle(
                "Round",
                isOn: Binding(get: { session.method == .across }, set: { model.placementSetRound($0) }))
        }
    }
}

/// The card over the active piece: its name, what is left to do, and the button that settles it. The button is left out
/// while measuring, when a pinch at a real corner with the eyes on the card would press it; the panel keeps its own.
struct PlacementCard: View {
    let model: HeadsetModel
    let guidance: PlacementGuidance

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(guidance.name).font(.headline)
            GuidanceWords(guidance: guidance)
            if model.placement?.isMeasuring != true {
                Button(guidance.confirmTitle) { model.placementConfirm() }
            }
        }
        .padding(18)
        .frame(width: 320)
        .glassBackgroundEffect()
    }
}

/// The active piece's lines, fill and notes, the same in the panel and on the card.
private struct GuidanceWords: View {
    let guidance: PlacementGuidance

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(guidance.lines, id: \.self) { line in Text(line) }
            if let fill = guidance.fill { Text(PlacementText.fill(fill)).monospacedDigit() }
            ForEach(guidance.notes, id: \.self) { note in
                Text(note).font(.callout).foregroundStyle(.secondary)
            }
        }
        // Whole sentences, never cut short by a panel that is out of room.
        .fixedSize(horizontal: false, vertical: true)
    }
}
